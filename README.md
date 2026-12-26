# arrow-flight-sql

Pure-Crystal Apache Arrow Flight SQL wire protocol (`Arrow::FlightSql`), abstract server service mixin (`Arrow::FlightSql::Service`), and streaming client (`Arrow::FlightSql::Client`).

Part of the [arrow-cr](https://github.com/arrow-cr) workspace.

## Features

- **Flight SQL wire protocol (`Arrow::FlightSql`)**: zero-copy `google.protobuf.Any` packing (`ProtobufAny`) and codecs for all commands and actions of `FlightSql.proto`: ad-hoc and prepared statements, Substrait plans, updates, bulk ingestion, transactions, savepoints, cancellation, and catalog, type and key metadata.
- **Server mixin (`Arrow::FlightSql::Service`)**: implements `Arrow::Flight::FlightService` and dispatches to handler methods to override. Whatever is not overridden is answered with an empty result (metadata) or `UNIMPLEMENTED`. Override `#sql_info` and `#xdbc_type_info` to describe the server.
- **Client (`Arrow::FlightSql::Client`)**:
  - queries (`#execute`, `#execute_stream`, `#execute_substrait_stream`), updates (`#execute_update`, `#execute_substrait_update`), planning without fetching (`#plan`, `#plan_substrait`, `#stream`), bulk ingestion (`#execute_ingest`) and prepared statements (`#prepare`, `#prepare_substrait`)
  - transactions (`#transaction`, `#begin_transaction`, `#commit`, `#rollback`) and savepoints (`#begin_savepoint`, `#release_savepoint`, `#rollback_savepoint`)
  - metadata (`#get_catalogs`, `#get_db_schemas`, `#get_tables`, `#get_table_types`, `#get_sql_info`, `#get_primary_keys`, `#get_exported_keys`, `#get_imported_keys`, `#get_cross_reference`, `#get_xdbc_type_info`)
  - lifecycle of results (`#cancel_flight_info`, `#cancel_query`, `#renew_flight_endpoint`)

Results are fetched from the locations named by their endpoints. If none of them can be reached, the server that planned the query is asked instead; pass an `Arrow::Flight::EndpointClient` to `Client.new` to change that. `Client.connect` takes all options of `Arrow::Flight::FlightClient.connect`, such as TLS, timeouts and limits.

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

## Transactions and Bulk Ingestion

```crystal
client.transaction do |tx|
  client.execute_update("DELETE FROM events WHERE day = '2024-01-01'", tx)
  client.execute_ingest(
    Arrow::FlightSql::CommandStatementIngest.new(
      "events", if_not_exist: :create, if_exists: :append, transaction_id: tx,
    ),
    batches, # an Arrow::BatchStream, sent as the server consumes it
  )
end # commits, or rolls back if the block raises
```

A service supports them by overriding `do_action_begin_transaction`, `do_action_end_transaction` and `do_put_statement_ingest`, which reads the upload batch by batch:

```crystal
def do_put_statement_ingest(cmd : Arrow::FlightSql::CommandStatementIngest, reader : Arrow::Flight::FlightDataReader) : Int64
  rows = 0_i64
  while batch = reader.next_batch
    begin
      rows += append(cmd.table, batch)
    ensure
      batch.release
    end
  end
  rows
end
```

## Describing the Server

Clients such as the ADBC and JDBC drivers ask a server what it supports. A service answers with a value per `SqlInfo` code: a `String`, `Bool`, `Int64`, `Int32`, `Array(String)` or `Hash(Int32, Array(Int32))`, sent as the dense union that the specification asks for.

```crystal
def sql_info : Hash(UInt32, Arrow::FlightSql::InfoValue)
  {
    Arrow::FlightSql::SqlInfo::FLIGHT_SQL_SERVER_NAME        => "My server",
    Arrow::FlightSql::SqlInfo::FLIGHT_SQL_SERVER_SQL         => true,
    Arrow::FlightSql::SqlInfo::FLIGHT_SQL_SERVER_TRANSACTION => Arrow::FlightSql::SupportedTransaction::Transaction.value,
  } of UInt32 => Arrow::FlightSql::InfoValue
end

def xdbc_type_info : Array(Arrow::FlightSql::XdbcTypeInfo)
  [Arrow::FlightSql::XdbcTypeInfo.new("VARCHAR", 12, literal_prefix: "'", literal_suffix: "'", create_params: ["length"])]
end
```

```crystal
client.get_sql_info_values # => {0 => "My server", 4 => true, 8 => 1}
Arrow::FlightSql::XdbcTypeInfo.read(client.get_xdbc_type_info)
```

## Testing

```bash
crystal spec
crystal spec --release -Darrow_gc_stress # finds buffers used after they were garbage-collected
```

## License

MIT
