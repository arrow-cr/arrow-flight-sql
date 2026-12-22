require "./spec_helper"

# Lightweight in-memory Flight SQL service implementing Arrow::FlightSql::Service
# for standalone round-trip testing.
private class TestFlightSqlService
  include Arrow::FlightSql::Service

  getter pool : Arrow::MemoryPool
  getter location_uri : String
  getter cancelled_tickets : Array(String)

  @mutex = Sync::Mutex.new
  @prepared = {} of String => {String, Int64?}
  @next_prep_id = 0
  @sample_schema : Arrow::Schema

  def initialize(@pool : Arrow::MemoryPool, @location_uri : String = "grpc://127.0.0.1:8815")
    @cancelled_tickets = [] of String
    @sample_schema = Arrow::Schema.new([
      Arrow::Field.new("id", Arrow::DataType.int64, nullable: false),
      Arrow::Field.new("region", Arrow::DataType.utf8_view, nullable: false),
    ])
  end

  def flight_sql_location_uri : String
    @location_uri
  end

  def get_flight_info_statement(
    cmd : Arrow::FlightSql::CommandStatementQuery,
    descriptor : Arrow::Flight::FlightDescriptor,
  ) : Arrow::Flight::FlightInfo
    ticket_msg = Arrow::FlightSql::TicketStatementQuery.new(cmd.query.to_slice)
    ticket_bytes = Arrow::FlightSql::ProtobufAny.pack(
      Arrow::FlightSql::TYPE_URL_TICKET_STATEMENT_QUERY,
      ticket_msg.to_protobuf
    )
    make_flight_sql_info(@sample_schema, descriptor, ticket_bytes)
  end

  def do_get_statement(
    ticket : Arrow::FlightSql::TicketStatementQuery,
    raw_ticket : Bytes,
  ) : Arrow::BatchStream
    sql = String.new(ticket.statement_handle)
    min_id = sql.includes?("WHERE id >= 2") ? 2_i64 : 1_i64
    build_result_stream(min_id)
  end

  def do_action_create_prepared_statement(
    req : Arrow::FlightSql::ActionCreatePreparedStatementRequest,
  ) : Arrow::FlightSql::ActionCreatePreparedStatementResult
    handle = @mutex.synchronize do
      @next_prep_id += 1
      h = "ps-#{@next_prep_id}"
      @prepared[h] = {req.query, nil}
      h
    end
    param_schema = if req.query.includes?("$1")
                     Arrow::Schema.new([Arrow::Field.new("$1", Arrow::DataType.int64, nullable: false)])
                   else
                     nil
                   end
    Arrow::FlightSql::ActionCreatePreparedStatementResult.new(
      prepared_statement_handle: handle.to_slice,
      dataset_schema: Arrow::Flight::WireCodec.encode_schema(@sample_schema),
      parameter_schema: param_schema ? Arrow::Flight::WireCodec.encode_schema(param_schema) : Bytes.empty,
    )
  end

  def do_action_close_prepared_statement(
    req : Arrow::FlightSql::ActionClosePreparedStatementRequest,
  ) : Nil
    @mutex.synchronize { @prepared.delete(String.new(req.prepared_statement_handle)) }
  end

  def do_put_prepared_statement_query(
    cmd : Arrow::FlightSql::CommandPreparedStatementQuery,
    schema : Arrow::Schema,
    batches : Array(Arrow::RecordBatch),
  ) : Arrow::FlightSql::DoPutPreparedStatementResult
    handle = String.new(cmd.prepared_statement_handle)
    bound_val : Int64? = nil
    begin
      if !batches.empty? && batches[0].row_count > 0
        bound_val = batches[0][0].as(Arrow::Int64Array)[0]
      end
    ensure
      batches.each(&.release)
    end
    @mutex.synchronize do
      entry = @prepared[handle]? || raise Arrow::Error.new("Unknown prepared handle #{handle}")
      @prepared[handle] = {entry[0], bound_val}
    end
    Arrow::FlightSql::DoPutPreparedStatementResult.new(cmd.prepared_statement_handle)
  end

  def get_flight_info_prepared_statement(
    cmd : Arrow::FlightSql::CommandPreparedStatementQuery,
    descriptor : Arrow::Flight::FlightDescriptor,
  ) : Arrow::Flight::FlightInfo
    handle = String.new(cmd.prepared_statement_handle)
    @mutex.synchronize do
      raise Arrow::Error.new("Unknown prepared handle #{handle}") unless @prepared.has_key?(handle)
    end
    make_flight_sql_info(@sample_schema, descriptor, descriptor.cmd)
  end

  def do_get_prepared_statement(
    cmd : Arrow::FlightSql::CommandPreparedStatementQuery,
    raw_ticket : Bytes,
  ) : Arrow::BatchStream
    handle = String.new(cmd.prepared_statement_handle)
    min_id = @mutex.synchronize do
      entry = @prepared[handle]? || raise Arrow::Error.new("Unknown prepared handle #{handle}")
      entry[1] || 1_i64
    end
    build_result_stream(min_id)
  end

  def do_action_cancel_query(
    req : Arrow::FlightSql::ActionCancelQueryRequest,
  ) : Arrow::FlightSql::ActionCancelQueryResult
    fi = Arrow::Flight::FlightInfo.from_proto(req.info)
    @mutex.synchronize do
      fi.endpoints.each { |ep| @cancelled_tickets << ep.ticket.ticket.hexstring }
    end
    Arrow::FlightSql::ActionCancelQueryResult.new(Arrow::FlightSql::CancelResult::Cancelled)
  end

  def do_get_catalogs(cmd : Arrow::FlightSql::CommandGetCatalogs) : Arrow::BatchStream
    schema = Arrow::FlightSql::FlightSqlSchemas.get_catalogs
    batch = Arrow::RecordBatch.new(schema, [
      Arrow::Utf8ViewArray.from_values(["analytics", "main"], pool: @pool).as(Arrow::ColumnArray),
    ])
    Arrow::SingleBatchStream.new(schema, batch)
  end

  def do_get_db_schemas(cmd : Arrow::FlightSql::CommandGetDbSchemas) : Arrow::BatchStream
    schema = Arrow::FlightSql::FlightSqlSchemas.get_db_schemas
    rows = [{"analytics", "events"}, {"main", "public"}]
    if c = cmd.catalog
      rows = rows.select { |(cat, _)| cat == c }
    end
    if rows.empty?
      return Arrow::SingleBatchStream.new(schema, nil)
    end
    batch = Arrow::RecordBatch.new(schema, [
      Arrow::Utf8ViewArray.from_values(rows.map(&.[0]), pool: @pool).as(Arrow::ColumnArray),
      Arrow::Utf8ViewArray.from_values(rows.map(&.[1]), pool: @pool).as(Arrow::ColumnArray),
    ])
    Arrow::SingleBatchStream.new(schema, batch)
  end

  def do_get_tables(cmd : Arrow::FlightSql::CommandGetTables) : Arrow::BatchStream
    schema = Arrow::FlightSql::FlightSqlSchemas.get_tables(cmd.include_schema?)
    cols = [
      Arrow::Utf8ViewArray.from_values(["main"], pool: @pool).as(Arrow::ColumnArray),
      Arrow::Utf8ViewArray.from_values(["public"], pool: @pool).as(Arrow::ColumnArray),
      Arrow::Utf8ViewArray.from_values(["orders"], pool: @pool).as(Arrow::ColumnArray),
      Arrow::Utf8ViewArray.from_values(["TABLE"], pool: @pool).as(Arrow::ColumnArray),
    ]
    if cmd.include_schema?
      cols << Arrow::BinaryViewArray.from_values([Arrow::Flight::WireCodec.encode_schema(@sample_schema)], pool: @pool).as(Arrow::ColumnArray)
    end
    Arrow::SingleBatchStream.new(schema, Arrow::RecordBatch.new(schema, cols))
  end

  def do_get_table_types(cmd : Arrow::FlightSql::CommandGetTableTypes) : Arrow::BatchStream
    schema = Arrow::FlightSql::FlightSqlSchemas.get_table_types
    batch = Arrow::RecordBatch.new(schema, [
      Arrow::Utf8ViewArray.from_values(["TABLE", "VIEW"], pool: @pool).as(Arrow::ColumnArray),
    ])
    Arrow::SingleBatchStream.new(schema, batch)
  end

  def do_get_sql_info(cmd : Arrow::FlightSql::CommandGetSqlInfo) : Arrow::BatchStream
    schema = Arrow::FlightSql::FlightSqlSchemas.get_sql_info
    all = {
      Arrow::FlightSql::SqlInfo::FLIGHT_SQL_SERVER_NAME    => "ArrowTestSQL",
      Arrow::FlightSql::SqlInfo::FLIGHT_SQL_SERVER_VERSION => "1.0.0",
      Arrow::FlightSql::SqlInfo::FLIGHT_SQL_SERVER_SQL     => "true",
    }
    keys = [] of UInt32
    vals = [] of String
    target_keys = cmd.info.empty? ? all.keys : cmd.info
    target_keys.each do |k|
      if v = all[k]?
        keys << k
        vals << v
      end
    end
    return Arrow::SingleBatchStream.new(schema, nil) if keys.empty?
    batch = Arrow::RecordBatch.new(schema, [
      Arrow::UInt32Array.from_values(keys, pool: @pool).as(Arrow::ColumnArray),
      Arrow::Utf8ViewArray.from_values(vals, pool: @pool).as(Arrow::ColumnArray),
    ])
    Arrow::SingleBatchStream.new(schema, batch)
  end

  private def build_result_stream(min_id : Int64) : Arrow::BatchStream
    all_rows = [{1_i64, "east"}, {2_i64, "west"}, {3_i64, "north"}].select { |(id, _)| id >= min_id }
    return Arrow::SingleBatchStream.new(@sample_schema, nil) if all_rows.empty?
    batch = Arrow::RecordBatch.new(@sample_schema, [
      Arrow::Int64Array.from_values(all_rows.map(&.[0]), pool: @pool).as(Arrow::ColumnArray),
      Arrow::Utf8ViewArray.from_values(all_rows.map(&.[1]), pool: @pool).as(Arrow::ColumnArray),
    ])
    Arrow::SingleBatchStream.new(@sample_schema, batch)
  end
end

describe "Arrow::FlightSql" do
  describe "Protobuf wire encoding & google.protobuf.Any packing" do
    it "round-trips ProtobufAny and all official Flight SQL messages" do
      csq = Arrow::FlightSql::CommandStatementQuery.new("SELECT 1", "tx-42".to_slice)
      packed = Arrow::FlightSql::ProtobufAny.pack(Arrow::FlightSql::TYPE_URL_COMMAND_STATEMENT_QUERY, csq.to_protobuf)
      any = Arrow::FlightSql::ProtobufAny.unpack(packed)
      any.type_url.should eq(Arrow::FlightSql::TYPE_URL_COMMAND_STATEMENT_QUERY)
      csq2 = Arrow::FlightSql::CommandStatementQuery.from_protobuf(any.value)
      csq2.query.should eq("SELECT 1")
      String.new(csq2.transaction_id.not_nil!).should eq("tx-42")

      Arrow::FlightSql::ProtobufAny.unpack?("SELECT * FROM sales".to_slice).should be_nil
      Arrow::FlightSql::ProtobufAny.unpack?(packed).should_not be_nil

      tsq = Arrow::FlightSql::TicketStatementQuery.new("stmt-handle-1".to_slice)
      String.new(Arrow::FlightSql::TicketStatementQuery.from_protobuf(tsq.to_protobuf).statement_handle).should eq("stmt-handle-1")

      cpsq = Arrow::FlightSql::CommandPreparedStatementQuery.new("prep-1".to_slice)
      String.new(Arrow::FlightSql::CommandPreparedStatementQuery.from_protobuf(cpsq.to_protobuf).prepared_statement_handle).should eq("prep-1")

      acreq = Arrow::FlightSql::ActionCreatePreparedStatementRequest.new("SELECT a FROM t", "tx-1".to_slice)
      acreq2 = Arrow::FlightSql::ActionCreatePreparedStatementRequest.from_protobuf(acreq.to_protobuf)
      acreq2.query.should eq("SELECT a FROM t")
      String.new(acreq2.transaction_id.not_nil!).should eq("tx-1")

      acres = Arrow::FlightSql::ActionCreatePreparedStatementResult.new("h1".to_slice, "ds".to_slice, "ps".to_slice)
      acres2 = Arrow::FlightSql::ActionCreatePreparedStatementResult.from_protobuf(acres.to_protobuf)
      String.new(acres2.prepared_statement_handle).should eq("h1")
      String.new(acres2.dataset_schema).should eq("ds")
      String.new(acres2.parameter_schema).should eq("ps")

      close_req = Arrow::FlightSql::ActionClosePreparedStatementRequest.new("h1".to_slice)
      String.new(Arrow::FlightSql::ActionClosePreparedStatementRequest.from_protobuf(close_req.to_protobuf).prepared_statement_handle).should eq("h1")

      put_res = Arrow::FlightSql::DoPutPreparedStatementResult.new("h1".to_slice)
      String.new(Arrow::FlightSql::DoPutPreparedStatementResult.from_protobuf(put_res.to_protobuf).prepared_statement_handle.not_nil!).should eq("h1")

      Arrow::FlightSql::CommandGetCatalogs.from_protobuf(Arrow::FlightSql::CommandGetCatalogs.new.to_protobuf).should be_a(Arrow::FlightSql::CommandGetCatalogs)
      Arrow::FlightSql::CommandGetTableTypes.from_protobuf(Arrow::FlightSql::CommandGetTableTypes.new.to_protobuf).should be_a(Arrow::FlightSql::CommandGetTableTypes)

      gds = Arrow::FlightSql::CommandGetDbSchemas.new("main", "pub%")
      gds2 = Arrow::FlightSql::CommandGetDbSchemas.from_protobuf(gds.to_protobuf)
      gds2.catalog.should eq("main")
      gds2.db_schema_filter_pattern.should eq("pub%")

      gt = Arrow::FlightSql::CommandGetTables.new(
        catalog: "main",
        db_schema_filter_pattern: "public",
        table_name_filter_pattern: "sales_%",
        table_types: ["TABLE", "STREAM"],
        include_schema: true
      )
      gt2 = Arrow::FlightSql::CommandGetTables.from_protobuf(gt.to_protobuf)
      gt2.catalog.should eq("main")
      gt2.db_schema_filter_pattern.should eq("public")
      gt2.table_name_filter_pattern.should eq("sales_%")
      gt2.table_types.should eq(["TABLE", "STREAM"])
      gt2.include_schema?.should be_true

      gsi = Arrow::FlightSql::CommandGetSqlInfo.new([
        Arrow::FlightSql::SqlInfo::FLIGHT_SQL_SERVER_NAME,
        Arrow::FlightSql::SqlInfo::FLIGHT_SQL_SERVER_VERSION,
        Arrow::FlightSql::SqlInfo::SQL_IDENTIFIER_QUOTE_CHAR,
      ])
      Arrow::FlightSql::CommandGetSqlInfo.from_protobuf(gsi.to_protobuf).info.should eq([0_u32, 1_u32, 504_u32])

      sp = Arrow::FlightSql::SubstraitPlan.new(Bytes[0x0a_u8, 0x02_u8, 0x10_u8, 0x2a_u8], "0.52.0")
      cssp = Arrow::FlightSql::CommandStatementSubstraitPlan.new(sp, "tx-sub-7".to_slice)
      packed_sub = Arrow::FlightSql::ProtobufAny.pack(
        Arrow::FlightSql::TYPE_URL_COMMAND_STATEMENT_SUBSTRAIT_PLAN,
        cssp.to_protobuf
      )
      any_sub = Arrow::FlightSql::ProtobufAny.unpack(packed_sub)
      cssp2 = Arrow::FlightSql::CommandStatementSubstraitPlan.from_protobuf(any_sub.value)
      cssp2.plan.not_nil!.version.should eq("0.52.0")
      String.new(cssp2.transaction_id.not_nil!).should eq("tx-sub-7")

      creq = Arrow::FlightSql::ActionCancelQueryRequest.new("info-bytes".to_slice)
      String.new(Arrow::FlightSql::ActionCancelQueryRequest.from_protobuf(creq.to_protobuf).info).should eq("info-bytes")
      cres = Arrow::FlightSql::ActionCancelQueryResult.new(Arrow::FlightSql::CancelResult::Cancelled)
      Arrow::FlightSql::ActionCancelQueryResult.from_protobuf(cres.to_protobuf).result.should eq(Arrow::FlightSql::CancelResult::Cancelled)
    end
  end

  describe "Arrow::FlightSql::Service & Client over Arrow::Flight::FlightServer" do
    it "executes ad-hoc queries, streaming, prepared statements with parameters, metadata discovery, and cancel_query with zero leaks" do
      with_checked_pool do |server_pool|
        with_checked_pool do |client_pool|
          ctx = Fiber::ExecutionContext::Parallel.new("flight-sql-spec", maximum: 2)
          service = TestFlightSqlService.new(server_pool)
          server = Arrow::Flight::FlightServer.new(service, host: "127.0.0.1", port: 0, pool: server_pool, exec_ctx: ctx)
          server.start

          client = Arrow::FlightSql::Client.connect("127.0.0.1", server.port, pool: client_pool)
          begin
            # 1. Ad-hoc query
            schema, batches = client.execute("SELECT id, region FROM orders WHERE id >= 2")
            begin
              schema.column_names.should eq(["id", "region"])
              batches.size.should eq(1)
              batches[0]["id"].as(Arrow::Int64Array).to_a.should eq([2_i64, 3_i64])
              batches[0]["region"].as(Arrow::Utf8ViewArray).to_a.should eq(["west", "north"])
            ensure
              batches.each(&.release)
            end

            # 2. Streaming execution + cancel_query
            info, stream = client.execute_stream("SELECT id, region FROM orders")
            begin
              got = stream.collect_batches
              got.sum(&.row_count).should eq(3)
              got.each(&.release)
            ensure
              stream.close
            end
            cancel_res = client.cancel_query(info)
            cancel_res.should eq(Arrow::FlightSql::CancelResult::Cancelled)
            service.cancelled_tickets.size.should eq(1)

            # 3. Prepared statement + parameter binding via DoPut
            prep = client.prepare("SELECT id, region FROM orders WHERE id >= $1")
            begin
              prep.dataset_schema.column_names.should eq(["id", "region"])
              prep.parameter_schema.not_nil!.column_names.should eq(["$1"])

              p_schema = prep.parameter_schema.not_nil!
              p_batch = Arrow::RecordBatch.new(p_schema, [
                Arrow::Int64Array.from_values([3_i64], pool: client_pool).as(Arrow::ColumnArray),
              ])
              begin
                prep.set_parameters(p_batch, client_pool)
              ensure
                p_batch.release
              end

              psch, pbatches = prep.execute
              begin
                psch.column_names.should eq(["id", "region"])
                pbatches[0]["id"].as(Arrow::Int64Array).to_a.should eq([3_i64])
                pbatches[0]["region"].as(Arrow::Utf8ViewArray).to_a.should eq(["north"])
              ensure
                pbatches.each(&.release)
              end
            ensure
              prep.close
            end

            # 4. Metadata discovery RPCs
            client.get_catalogs.should eq(["analytics", "main"])
            client.get_db_schemas.should eq([{"analytics", "events"}, {"main", "public"}])
            client.get_db_schemas(catalog: "main").should eq([{"main", "public"}])
            client.get_tables.should eq([{"main", "public", "orders", "TABLE"}])
            client.get_table_types.should eq(["TABLE", "VIEW"])

            info_all = client.get_sql_info
            info_all[Arrow::FlightSql::SqlInfo::FLIGHT_SQL_SERVER_NAME].should eq("ArrowTestSQL")
            info_all[Arrow::FlightSql::SqlInfo::FLIGHT_SQL_SERVER_VERSION].should eq("1.0.0")

            info_sub = client.get_sql_info([Arrow::FlightSql::SqlInfo::FLIGHT_SQL_SERVER_NAME])
            info_sub.should eq({Arrow::FlightSql::SqlInfo::FLIGHT_SQL_SERVER_NAME => "ArrowTestSQL"})
          ensure
            client.close
            server.stop
          end
        end
      end
    end
  end
end
