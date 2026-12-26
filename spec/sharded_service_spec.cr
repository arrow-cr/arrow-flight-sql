require "./spec_helper"

private alias Sql = Arrow::FlightSql
private alias Flight = Arrow::Flight

private INT_SCHEMA = Arrow::Schema.new([Arrow::Field.new("v", Arrow::DataType.int64, nullable: false)])

# Behaves like distributed, stateless Flight SQL servers: results are split over several
# endpoints and prepared-statement parameters live in the handle returned by `DoPut`.
private class ShardedSqlService
  include Sql::Service

  getter updates = [] of String

  def initialize(@pool : Arrow::MemoryPool)
  end

  private def info(schema : Arrow::Schema, descriptor : Flight::FlightDescriptor, tickets : Array(String)) : Flight::FlightInfo
    endpoints = tickets.map do |ticket|
      packed = Sql::ProtobufAny.pack(Sql::TYPE_URL_TICKET_STATEMENT_QUERY, Sql::TicketStatementQuery.new(ticket.to_slice).to_protobuf)
      Flight::FlightEndpoint.new(Flight::Ticket.new(packed))
    end
    Flight::FlightInfo.new(Flight::WireCodec.encode_schema(schema), descriptor, endpoints)
  end

  def get_flight_info_statement(cmd : Sql::CommandStatementQuery, descriptor : Flight::FlightDescriptor) : Flight::FlightInfo
    case cmd.query
    when "sharded"         then info(INT_SCHEMA, descriptor, ["1", "2", "3"])
    when "sharded failure" then info(INT_SCHEMA, descriptor, ["1", "bad"])
    when "none"            then info(INT_SCHEMA, descriptor, [] of String)
    when "drifted"
      # Advertises another type than the stream carries
      info(Arrow::Schema.new([Arrow::Field.new("v", Arrow::DataType.float64, nullable: false)]), descriptor, ["1"])
    else
      raise Arrow::UnsupportedError.new(cmd.query)
    end
  end

  def do_get_statement(ticket : Sql::TicketStatementQuery, raw_ticket : Bytes) : Arrow::BatchStream
    value = String.new(ticket.statement_handle).to_i64? || raise Arrow::Error.new("shard lost")
    batch = Arrow::RecordBatch.new(INT_SCHEMA, [Arrow::Int64Array.from_values([value], pool: @pool)] of Arrow::ColumnArray)
    Arrow::SingleBatchStream.new(INT_SCHEMA, batch)
  end

  def do_action_create_prepared_statement(req : Sql::ActionCreatePreparedStatementRequest) : Sql::ActionCreatePreparedStatementResult
    encoded = Flight::WireCodec.encode_schema(INT_SCHEMA)
    Sql::ActionCreatePreparedStatementResult.new("unbound".to_slice, encoded, encoded)
  end

  def do_action_close_prepared_statement(req : Sql::ActionClosePreparedStatementRequest) : Nil
  end

  def do_put_prepared_statement_query(
    cmd : Sql::CommandPreparedStatementQuery, schema : Arrow::Schema, batches : Array(Arrow::RecordBatch),
  ) : Sql::DoPutPreparedStatementResult
    value = batches[0][0].as(Arrow::Int64Array)[0]
    batches.each(&.release)
    Sql::DoPutPreparedStatementResult.new(value.to_s.to_slice)
  end

  def get_flight_info_prepared_statement(cmd : Sql::CommandPreparedStatementQuery, descriptor : Flight::FlightDescriptor) : Flight::FlightInfo
    info(INT_SCHEMA, descriptor, [String.new(cmd.prepared_statement_handle), "9"])
  end

  def do_put_statement_update(cmd : Sql::CommandStatementUpdate) : Int64
    @updates << cmd.query
    42_i64
  end

  def do_put_prepared_statement_update(
    cmd : Sql::CommandPreparedStatementUpdate, schema : Arrow::Schema, batches : Array(Arrow::RecordBatch),
  ) : Int64
    @updates << String.new(cmd.prepared_statement_handle)
    rows = batches.sum(&.row_count).to_i64
    batches.each(&.release)
    rows
  end
end

private def with_sharded_client(&)
  with_checked_pool do |server_pool|
    with_checked_pool do |client_pool|
      service = ShardedSqlService.new(server_pool)
      ctx = Fiber::ExecutionContext::Parallel.new("flight-sql-sharded", maximum: 2)
      server = Flight::FlightServer.new(service, host: "127.0.0.1", port: 0, pool: server_pool, exec_ctx: ctx)
      server.start
      client = Sql::Client.connect("127.0.0.1", server.port, pool: client_pool)
      begin
        yield client, service, client_pool
      ensure
        client.close
        server.stop
      end
    end
  end
end

private def values(stream : Arrow::BatchStream) : Array(Int64)
  values(stream.collect_batches)
ensure
  stream.close
end

private def values(batches : Array(Arrow::RecordBatch)) : Array(Int64)
  batches.flat_map { |batch| batch["v"].as(Arrow::Int64Array).to_a.map(&.not_nil!) }
ensure
  batches.each(&.release)
end

private def int_batch(ints : Array(Int64), pool : Arrow::MemoryPool) : Arrow::RecordBatch
  Arrow::RecordBatch.new(INT_SCHEMA, [Arrow::Int64Array.from_values(ints, pool: pool)] of Arrow::ColumnArray)
end

# Valid encodings of `field` with every wire type but `type`.
private def mistyped(field : Int32, type : UInt8) : Array(Bytes)
  payloads = {0_u8 => Bytes[0x81, 0x01], 1_u8 => Bytes.new(8, 7_u8), 2_u8 => "\u0002\u0008\u0001".to_slice, 5_u8 => Bytes.new(4, 9_u8)}
  payloads.reject(type).map do |wire_type, payload|
    IO::Memory.new.tap do |io|
      tag = (field << 3) | wire_type
      while tag > 127
        io.write_byte((tag & 0x7F | 0x80).to_u8)
        tag >>= 7
      end
      io.write_byte(tag.to_u8)
      io.write(payload)
    end.to_slice
  end
end

# Expects each field of `bytes` to survive the same field with other wire types after it.
private def expect_mistyped_ignored(bytes : Bytes, & : Bytes -> Bytes) : Nil
  reader = Arrow::Flight::Protobuf::SliceReader.new(bytes)
  types = {} of Int32 => UInt8
  reader.each_field do |field, wire_type|
    types[field] = wire_type
    reader.skip(wire_type)
  end
  types.should_not be_empty
  types.each do |field, wire_type|
    mistyped(field, wire_type).each { |extra| (yield bytes + extra).hexstring.should eq(bytes.hexstring) }
  end
end

describe "Arrow::FlightSql::Client against sharded, stateless servers" do
  it "streams the batches of every endpoint" do
    with_sharded_client do |client|
      info, stream = client.execute_stream("sharded")
      info.endpoints.size.should eq(3)
      stream.schema.column_names.should eq(["v"])
      values(stream).should eq([1, 2, 3])

      # Closing after the first shard leaves nothing behind
      _, partial = client.execute_stream("sharded")
      partial.next_batch.not_nil!.release
      partial.close
      partial.next_batch.should be_nil

      _, failing = client.execute_stream("sharded failure")
      failing.next_batch.not_nil!.release
      expect_raises(Arrow::Error, /shard lost/) { failing.next_batch }
      failing.next_batch.should be_nil
      failing.close

      expect_raises(Arrow::Error, /no endpoints/) { client.execute_stream("none") }
    end
  end

  it "decodes results with the schema of the stream, not the one advertised by FlightInfo" do
    with_sharded_client do |client|
      schema, batches = client.execute("drifted")
      schema.fields[0].data_type.should eq(Arrow::DataType.int64)
      values(batches).should eq([1])
    end
  end

  it "adopts the updated handle returned when parameters are bound" do
    with_sharded_client do |client, _, pool|
      prepared = client.prepare("SELECT ?")
      batch = int_batch([7_i64], pool)
      prepared.set_parameters(batch, pool)
      batch.release
      String.new(prepared.handle).should eq("7")
      values(prepared.execute[1]).should eq([7, 9])
      values(prepared.execute_stream[1]).should eq([7, 9])
      prepared.close
    end
  end

  it "executes updates and returns the affected row count" do
    with_sharded_client do |client, service, pool|
      client.execute_update("DELETE FROM t").should eq(42)

      prepared = client.prepare("INSERT INTO t VALUES (?)")
      batch = int_batch([1_i64, 2_i64, 3_i64], pool)
      prepared.execute_update(Arrow::SingleBatchStream.new(INT_SCHEMA, batch), pool).should eq(3)
      prepared.execute_update.should eq(0)
      service.updates.should eq(["DELETE FROM t", "unbound", "unbound"])
    end
  end

  it "tolerates unknown enum values and negative row counts" do
    # -1, encoded as every negative protobuf enum value is: a 64-bit varint
    Sql::ActionCancelQueryResult.from_protobuf("08ffffffffffffffffff01".hexbytes).result.should eq(Sql::CancelResult::Unspecified)
    Sql::ActionCancelQueryResult.from_protobuf("0863".hexbytes).result.should eq(Sql::CancelResult::Unspecified)
    Sql::DoPutUpdateResult.from_protobuf(Sql::DoPutUpdateResult.new(-1_i64).to_protobuf).record_count.should eq(-1)
  end

  it "ignores known fields with another wire type, as unknown ones" do
    plan = Sql::SubstraitPlan.new("p".to_slice, "v")
    {
      Sql::ProtobufAny.new("u", "v".to_slice),
      Sql::CommandStatementQuery.new("q", "t".to_slice), plan,
      Sql::CommandStatementSubstraitPlan.new(plan, "t".to_slice),
      Sql::TicketStatementQuery.new("h".to_slice),
      Sql::CommandPreparedStatementQuery.new("h".to_slice),
      Sql::CommandStatementUpdate.new("q", "t".to_slice),
      Sql::DoPutUpdateResult.new(7_i64),
      Sql::ActionCreatePreparedStatementRequest.new("q", "t".to_slice),
      Sql::ActionCreatePreparedStatementResult.new("h".to_slice, "d".to_slice, "p".to_slice),
      Sql::ActionCancelQueryResult.new(Sql::CancelResult::Cancelled),
      Sql::CommandGetDbSchemas.new("c", "s"),
      Sql::CommandGetTables.new("c", "s", "t", ["VIEW"], true),
      Sql::CommandGetPrimaryKeys.new("c", "s", "t"),
      Sql::CommandGetXdbcTypeInfo.new(4),
      Sql::ActionEndTransactionRequest.new("t".to_slice, Sql::EndTransaction::Commit),
      Sql::ActionBeginSavepointRequest.new("t".to_slice, "n"),
    }.each do |message|
      expect_mistyped_ignored(message.to_protobuf) { |bytes| message.class.from_protobuf(bytes).to_protobuf }
    end
    ingest = Sql::CommandStatementIngest.new(
      "t", Sql::TableNotExistOption::Create, Sql::TableExistsOption::Append, "s", "c", true, "x".to_slice, {"k" => "v"}
    )
    expect_mistyped_ignored(ingest.to_protobuf) { |bytes| Sql::CommandStatementIngest.from_protobuf(bytes).to_protobuf }
  end
end
