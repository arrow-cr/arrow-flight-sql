# arrow-flight-sql

Pure-Crystal Apache Arrow Flight SQL wire protocol (`Arrow::FlightSql`), abstract server service mixin (`Arrow::FlightSql::Service`), and streaming client (`Arrow::FlightSql::Client`).

Part of the [arrow-cr](https://github.com/arrow-cr) workspace.

## Features

- **Flight SQL Wire Protocol (`Arrow::FlightSql`)**: Zero-copy `google.protobuf.Any` packing/unpacking (`ProtobufAny`) and Protobuf v3 codecs for `CommandStatementQuery`, `CommandStatementSubstraitPlan`, `TicketStatementQuery`, `CommandPreparedStatementQuery`, `ActionCreatePreparedStatementRequest/Result`, `ActionClosePreparedStatementRequest`, `DoPutPreparedStatementResult`, `ActionCancelQueryRequest/Result`, `CommandGetCatalogs`, `CommandGetDbSchemas`, `CommandGetTables`, `CommandGetTableTypes`, `CommandGetSqlInfo`, and `SqlInfo` constants.
- **Abstract Server Mixin (`Arrow::FlightSql::Service`)**: Implements `Arrow::Flight::FlightService`, unpacking Flight SQL `Any` envelopes and dispatching to overridable handler methods for queries, prepared statements, parameter binding, cancellation, and catalog metadata discovery.
- **Streaming Client (`Arrow::FlightSql::Client`)**: Ad-hoc query execution (`#execute`, `#execute_stream`), query cancellation (`#cancel_query`), server-side prepared statements (`#prepare`, `PreparedStatement#set_parameters`, `#execute`, `#execute_stream`, `#close`), and metadata discovery (`#get_catalogs`, `#get_db_schemas`, `#get_tables`, `#get_table_types`, `#get_sql_info`).

## Installation

### Native Prerequisites

`arrow-flight-sql` depends transitively on `compress-cr/zstd` (via `arrow-flight`), which links against `libzstd` via `pkg-config`:

- **macOS (Homebrew)**: `brew install zstd pkg-config`
- **Debian / Ubuntu**: `sudo apt-get install libzstd-dev pkg-config`

### Shard Dependency

Add this to your application's `shard.yml`:

```yaml
dependencies:
  arrow-flight-sql:
    github: arrow-cr/arrow-flight-sql
    version: ~> 1.0.0
```

Then run `shards install`.

## Quick Example

```crystal
require "arrow-flight-sql"

class DemoSqlService
  include Arrow::FlightSql::Service

  def initialize(@schema : Arrow::Schema, @batch : Arrow::RecordBatch)
  end

  def get_flight_info_statement(
    cmd : Arrow::FlightSql::CommandStatementQuery,
    descriptor : Arrow::Flight::FlightDescriptor,
  ) : Arrow::Flight::FlightInfo
    ticket = Arrow::FlightSql::TicketStatementQuery.new(cmd.query.to_slice)
    packed = Arrow::FlightSql::ProtobufAny.pack(
      Arrow::FlightSql::TYPE_URL_TICKET_STATEMENT_QUERY,
      ticket.to_protobuf,
    )
    make_flight_sql_info(@schema, descriptor, packed)
  end

  def do_get_statement(
    ticket : Arrow::FlightSql::TicketStatementQuery,
    raw_ticket : Bytes,
  ) : Arrow::BatchStream
    Arrow::SingleBatchStream.new(@schema, @batch.retain)
  end
end

schema = Arrow::Schema.new([Arrow::Field.new("answer", Arrow::DataType.int64, nullable: false)])
batch = Arrow::RecordBatch.new(schema, [Arrow::Int64Array.from_values([42_i64])] of Arrow::ColumnArray)

server = Arrow::Flight::FlightServer.new(DemoSqlService.new(schema, batch), host: "127.0.0.1", port: 0)
server.start

begin
  client = Arrow::FlightSql::Client.connect("127.0.0.1", server.port)
  begin
    result_schema, batches = client.execute("SELECT 42 AS answer")
    begin
      puts "#{result_schema.fields[0].name} = #{batches[0]["answer"].as(Arrow::Int64Array)[0]}"
    ensure
      batches.each(&.release)
    end
  ensure
    client.close
  end
ensure
  server.stop
  batch.release
end
```

## Testing

```bash
crystal spec
```

## License

MIT
