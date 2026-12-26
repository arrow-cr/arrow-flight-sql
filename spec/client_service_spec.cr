require "./spec_helper"
require "./ledger_service"

private alias SQL = Arrow::FlightSql

private def with_ledger(pool : Arrow::MemoryPool, &)
  service = LedgerService.new(pool)
  ctx = Fiber::ExecutionContext::Parallel.new("flight-sql-spec", maximum: 4)
  server = Arrow::Flight::FlightServer.new(service, port: 0, pool: pool, exec_ctx: ctx)
  server.start
  begin
    client = SQL::Client.connect("127.0.0.1", server.port, pool)
    begin
      yield client, service, server
    ensure
      client.close
    end
  ensure
    server.stop
  end
end

private def ids(result : {Arrow::Schema, Array(Arrow::RecordBatch)}) : Array(Int64)
  batches = result[1]
  batches.flat_map(&.["id"].as(Arrow::Int64Array).to_a.map(&.not_nil!))
ensure
  result[1].each(&.release)
end

private def rows(stream : Arrow::BatchStream) : Array(Array(String))
  out = [] of Array(String)
  while batch = stream.next_batch
    batch.row_count.times do |i|
      out << batch.schema.fields.map_with_index do |_, column|
        case array = batch[column]
        when Arrow::Utf8ViewArray then array[i] || "NULL"
        when Arrow::Int32Array    then array[i].to_s
        when Arrow::UInt8Array    then array[i].to_s
        else                           raise "unexpected column"
        end
      end
    end
    batch.release
  end
  out
ensure
  stream.close
end

private def people(pool : Arrow::MemoryPool, *ids : Int64) : Arrow::BatchStream
  batches = ids.to_a.map do |id|
    Arrow::RecordBatch.new(LedgerService::SCHEMA, [
      Arrow::Int64Array.from_values([id], pool: pool),
      Arrow::Utf8ViewArray.from_values(["p#{id}"], pool: pool),
    ] of Arrow::ColumnArray)
  end
  Arrow::ArrayBatchStream.new(LedgerService::SCHEMA, batches)
end

describe "Flight SQL messages" do
  # Encoded by the official Protobuf implementation from FlightSql.proto
  vectors = {
    "0a001a0174"                                                 => SQL::CommandGetPrimaryKeys.new("", nil, "t"),
    "0a01611201621a01632201642a00320166"                         => SQL::CommandGetCrossReference.new("a", "b", "c", "d", "", "f"),
    "0800"                                                       => SQL::CommandGetXdbcTypeInfo.new(0),
    "0a0274781002"                                               => SQL::ActionEndTransactionRequest.new("tx".to_slice, :rollback),
    "0a027478120173"                                             => SQL::ActionBeginSavepointRequest.new("tx".to_slice, "s"),
    "0a0273701001"                                               => SQL::ActionEndSavepointRequest.new("sp".to_slice, :release),
    "0a060a017012013112027478"                                   => SQL::ActionCreatePreparedSubstraitPlanRequest.new(SQL::SubstraitPlan.new("p".to_slice, "1"), "tx".to_slice),
    "0a04080110031201741a01732200280132027478c23e060a016b120176" => SQL::CommandStatementIngest.new(
      "t", :create, :replace, schema: "s", catalog: "", temporary: true, transaction_id: "tx".to_slice, options: {"k" => "v"}
    ),
  }
  vectors.each do |hex, message|
    it "encodes and decodes #{message.class} like the reference implementation" do
      message.to_protobuf.hexstring.should eq(hex)
      message.class.from_protobuf(hex.hexbytes).to_protobuf.hexstring.should eq(hex)
    end
  end

  it "maps unknown enum values to unspecified" do
    SQL::ActionEndTransactionRequest.from_protobuf("1063".hexbytes).action.unspecified?.should be_true
    SQL::CommandStatementIngest.from_protobuf("0a0408631063".hexbytes).if_exists.unspecified?.should be_true
  end
end

describe "Flight SQL transactions" do
  it "isolates, commits and rolls back statements of a transaction" do
    with_checked_pool do |pool|
      with_ledger(pool) do |client, service|
        tx = client.begin_transaction
        client.execute_update("INSERT INTO people VALUES (3)", tx).should eq(1)
        ids(client.execute("SELECT * FROM people", tx)).should eq([1, 2, 3])
        ids(client.execute("SELECT * FROM people")).should eq([1, 2])
        client.rollback(tx)
        ids(client.execute("SELECT * FROM people")).should eq([1, 2])

        tx = client.begin_transaction
        statement = client.prepare("INSERT INTO people VALUES (4)", tx)
        statement.execute_update.should eq(1)
        statement.close
        client.commit(tx)
        ids(client.execute("SELECT * FROM people")).should eq([1, 2, 4])

        expect_raises(Arrow::Flight::RpcError, "Unknown transaction") { client.commit(tx) }
        service.open_transactions.should eq(0)
      end
    end
  end

  it "commits the transaction of a block unless it raises" do
    with_checked_pool do |pool|
      with_ledger(pool) do |client, service|
        client.transaction { |tx| client.execute_update("INSERT INTO people VALUES (5)", tx) }.should eq(1)
        expect_raises(Exception, "stop") do
          client.transaction do |tx|
            client.execute_update("DELETE FROM people", tx)
            raise "stop"
          end
        end
        ids(client.execute("SELECT * FROM people")).should eq([1, 2, 5])
        service.open_transactions.should eq(0)
      end
    end
  end

  it "releases and rolls back to savepoints" do
    with_checked_pool do |pool|
      with_ledger(pool) do |client, _|
        client.transaction do |tx|
          first = client.begin_savepoint(tx, "first")
          client.execute_update("INSERT INTO people VALUES (6)", tx)
          client.release_savepoint(first)
          second = client.begin_savepoint(tx, "second")
          client.execute_update("DELETE FROM people", tx)
          client.rollback_savepoint(second)
        end
        ids(client.execute("SELECT * FROM people")).should eq([1, 2, 6])
      end
    end
  end

  it "refuses to end a transaction or savepoint without saying how" do
    with_checked_pool do |pool|
      with_ledger(pool) do |client, service|
        tx = client.begin_transaction
        {
          SQL::ACTION_END_TRANSACTION => SQL::ProtobufAny.pack(
            SQL::TYPE_URL_ACTION_END_TRANSACTION_REQ, SQL::ActionEndTransactionRequest.new(tx, :unspecified).to_protobuf),
          SQL::ACTION_END_SAVEPOINT => SQL::ProtobufAny.pack(
            SQL::TYPE_URL_ACTION_END_SAVEPOINT_REQ, SQL::ActionEndSavepointRequest.new(tx, :unspecified).to_protobuf),
        }.each do |name, body|
          expect_raises(Arrow::Flight::RpcError, "requires") do
            client.flight_client.do_action(Arrow::Flight::Action.new(name, body))
          end
        end
        service.open_transactions.should eq(1)
        client.rollback(tx)
      end
    end
  end
end

describe "Flight SQL statements" do
  it "plans queries separately from streaming their results" do
    with_checked_pool do |pool|
      with_ledger(pool) do |client, service|
        client.transaction do |tx|
          client.execute_update("INSERT INTO people VALUES (3)", tx)
          info = client.plan("SELECT * FROM people", tx)
          info.endpoints.size.should eq(1)
          # As often as desired
          2.times { client.stream(info).collect_batches.each { |batch| batch.row_count.should eq(3); batch.release } }
        end
        statement = client.prepare("SELECT * FROM people")
        client.stream(statement.plan).collect_batches.each { |batch| batch.row_count.should eq(3); batch.release }
        statement.close
        service.open_transactions.should eq(0)
      end
    end
  end

  it "executes Substrait plans that change data" do
    with_checked_pool do |pool|
      with_ledger(pool) do |client, service|
        client.execute_substrait_update(SQL::SubstraitPlan.new("DELETE FROM people".to_slice)).should eq(2)
        service.rows("people").should eq([] of LedgerService::Row)
        id = client.begin_transaction
        client.execute_substrait_update(SQL::SubstraitPlan.new("INSERT INTO people VALUES (9)".to_slice), id).should eq(1)
        client.rollback(id)
        service.rows("people").should eq([] of LedgerService::Row)
      end
    end
  end

  it "prepares Substrait plans" do
    with_checked_pool do |pool|
      with_ledger(pool) do |client|
        statement = client.prepare_substrait(SQL::SubstraitPlan.new("people".to_slice))
        ids(statement.execute).should eq([1, 2])
        statement.close
      end
    end
  end

  it "advertises its actions" do
    with_checked_pool do |pool|
      with_ledger(pool) do |client|
        names = client.flight_client.list_actions.map(&.type)
        names.should contain("BeginTransaction")
        names.should contain("CreatePreparedStatement")
        names.should contain("CancelFlightInfo")
      end
    end
  end

  it "cancels queries and renews endpoints" do
    with_checked_pool do |pool|
      with_ledger(pool) do |client, service|
        info, stream = client.execute_stream("SELECT * FROM people")
        client.cancel_flight_info(info).cancelled?.should be_true
        client.cancel_query(info).cancelled?.should be_true
        service.cancelled.map(&.endpoints[0].ticket.ticket).uniq!.should eq([info.endpoints[0].ticket.ticket])
        renewed = client.renew_flight_endpoint(info.endpoints[0])
        renewed.expiration_time.should eq(Time.utc(2100, 1, 1))
        renewed.ticket.ticket.should eq(info.endpoints[0].ticket.ticket)
        stream.close
      end
    end
  end

  it "fetches results from the locations of their endpoints" do
    with_checked_pool do |pool|
      with_ledger(pool) do |client, service|
        with_ledger(pool) do |other_client, _, other_server|
          other_client.execute_update("INSERT INTO people VALUES (9)")
          service.result_locations = [Arrow::Flight::Location.new("grpc://127.0.0.1:#{other_server.port}")]
          ids(client.execute("SELECT * FROM people")).should eq([1, 2, 9])
          _, stream = client.execute_stream("SELECT * FROM people")
          batches = [] of Arrow::RecordBatch
          stream.each_batch { |batch| batches << batch }
          ids({stream.schema, batches}).should eq([1, 2, 9])

          service.result_locations = [Arrow::Flight::Location.reuse_connection]
          ids(client.execute("SELECT * FROM people")).should eq([1, 2])
        end
      end
    end
  end
end

describe "Flight SQL ingestion" do
  it "creates, appends to and replaces tables" do
    with_checked_pool do |pool|
      with_ledger(pool) do |client, service|
        create = SQL::CommandStatementIngest.new("t", :create, :fail, schema: "s", catalog: "c", temporary: true, options: {"a" => "b"})
        client.execute_ingest(create, people(pool, 1, 2)).should eq(2)
        command = service.ingests.last
        {command.schema, command.catalog, command.temporary?, command.options}.should eq({"s", "c", true, {"a" => "b"}})

        error = expect_raises(Arrow::Flight::RpcError, "already exists") { client.execute_ingest(create, people(pool, 3)) }
        error.code.should eq(6)
        client.execute_ingest(SQL::CommandStatementIngest.new("t", :fail, :append), people(pool, 3)).should eq(1)
        service.rows("t").try(&.map(&.[0])).should eq([1, 2, 3])
        client.execute_ingest(SQL::CommandStatementIngest.new("t", :create, :replace), people(pool, 4)).should eq(1)
        service.rows("t").should eq([{4_i64, "p4"}])
        expect_raises(Arrow::Flight::RpcError, "does not exist") do
          client.execute_ingest(SQL::CommandStatementIngest.new("u", :fail, :append), people(pool, 3))
        end
      end
    end
  end

  it "loads data in a transaction" do
    with_checked_pool do |pool|
      with_ledger(pool) do |client, service|
        tx = client.begin_transaction
        command = SQL::CommandStatementIngest.new("t", :create, :fail, transaction_id: tx)
        client.execute_ingest(command, people(pool, 7)).should eq(1)
        service.rows("t").should be_nil
        client.commit(tx)
        service.rows("t").should eq([{7_i64, "p7"}])
      end
    end
  end

  it "hands batches to the service while the client is still sending" do
    with_checked_pool do |pool|
      with_ledger(pool) do |client, service|
        seen = Channel(Int32).new(10)
        service.on_ingest_batch = ->(index : Int32) { seen.send(index) }
        source = LazyStream.new(LedgerService::SCHEMA) do |index|
          # The server must have loaded the previous batch before the next one exists
          seen.receive.should eq(index - 1) if index > 0
          index < 3 ? people(pool, index.to_i64).next_batch : nil
        end
        client.execute_ingest(SQL::CommandStatementIngest.new("t", :create, :fail), source).should eq(3)
      end
    end
  end
end

private class LazyStream
  include Arrow::BatchStream
  getter schema : Arrow::Schema
  @index = -1

  def initialize(@schema, &@block : Int32 -> Arrow::RecordBatch?)
  end

  def next_batch : Arrow::RecordBatch?
    @block.call(@index += 1)
  end

  def close : Nil
  end
end

describe "Flight SQL key metadata" do
  it "describes primary and foreign keys" do
    with_checked_pool do |pool|
      with_ledger(pool) do |client|
        rows(client.get_primary_keys("people", catalog: "main")).should eq([["main", "NULL", "people", "id", "people_pk", "1"]])
        key = ->(catalog : String, fk_schema : String) do
          [[catalog, "NULL", "people", "id", "NULL", fk_schema, "orders", "person_id", "1", "fk", "pk", "0", "1"]]
        end
        rows(client.get_exported_keys("people")).should eq(key.call("NULL", "NULL"))
        rows(client.get_imported_keys("orders")).should eq(key.call("NULL", "NULL"))
        rows(client.get_cross_reference("people", "orders", pk_catalog: "c", fk_db_schema: "s")).should eq(key.call("c", "s"))
      end
    end
  end

  it "answers what a service does not describe with empty results" do
    with_checked_pool do |pool|
      with_ledger(pool) do |client|
        stream = client.get_xdbc_type_info(4)
        stream.schema.fields.size.should eq(19)
        stream.next_batch.should be_nil
        stream.close
      end
    end
  end

  describe "server descriptions" do
    values = {
      SQL::SqlInfo::FLIGHT_SQL_SERVER_NAME        => "Ledger",
      SQL::SqlInfo::FLIGHT_SQL_SERVER_SQL         => true,
      SQL::SqlInfo::FLIGHT_SQL_SERVER_SUBSTRAIT   => false,
      SQL::SqlInfo::FLIGHT_SQL_SERVER_TRANSACTION => 2,
                                          100_u32 => 5_000_000_000_i64,
                                          508_u32 => ["ABS", "", "a much longer keyword"],
                                          509_u32 => [] of String,
                                          517_u32 => {1 => [2, 3], 4 => [] of Int32},
                                          518_u32 => {} of Int32 => Array(Int32),
    } of UInt32 => SQL::InfoValue

    it "carry values of every type" do
      with_checked_pool do |pool|
        with_ledger(pool) do |client, service|
          client.get_sql_info_values.should be_empty
          service.sql_info = values
          client.get_sql_info_values.should eq(values)
          client.get_sql_info_values([517_u32, 999_u32, 4_u32]).should eq({517_u32 => {1 => [2, 3], 4 => [] of Int32}, 4_u32 => true})
          client.get_sql_info([0_u32, 4_u32, 8_u32]).should eq({0_u32 => "Ledger", 4_u32 => "true", 8_u32 => "2"})
        end
      end
    end

    it "follow the schema of the specification" do
      value = SQL::FlightSqlSchemas.get_sql_info[1]
      value.nullable?.should be_false
      value.data_type.union_mode.should eq(Arrow::UnionMode::Dense)
      fields = value.data_type.child_fields.not_nil!
      fields.map(&.name).should eq(%w[string_value bool_value bigint_value int32_bitmask string_list int32_to_int32_list_map])
      fields.map(&.nullable?).uniq!.should eq([false])
      SQL::FlightSqlSchemas.get_xdbc_type_info[5].data_type.child_field.nullable?.should be_false
    end

    it "read unions with other members, and the strings of earlier versions" do
      with_checked_pool do |pool|
        schema = Arrow::Schema.new([
          Arrow::Field.new("info_name", Arrow::DataType.uint32, nullable: false),
          Arrow::Field.new("value", Arrow::DataType.utf8_view, nullable: true),
        ])
        batch = Arrow::RecordBatch.new(schema, [
          Arrow::UInt32Array.from_values([0_u32, 1_u32], pool: pool),
          Arrow::Utf8ViewArray.from_nullable(["old", nil], pool: pool),
        ] of Arrow::ColumnArray)
        SQL::InfoValues.read(Arrow::SingleBatchStream.new(schema, batch)).should eq({0_u32 => "old"})

        type = Arrow::DataType.union([
          Arrow::Field.new("d", Arrow::DataType.float64), Arrow::Field.new("s", Arrow::DataType.utf8_view),
        ], Arrow::UnionMode::Dense, [7_i8, 3_i8])
        builder = Arrow::UnionArrayBuilder.new(type, 2, pool)
        builder.append(7)
        builder.append(3)
        union = builder.finish([
          Arrow::Float64Array.from_values([1.5], pool: pool), Arrow::Utf8ViewArray.from_values(["x"], pool: pool),
        ] of Arrow::ColumnArray)
        builder.release
        schema = Arrow::Schema.new([schema[0], Arrow::Field.new("value", type)])
        batch = Arrow::RecordBatch.new(schema, [Arrow::UInt32Array.from_values([5_u32, 6_u32], pool: pool), union] of Arrow::ColumnArray)
        SQL::InfoValues.read(Arrow::SingleBatchStream.new(schema, batch)).should eq({6_u32 => "x"})
      end
    end

    it "list data types" do
      with_checked_pool do |pool|
        with_ledger(pool) do |client, service|
          types = [
            SQL::XdbcTypeInfo.new(
              "VARCHAR", 12, column_size: 255, literal_prefix: "'", literal_suffix: "'", create_params: ["length"],
              case_sensitive: true, local_type_name: "text",
            ),
            SQL::XdbcTypeInfo.new(
              "TIMESTAMP", 93, sql_data_type: 9, datetime_subcode: 3, minimum_scale: 0, maximum_scale: 9, nullable: 0,
              searchable: 2, unsigned_attribute: false, fixed_prec_scale: true, auto_increment: false,
              num_prec_radix: 10, interval_precision: 1, create_params: [] of String,
            ),
          ]
          service.xdbc_type_info = types.reverse
          SQL::XdbcTypeInfo.read(client.get_xdbc_type_info).should eq(types)
          SQL::XdbcTypeInfo.read(client.get_xdbc_type_info(93)).should eq([types[1]])
          SQL::XdbcTypeInfo.read(client.get_xdbc_type_info(0)).should be_empty
        end
      end
    end
  end
end

# A server whose metadata has numbers where the specification has strings.
private class NumericMetadataService < LedgerService
  def do_get_catalogs(cmd : SQL::CommandGetCatalogs) : Arrow::BatchStream
    numbers("catalog_name")
  end

  def do_get_db_schemas(cmd : SQL::CommandGetDbSchemas) : Arrow::BatchStream
    numbers("catalog_name", "db_schema_name")
  end

  def do_get_tables(cmd : SQL::CommandGetTables) : Arrow::BatchStream
    numbers("catalog_name", "db_schema_name", "table_name", "table_type")
  end

  def do_get_table_types(cmd : SQL::CommandGetTableTypes) : Arrow::BatchStream
    numbers("table_type")
  end

  private def numbers(*names : String) : Arrow::BatchStream
    schema = Arrow::Schema.new(names.to_a.map { |name| Arrow::Field.new(name, Arrow::DataType.int32) })
    columns = names.to_a.map { Arrow::Int32Array.from_values([1], pool: @pool).as(Arrow::ColumnArray) }
    Arrow::SingleBatchStream.new(schema, Arrow::RecordBatch.new(schema, columns))
  end
end

describe "Flight SQL peers that break the protocol" do
  it "raises Arrow::Error for metadata of other types" do
    with_checked_pool do |pool|
      server = Arrow::Flight::FlightServer.new(NumericMetadataService.new(pool), port: 0, pool: pool)
      server.start
      client = SQL::Client.connect("127.0.0.1", server.port, pool)
      begin
        expect_raises(Arrow::Error, "catalog_name") { client.get_catalogs }
        expect_raises(Arrow::Error, "catalog_name") { client.get_db_schemas }
        expect_raises(Arrow::Error, "catalog_name") { client.get_tables }
        expect_raises(Arrow::Error, "table_type") { client.get_table_types }
      ensure
        client.close
        server.stop
      end
    end
  end

  it "releases uploaded parameters if their command is malformed" do
    with_checked_pool do |pool|
      service = LedgerService.new(pool)
      {SQL::TYPE_URL_COMMAND_PREPARED_STATEMENT_QUERY, SQL::TYPE_URL_COMMAND_PREPARED_STATEMENT_UPDATE}.each do |url|
        # A length of 100 with nothing behind it
        command = SQL::ProtobufAny.pack(url, Bytes[0x0a, 100])
        descriptor = Arrow::Flight::FlightDescriptor.new(Arrow::Flight::DescriptorType::Cmd, command, [] of String)
        batch = people(pool, 1).next_batch.not_nil!
        expect_raises(Arrow::Error) { service.do_put(descriptor, LedgerService::SCHEMA, [batch]) }
      end
    end
  end
end
