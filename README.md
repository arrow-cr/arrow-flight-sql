# querious-flight-sql

Apache Arrow Flight SQL protocol layer for Querious—the Crystal equivalent of Rust's `arrow-flight::sql` (`FlightSqlService` & `FlightSqlServiceClient`). Adds standard `arrow.flight.protocol.sql.*` SQL execution, prepared statements, Substrait execution, and catalog metadata RPCs on top of `querious-flight`.

## Features

- **Standard Flight SQL wire protocol:** Encodes and decodes `google.protobuf.Any`-wrapped `CommandStatementQuery`, `CommandStatementSubstraitPlan`, `CommandPreparedStatementQuery`, `TicketStatementQuery`, and `ActionCancelQueryRequest` messages.
- **Prepared statements with TTL & LRU eviction:** `FlightSqlService` manages server-side prepared statements (`ActionCreatePreparedStatementRequest`, `DoPut` parameter binding, and `ActionClosePreparedStatementRequest`).
- **Catalog & SQL metadata discovery:** Implements `CommandGetCatalogs`, `CommandGetDbSchemas`, `CommandGetTables`, `CommandGetTableTypes`, and `CommandGetSqlInfo` for BI tools, JDBC/ADBC drivers, and remote clients.
- **Ergonomic `FlightSqlClient`:** Provides `execute`, `execute_stream`, `prepare`, `cancel_query`, `get_catalogs`, `get_db_schemas`, `get_tables`, and `get_sql_info` over pooled Arrow Flight connections.

## Installation

Add this to your application's `shard.yml`:

```yaml
dependencies:
  querious-flight-sql:
    github: querious-cr/flight-sql
    branch: main
```

**Native prerequisites:** `libzstd-dev`, `pkg-config`, and `libssl-dev` (via `querious-flight`).

## Quick Example

```crystal
require "querious-flight-sql"

session = Querious::Session.new
service = Querious::Flight::FlightSqlService.new(session)
server = Querious::Flight::FlightServer.new(service, host: "127.0.0.1", port: 0)
server.start

client = Querious::Flight::FlightSqlClient.connect("127.0.0.1", server.port)
schema, batches = client.execute("SELECT 42 AS answer")
puts "Columns: #{schema.fields.map(&.name)}, rows: #{batches.sum(&.row_count)}"

batches.each(&.release)
client.close
server.stop
```

## Testing & Benchmarking

```bash
crystal spec
crystal spec -Dexecution_context
crystal run --release -Dexecution_context bench/benchmark.cr
```
