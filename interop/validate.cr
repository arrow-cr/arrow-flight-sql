require "process"
require "../src/querious-flight-sql"

def assert_true(cond : Bool, msg : String) : Nil
  raise "ASSERTION FAILED: #{msg}" unless cond
end

def assert_eq(actual, expected, msg : String) : Nil
  unless actual == expected
    raise "ASSERTION FAILED: #{msg} (expected #{expected.inspect}, got #{actual.inspect})"
  end
end

def run_cmd(exe : String, args : Array(String)) : {Int32, String, String}
  out_io = IO::Memory.new
  err_io = IO::Memory.new
  status = Process.run(exe, args, output: out_io, error: err_io)
  {status.exit_code, out_io.to_s, err_io.to_s}
end

def ensure_rust_bin(rs_dir : String, bin_name : String) : String
  rs_manifest = File.join(rs_dir, "Cargo.toml")
  rs_src = File.join(rs_dir, "src", "main.rs")
  rs_bin = File.join(rs_dir, "target", "release", bin_name)

  needs_build = !File.exists?(rs_bin)
  unless needs_build
    bin_mtime = File.info(rs_bin).modification_time
    if File.info(rs_manifest).modification_time > bin_mtime || File.info(rs_src).modification_time > bin_mtime
      needs_build = true
    end
  end

  if needs_build
    cargo = Process.find_executable("cargo") || raise "cargo not found in PATH"
    rc, _out, err = run_cmd(cargo, ["build", "--release", "--manifest-path", rs_manifest])
    assert_true(rc == 0, "cargo build failed:\n#{err}")
  end
  assert_true(File.exists?(rs_bin), "Rust binary missing at #{rs_bin}")
  rs_bin
end

puts "=== querious-flight-sql <-> Rust arrow-flight 58 FlightSqlServiceClient Validation ==="

rs_dir = File.expand_path("rs", __DIR__)
rs_bin = ensure_rust_bin(rs_dir, "querious_flight_sql_interop")

pool = Querious::Columnar::MemoryPool.new
ctx = Fiber::ExecutionContext::Parallel.new("flight-sql-interop", maximum: 2)
session = Querious::Session.new(Querious::RuntimeEnv.new(memory_pool: pool, execution_context: ctx))

customers_schema = Querious::Columnar::Schema.new([
  Querious::Columnar::Field.new("customer_id", Querious::Columnar::DataType.int64, nullable: false),
  Querious::Columnar::Field.new("name", Querious::Columnar::DataType.utf8_view, nullable: false),
  Querious::Columnar::Field.new("region", Querious::Columnar::DataType.utf8_view, nullable: true),
  Querious::Columnar::Field.new("vip", Querious::Columnar::DataType.boolean, nullable: true),
])
customers_batch = Querious::Columnar::RecordBatch.new(customers_schema, [
  Querious::Columnar::Int64Array.from_values([1_i64, 2_i64, 3_i64, 4_i64], pool: pool),
  Querious::Columnar::Utf8ViewArray.from_values(["Alice", "Bob", "Carol_long_customer_name", "Dave"], pool: pool),
  Querious::Columnar::Utf8ViewArray.from_nullable(["west", "east", nil, "west"], pool: pool),
  Querious::Columnar::BooleanArray.from_nullable([true, false, true, nil], pool: pool),
] of Querious::Columnar::ColumnArray)

orders_schema = Querious::Columnar::Schema.new([
  Querious::Columnar::Field.new("order_id", Querious::Columnar::DataType.int64, nullable: false),
  Querious::Columnar::Field.new("customer_id", Querious::Columnar::DataType.int64, nullable: false),
  Querious::Columnar::Field.new("amount", Querious::Columnar::DataType.float64, nullable: true),
  Querious::Columnar::Field.new("status", Querious::Columnar::DataType.utf8_view, nullable: true),
  Querious::Columnar::Field.new("note", Querious::Columnar::DataType.utf8_view, nullable: true),
])
orders_batch = Querious::Columnar::RecordBatch.new(orders_schema, [
  Querious::Columnar::Int64Array.from_values([101_i64, 102_i64, 103_i64, 104_i64, 105_i64, 106_i64], pool: pool),
  Querious::Columnar::Int64Array.from_values([1_i64, 2_i64, 1_i64, 3_i64, 4_i64, 2_i64], pool: pool),
  Querious::Columnar::Float64Array.from_nullable([120.5, 45.0, 80.25, nil, 250.0, 55.0], pool: pool),
  Querious::Columnar::Utf8ViewArray.from_nullable(["paid", "paid", "paid", "pending", "paid", nil], pool: pool),
  Querious::Columnar::Utf8ViewArray.from_nullable(
    ["fast", nil, "outline_order_note_over_12_bytes", "hold", "priority_shipping_note", "ok"],
    pool: pool,
  ),
] of Querious::Columnar::ColumnArray)

customers_tbl = session.register_batches("customers", customers_schema, [customers_batch])
orders_tbl = session.register_batches("orders", orders_schema, [orders_batch])

service = Querious::Flight::FlightSqlService.new(session)
server = Querious::Flight::FlightServer.new(service, host: "127.0.0.1", port: 0, pool: pool, exec_ctx: ctx)
server.start

begin
  rc, out, err = run_cmd(rs_bin, [server.port.to_s])
  assert_true(
    rc == 0 && out.includes?("RUST_FLIGHT_SQL_OK"),
    "Rust FlightSqlServiceClient failed (exit=#{rc}):\nSTDOUT: #{out}\nSTDERR: #{err}",
  )
ensure
  server.stop
  service.release_ingested
  customers_tbl.release
  orders_tbl.release
end

assert_eq(pool.used_bytes, 0_i64, "server MemoryPool used_bytes == 0 after shutdown")
assert_eq(pool.live_allocations, 0_i64, "server MemoryPool live_allocations == 0 after shutdown")

puts "  [PASS] Ad-hoc SQL (SELECT, WHERE, JOIN, GROUP BY, ORDER BY, nulls, strings, ints, floats)"
puts "  [PASS] Prepared statements (prepare, dataset_schema, repeated execute, parameterized $1/$2 bind, close)"
puts "  [PASS] Metadata RPCs (get_catalogs, get_db_schemas, get_tables w/ IPC table_schema, get_sql_info)"
puts "  [PASS] Zero MemoryPool leaks on Crystal server after shutdown (used_bytes=0, live_allocations=0)"
puts "PASS: querious-flight-sql Rust arrow-flight 58 FlightSqlServiceClient validation succeeded!"
