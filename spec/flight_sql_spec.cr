require "./spec_helper"

describe "Querious Arrow Flight SQL" do
  describe "Protobuf wire encoding & google.protobuf.Any packing" do
    it "round-trips ProtobufAny and all official Flight SQL messages" do
      # CommandStatementQuery (with & without transaction_id)
      csq = Querious::Flight::CommandStatementQuery.new("SELECT 1", "tx-42".to_slice)
      packed = Querious::Flight::ProtobufAny.pack(Querious::Flight::TYPE_URL_COMMAND_STATEMENT_QUERY, csq.to_protobuf)
      any = Querious::Flight::ProtobufAny.unpack(packed)
      any.type_url.should eq(Querious::Flight::TYPE_URL_COMMAND_STATEMENT_QUERY)
      csq2 = Querious::Flight::CommandStatementQuery.from_protobuf(any.value)
      csq2.query.should eq("SELECT 1")
      String.new(csq2.transaction_id.not_nil!).should eq("tx-42")

      # ProtobufAny.unpack? rejects raw SQL text cleanly
      Querious::Flight::ProtobufAny.unpack?("SELECT * FROM sales".to_slice).should be_nil
      Querious::Flight::ProtobufAny.unpack?(packed).should_not be_nil

      # TicketStatementQuery
      tsq = Querious::Flight::TicketStatementQuery.new("stmt-handle-1".to_slice)
      tsq2 = Querious::Flight::TicketStatementQuery.from_protobuf(tsq.to_protobuf)
      String.new(tsq2.statement_handle).should eq("stmt-handle-1")

      # CommandPreparedStatementQuery
      cpsq = Querious::Flight::CommandPreparedStatementQuery.new("prep-1".to_slice)
      cpsq2 = Querious::Flight::CommandPreparedStatementQuery.from_protobuf(cpsq.to_protobuf)
      String.new(cpsq2.prepared_statement_handle).should eq("prep-1")

      # ActionCreatePreparedStatementRequest & Result
      acreq = Querious::Flight::ActionCreatePreparedStatementRequest.new("SELECT a FROM t", "tx-1".to_slice)
      acreq2 = Querious::Flight::ActionCreatePreparedStatementRequest.from_protobuf(acreq.to_protobuf)
      acreq2.query.should eq("SELECT a FROM t")
      String.new(acreq2.transaction_id.not_nil!).should eq("tx-1")

      acres = Querious::Flight::ActionCreatePreparedStatementResult.new("h1".to_slice, "ds".to_slice, "ps".to_slice)
      acres2 = Querious::Flight::ActionCreatePreparedStatementResult.from_protobuf(acres.to_protobuf)
      String.new(acres2.prepared_statement_handle).should eq("h1")
      String.new(acres2.dataset_schema).should eq("ds")
      String.new(acres2.parameter_schema).should eq("ps")

      # ActionClosePreparedStatementRequest & DoPutPreparedStatementResult
      close_req = Querious::Flight::ActionClosePreparedStatementRequest.new("h1".to_slice)
      close_req2 = Querious::Flight::ActionClosePreparedStatementRequest.from_protobuf(close_req.to_protobuf)
      String.new(close_req2.prepared_statement_handle).should eq("h1")

      put_res = Querious::Flight::DoPutPreparedStatementResult.new("h1".to_slice)
      put_res2 = Querious::Flight::DoPutPreparedStatementResult.from_protobuf(put_res.to_protobuf)
      String.new(put_res2.prepared_statement_handle.not_nil!).should eq("h1")

      # CommandGetCatalogs & CommandGetTableTypes
      Querious::Flight::CommandGetCatalogs.from_protobuf(Querious::Flight::CommandGetCatalogs.new.to_protobuf).should be_a(Querious::Flight::CommandGetCatalogs)
      Querious::Flight::CommandGetTableTypes.from_protobuf(Querious::Flight::CommandGetTableTypes.new.to_protobuf).should be_a(Querious::Flight::CommandGetTableTypes)

      # CommandGetDbSchemas (distinguishing nil vs empty string)
      gds = Querious::Flight::CommandGetDbSchemas.new("querious", "pub%")
      gds2 = Querious::Flight::CommandGetDbSchemas.from_protobuf(gds.to_protobuf)
      gds2.catalog.should eq("querious")
      gds2.db_schema_filter_pattern.should eq("pub%")

      gds_empty = Querious::Flight::CommandGetDbSchemas.new("", nil)
      gds_empty2 = Querious::Flight::CommandGetDbSchemas.from_protobuf(gds_empty.to_protobuf)
      gds_empty2.catalog.should eq("")
      gds_empty2.db_schema_filter_pattern.should be_nil

      # CommandGetTables
      gt = Querious::Flight::CommandGetTables.new(
        catalog: "querious",
        db_schema_filter_pattern: "public",
        table_name_filter_pattern: "sales_%",
        table_types: ["TABLE", "STREAM"],
        include_schema: true
      )
      gt2 = Querious::Flight::CommandGetTables.from_protobuf(gt.to_protobuf)
      gt2.catalog.should eq("querious")
      gt2.db_schema_filter_pattern.should eq("public")
      gt2.table_name_filter_pattern.should eq("sales_%")
      gt2.table_types.should eq(["TABLE", "STREAM"])
      gt2.include_schema?.should be_true

      # CommandGetSqlInfo (preserves 0_u32 = FLIGHT_SQL_SERVER_NAME in packed repeated uint32)
      gsi = Querious::Flight::CommandGetSqlInfo.new([
        Querious::Flight::SqlInfo::FLIGHT_SQL_SERVER_NAME,
        Querious::Flight::SqlInfo::FLIGHT_SQL_SERVER_VERSION,
        Querious::Flight::SqlInfo::SQL_IDENTIFIER_QUOTE_CHAR,
      ])
      gsi2 = Querious::Flight::CommandGetSqlInfo.from_protobuf(gsi.to_protobuf)
      gsi2.info.should eq([0_u32, 1_u32, 504_u32])

      # SubstraitPlan & CommandStatementSubstraitPlan + ProtobufAny round-trip
      Querious::Flight::TYPE_URL_COMMAND_STATEMENT_SUBSTRAIT_PLAN.should eq(
        "type.googleapis.com/arrow.flight.protocol.sql.CommandStatementSubstraitPlan"
      )
      sp = Querious::Flight::SubstraitPlan.new(Bytes[0x0a_u8, 0x02_u8, 0x10_u8, 0x2a_u8], "0.52.0")
      sp2 = Querious::Flight::SubstraitPlan.from_protobuf(sp.to_protobuf)
      sp2.plan.should eq(Bytes[0x0a_u8, 0x02_u8, 0x10_u8, 0x2a_u8])
      sp2.version.should eq("0.52.0")

      cssp = Querious::Flight::CommandStatementSubstraitPlan.new(sp, "tx-sub-7".to_slice)
      packed_sub = Querious::Flight::ProtobufAny.pack(
        Querious::Flight::TYPE_URL_COMMAND_STATEMENT_SUBSTRAIT_PLAN,
        cssp.to_protobuf
      )
      any_sub = Querious::Flight::ProtobufAny.unpack(packed_sub)
      any_sub.type_url.should eq(Querious::Flight::TYPE_URL_COMMAND_STATEMENT_SUBSTRAIT_PLAN)
      cssp2 = Querious::Flight::CommandStatementSubstraitPlan.from_protobuf(any_sub.value)
      cssp2.plan.not_nil!.plan.should eq(Bytes[0x0a_u8, 0x02_u8, 0x10_u8, 0x2a_u8])
      cssp2.plan.not_nil!.version.should eq("0.52.0")
      String.new(cssp2.transaction_id.not_nil!).should eq("tx-sub-7")

      # Without transaction_id
      cssp_notx = Querious::Flight::CommandStatementSubstraitPlan.new(sp)
      cssp_notx2 = Querious::Flight::CommandStatementSubstraitPlan.from_protobuf(cssp_notx.to_protobuf)
      cssp_notx2.plan.not_nil!.version.should eq("0.52.0")
      cssp_notx2.transaction_id.should be_nil
    end
  end

  describe "FlightSqlService & FlightSqlClient over HTTP/2 gRPC" do
    it "executes ad-hoc SQL queries with filter, aggregation, and sort with zero memory leaks" do
      with_checked_pool do |pool|
        ctx = Fiber::ExecutionContext::Parallel.new("flight-sql-exec", maximum: 2)
        session = Querious::Session.new(Querious::RuntimeEnv.new(memory_pool: pool, execution_context: ctx))

        schema = Querious::Columnar::Schema.new([
          Querious::Columnar::Field.new("region", Querious::Columnar::DataType.utf8_view, nullable: false),
          Querious::Columnar::Field.new("amount", Querious::Columnar::DataType.float64, nullable: false),
          Querious::Columnar::Field.new("active", Querious::Columnar::DataType.boolean, nullable: false),
        ])
        batch = Querious::Columnar::RecordBatch.new(schema, [
          Querious::Columnar::Utf8ViewArray.from_values(["east", "west", "east", "north", "west"], pool: pool),
          Querious::Columnar::Float64Array.from_values([10.0, 50.0, 30.0, 99.0, 25.0], pool: pool),
          Querious::Columnar::BooleanArray.from_values([true, true, true, false, true], pool: pool),
        ] of Querious::Columnar::ColumnArray)
        sales_tbl = session.register_batches("sales", schema, [batch])

        service = Querious::Flight::FlightSqlService.new(session)
        server = Querious::Flight::FlightServer.new(service, host: "127.0.0.1", port: 0, pool: pool, exec_ctx: ctx)
        server.start

        client = Querious::Flight::FlightSqlClient.connect("127.0.0.1", server.port, pool: pool)
        begin
          sql = "SELECT region, SUM(amount) AS total, COUNT(*) AS cnt FROM sales WHERE active = true GROUP BY region ORDER BY total DESC"
          out_schema, batches = client.execute(sql)
          begin
            out_schema.column_names.should eq(["region", "total", "cnt"])
            batches.size.should eq(1)
            batches[0]["region"].as(Querious::Columnar::Utf8ViewArray).to_a.should eq(["west", "east"])
            batches[0]["total"].as(Querious::Columnar::Float64Array).to_a.should eq([75.0, 40.0])
            batches[0]["cnt"].as(Querious::Columnar::Int64Array).to_a.should eq([2_i64, 2_i64])
          ensure
            batches.each(&.release)
          end
        ensure
          client.close
          server.stop
          sales_tbl.release
        end
      end
    end

    it "creates, inspects, repeatedly executes, and closes prepared statements" do
      with_checked_pool do |pool|
        ctx = Fiber::ExecutionContext::Parallel.new("flight-sql-prep", maximum: 2)
        session = Querious::Session.new(Querious::RuntimeEnv.new(memory_pool: pool, execution_context: ctx))

        schema = Querious::Columnar::Schema.new([
          Querious::Columnar::Field.new("id", Querious::Columnar::DataType.int64, nullable: false),
          Querious::Columnar::Field.new("score", Querious::Columnar::DataType.float64, nullable: false),
        ])
        batch = Querious::Columnar::RecordBatch.new(schema, [
          Querious::Columnar::Int64Array.from_values([1_i64, 2_i64, 3_i64], pool: pool),
          Querious::Columnar::Float64Array.from_values([10.5, 42.0, 19.5], pool: pool),
        ] of Querious::Columnar::ColumnArray)
        tbl = session.register_batches("scores", schema, [batch])

        service = Querious::Flight::FlightSqlService.new(session)
        server = Querious::Flight::FlightServer.new(service, host: "127.0.0.1", port: 0, pool: pool, exec_ctx: ctx)
        server.start

        client = Querious::Flight::FlightSqlClient.connect("127.0.0.1", server.port, pool: pool)
        begin
          stmt = client.prepare("SELECT id, score FROM scores WHERE score >= 15.0 ORDER BY id ASC")
          stmt.dataset_schema.column_names.should eq(["id", "score"])
          stmt.dataset_schema[0].data_type.should eq(Querious::Columnar::DataType.int64)
          stmt.dataset_schema[1].data_type.should eq(Querious::Columnar::DataType.float64)

          # Execute prepared statement twice cleanly
          2.times do
            out_schema, batches = stmt.execute
            begin
              out_schema.column_names.should eq(["id", "score"])
              batches.size.should eq(1)
              batches[0]["id"].as(Querious::Columnar::Int64Array).to_a.should eq([2_i64, 3_i64])
              batches[0]["score"].as(Querious::Columnar::Float64Array).to_a.should eq([42.0, 19.5])
            ensure
              batches.each(&.release)
            end
          end

          # Close prepared statement and verify subsequent execution fails
          stmt.close
          expect_raises(Querious::Error, /grpc-status=13/) do
            _s, batches = stmt.execute
            batches.each(&.release)
          end
        ensure
          client.close
          server.stop
          tbl.release
        end
      end
    end

    it "serves catalog, schema, table, table-type, and SqlInfo metadata RPCs plus legacy Flight fallback" do
      with_checked_pool do |pool|
        ctx = Fiber::ExecutionContext::Parallel.new("flight-sql-meta", maximum: 2)
        session = Querious::Session.new(Querious::RuntimeEnv.new(memory_pool: pool, execution_context: ctx))
        session.register_schema("analytics")

        schema = Querious::Columnar::Schema.new([
          Querious::Columnar::Field.new("k", Querious::Columnar::DataType.utf8_view, nullable: false),
          Querious::Columnar::Field.new("v", Querious::Columnar::DataType.int64, nullable: false),
        ])
        b1 = Querious::Columnar::RecordBatch.new(schema, [
          Querious::Columnar::Utf8ViewArray.from_values(["a", "b"], pool: pool),
          Querious::Columnar::Int64Array.from_values([1_i64, 2_i64], pool: pool),
        ] of Querious::Columnar::ColumnArray)
        b2 = Querious::Columnar::RecordBatch.new(schema, [
          Querious::Columnar::Utf8ViewArray.from_values(["x"], pool: pool),
          Querious::Columnar::Int64Array.from_values([9_i64], pool: pool),
        ] of Querious::Columnar::ColumnArray)

        t_sales = session.register_batches("sales_2025", schema, [b1])
        t_events = session.register_batches("analytics.events_daily", schema, [b2])
        live_ch = Channel(Querious::StreamMessage).new(1)
        session.register_stream("live_ticks", schema, live_ch)

        service = Querious::Flight::FlightSqlService.new(session)
        server = Querious::Flight::FlightServer.new(service, host: "127.0.0.1", port: 0, pool: pool, exec_ctx: ctx)
        server.start

        client = Querious::Flight::FlightSqlClient.connect("127.0.0.1", server.port, pool: pool)
        begin
          # 1. get_catalogs
          client.get_catalogs.should eq(["querious"])

          # 2. get_db_schemas (unfiltered + pattern filtered)
          client.get_db_schemas.should eq([
            {"querious", "analytics"},
            {"querious", "public"},
          ])
          client.get_db_schemas(catalog: "querious", schema_pattern: "pub%").should eq([
            {"querious", "public"},
          ])
          client.get_db_schemas(catalog: "unknown_cat").should be_empty

          # 3. get_tables (unfiltered, pattern filtered, table_types filtered, empty match)
          all_tables = client.get_tables
          all_tables.should eq([
            {"querious", "analytics", "events_daily", "TABLE"},
            {"querious", "public", "live_ticks", "STREAM"},
            {"querious", "public", "sales_2025", "TABLE"},
          ])

          client.get_tables(table_pattern: "sales_%").should eq([
            {"querious", "public", "sales_2025", "TABLE"},
          ])
          client.get_tables(schema_pattern: "analytics", table_pattern: "events_%").should eq([
            {"querious", "analytics", "events_daily", "TABLE"},
          ])
          client.get_tables(table_types: ["STREAM"]).should eq([
            {"querious", "public", "live_ticks", "STREAM"},
          ])
          client.get_tables(table_pattern: "does_not_exist%").should be_empty

          # Verify CommandGetTables with include_schema: true embeds table_schema IPC bytes
          cmd_with_schema = Querious::Flight::CommandGetTables.new(
            table_name_filter_pattern: "sales_2025",
            include_schema: true
          )
          desc = Querious::Flight::FlightDescriptor.new(
            Querious::Flight::DescriptorType::Cmd,
            Querious::Flight::ProtobufAny.pack(Querious::Flight::TYPE_URL_COMMAND_GET_TABLES, cmd_with_schema.to_protobuf)
          )
          tinfo = client.flight_client.get_flight_info(desc)
          # FlightInfo.schema MUST be standard Arrow IPC v5 encapsulated Schema (0xFFFFFFFF + aligned len + Flatbuffer)
          IO::ByteFormat::LittleEndian.decode(UInt32, tinfo.schema_bytes[0, 4]).should eq(0xFFFFFFFF_u32)
          tschema = Querious::Flight::WireCodec.decode_schema(tinfo.schema_bytes)
          tschema.column_names.should eq(["catalog_name", "db_schema_name", "table_name", "table_type", "table_schema"])
          tbatches = client.flight_client.do_get(tinfo.endpoints[0].ticket, pool).collect_batches
          begin
            tbatches.size.should eq(1)
            raw_sch_bytes = tbatches[0]["table_schema"].as(Querious::Columnar::BinaryViewArray).raw_bytes(0)
            IO::ByteFormat::LittleEndian.decode(UInt32, raw_sch_bytes[0, 4]).should eq(0xFFFFFFFF_u32)
            decoded_tbl_schema = Querious::Flight::WireCodec.decode_schema(raw_sch_bytes)
            decoded_tbl_schema.column_names.should eq(["k", "v"])
          ensure
            tbatches.each(&.release)
          end

          # 4. get_table_types
          table_types = client.get_table_types
          table_types.should contain("TABLE")
          table_types.should contain("STREAM")

          # 5. get_sql_info (full and filtered)
          sql_info = client.get_sql_info
          sql_info[Querious::Flight::SqlInfo::FLIGHT_SQL_SERVER_NAME].should eq("Querious")
          sql_info[Querious::Flight::SqlInfo::FLIGHT_SQL_SERVER_VERSION].should eq(Querious::VERSION)
          sql_info[Querious::Flight::SqlInfo::FLIGHT_SQL_SERVER_SQL].should eq("true")

          subset_info = client.get_sql_info([
            Querious::Flight::SqlInfo::FLIGHT_SQL_SERVER_NAME,
            Querious::Flight::SqlInfo::FLIGHT_SQL_SERVER_VERSION,
          ])
          subset_info.keys.sort.should eq([
            Querious::Flight::SqlInfo::FLIGHT_SQL_SERVER_NAME,
            Querious::Flight::SqlInfo::FLIGHT_SQL_SERVER_VERSION,
          ])
          subset_info[Querious::Flight::SqlInfo::FLIGHT_SQL_SERVER_NAME].should eq("Querious")

          # 6. Graceful fallback to standard Flight PATH and raw SQL descriptors
          path_info = client.flight_client.get_flight_info(Querious::Flight::FlightDescriptor.for_path(["sales_2025"]))
          path_batches = client.flight_client.do_get(path_info.endpoints[0].ticket, pool).collect_batches
          begin
            path_batches.size.should eq(1)
            path_batches[0]["k"].as(Querious::Columnar::Utf8ViewArray).to_a.should eq(["a", "b"])
          ensure
            path_batches.each(&.release)
          end

          raw_info = client.flight_client.get_flight_info(Querious::Flight::FlightDescriptor.for_command("SELECT SUM(v) AS total FROM sales_2025"))
          raw_batches = client.flight_client.do_get(raw_info.endpoints[0].ticket, pool).collect_batches
          begin
            raw_batches.size.should eq(1)
            raw_batches[0]["total"].as(Querious::Columnar::Int64Array).to_a.should eq([3_i64])
          ensure
            raw_batches.each(&.release)
          end
        ensure
          client.close
          server.stop
          live_ch.close
          t_sales.release
          t_events.release
        end
      end
    end

    it "enforces prepared statement TTL & LRU max-handles cap and binds $1/? parameters safely with zero leaks" do
      with_checked_pool do |pool|
        ctx = Fiber::ExecutionContext::Parallel.new("flight-sql-params", maximum: 2)
        session = Querious::Session.new(Querious::RuntimeEnv.new(memory_pool: pool, execution_context: ctx))

        schema = Querious::Columnar::Schema.new([
          Querious::Columnar::Field.new("name", Querious::Columnar::DataType.utf8_view, nullable: false),
          Querious::Columnar::Field.new("score", Querious::Columnar::DataType.float64, nullable: false),
        ])
        batch = Querious::Columnar::RecordBatch.new(schema, [
          Querious::Columnar::Utf8ViewArray.from_values(["alice", "O'Brien", "bob"], pool: pool),
          Querious::Columnar::Float64Array.from_values([10.0, 42.0, 25.0], pool: pool),
        ] of Querious::Columnar::ColumnArray)
        tbl = session.register_batches("users", schema, [batch])

        service = Querious::Flight::FlightSqlService.new(
          session,
          prepared_ttl: 80.milliseconds,
          max_prepared_statements: 2,
        )
        server = Querious::Flight::FlightServer.new(service, host: "127.0.0.1", port: 0, pool: pool, exec_ctx: ctx)
        server.start

        client = Querious::Flight::FlightSqlClient.connect("127.0.0.1", server.port, pool: pool)
        begin
          # 1. Prepared statement with $1 and $2 positional parameters (including quote escaping!)
          stmt = client.prepare("SELECT name, score FROM users WHERE name = $1 AND score >= $2")
          stmt.parameter_schema.not_nil!.column_names.should eq(["$1", "$2"])

          p_schema = Querious::Columnar::Schema.new([
            Querious::Columnar::Field.new("p1", Querious::Columnar::DataType.utf8_view, nullable: false),
            Querious::Columnar::Field.new("p2", Querious::Columnar::DataType.float64, nullable: false),
          ])
          p_batch1 = Querious::Columnar::RecordBatch.new(p_schema, [
            Querious::Columnar::Utf8ViewArray.from_values(["O'Brien"], pool: pool),
            Querious::Columnar::Float64Array.from_values([40.0], pool: pool),
          ] of Querious::Columnar::ColumnArray)
          begin
            stmt.set_parameters(p_batch1, pool)
            _s, rows = stmt.execute
            begin
              rows.size.should eq(1)
              rows[0]["name"].as(Querious::Columnar::Utf8ViewArray).to_a.should eq(["O'Brien"])
              rows[0]["score"].as(Querious::Columnar::Float64Array).to_a.should eq([42.0])
            ensure
              rows.each(&.release)
            end
          ensure
            p_batch1.release
          end

          # Re-bind same prepared statement with different parameters
          p_batch2 = Querious::Columnar::RecordBatch.new(p_schema, [
            Querious::Columnar::Utf8ViewArray.from_values(["bob"], pool: pool),
            Querious::Columnar::Float64Array.from_values([20.0], pool: pool),
          ] of Querious::Columnar::ColumnArray)
          begin
            stmt.set_parameters(p_batch2, pool)
            _s, rows = stmt.execute
            begin
              rows.size.should eq(1)
              rows[0]["name"].as(Querious::Columnar::Utf8ViewArray).to_a.should eq(["bob"])
            ensure
              rows.each(&.release)
            end
          ensure
            p_batch2.release
          end

          # 2. Prepared statement with `?` placeholder
          q_stmt = client.prepare("SELECT name FROM users WHERE score > ? ORDER BY score ASC")
          qp_schema = Querious::Columnar::Schema.new([
            Querious::Columnar::Field.new("min_score", Querious::Columnar::DataType.float64, nullable: false),
          ])
          qp_batch = Querious::Columnar::RecordBatch.new(qp_schema, [
            Querious::Columnar::Float64Array.from_values([20.0], pool: pool),
          ] of Querious::Columnar::ColumnArray)
          begin
            q_stmt.set_parameters(qp_batch, pool)
            _s, rows = q_stmt.execute
            begin
              rows[0]["name"].as(Querious::Columnar::Utf8ViewArray).to_a.should eq(["bob", "O'Brien"])
            ensure
              rows.each(&.release)
            end
          ensure
            qp_batch.release
          end

          # 3. LRU max-handles cap = 2: creating a 3rd prepared statement evicts LRU (`stmt`), keeping `q_stmt` & `s3`!
          service.prepared_statement_count.should eq(2)
          s3 = client.prepare("SELECT COUNT(*) AS c FROM users")
          service.prepared_statement_count.should eq(2)

          # `stmt` was least recently used -> evicted!
          expect_raises(Querious::Error, /grpc-status=13/) do
            _s, b = stmt.execute
            b.each(&.release)
          end

          # `s3` is still active
          _s, b3 = s3.execute
          b3[0]["c"].as(Querious::Columnar::Int64Array).to_a.should eq([3_i64])
          b3.each(&.release)

          # 4. TTL expiration after 80ms evicts remaining prepared handles cleanly
          sleep 100.milliseconds
          service.prepared_statement_count.should eq(0)
          expect_raises(Querious::Error, /grpc-status=13/) do
            _s, b = s3.execute
            b.each(&.release)
          end
        ensure
          client.close
          server.stop
          service.release_ingested
          tbl.release
        end
      end
    end

    it "supports CancelQuery Flight SQL action wired to active query CancellationTokens" do
      with_checked_pool do |pool|
        ctx = Fiber::ExecutionContext::Parallel.new("flight-sql-cancel", maximum: 2)
        session = Querious::Session.new(Querious::RuntimeEnv.new(memory_pool: pool, execution_context: ctx))

        schema = Querious::Columnar::Schema.new([
          Querious::Columnar::Field.new("v", Querious::Columnar::DataType.int64, nullable: false),
        ])
        ch = Channel(Querious::StreamMessage).new(4)
        session.register_stream("slow_stream", schema, ch)

        service = Querious::Flight::FlightSqlService.new(session)
        server = Querious::Flight::FlightServer.new(service, host: "127.0.0.1", port: 0, pool: pool, exec_ctx: ctx)
        server.start

        client = Querious::Flight::FlightSqlClient.connect("127.0.0.1", server.port, pool: pool)
        begin
          # Push 1 initial batch so execute_stream returns schema + first batch and waits for more
          b1 = Querious::Columnar::RecordBatch.new(schema, [
            Querious::Columnar::Int64Array.from_values([1_i64], pool: pool),
          ] of Querious::Columnar::ColumnArray)
          ch.send(b1)

          info, stream = client.execute_stream("SELECT v FROM slow_stream")
          first = stream.next_message.as(Querious::Columnar::RecordBatch)
          first["v"].as(Querious::Columnar::Int64Array).to_a.should eq([1_i64])
          first.release

          service.active_query_count.should eq(1)

          # Send CancelQuery action on the same multiplexed HTTP/2 connection!
          cancel_res = client.cancel_query(info)
          cancel_res.should eq(Querious::Flight::CancelResult::Cancelled)

          # Push a dummy watermark to wake ChannelStream if blocked on receive, or let cancellation trigger
          ch.send(Querious::Watermark.new(100_i64)) rescue nil

          expect_raises(Querious::Error, /grpc-status=1|cancelled/i) do
            loop do
              msg = stream.next_message
              break if msg.is_a?(Querious::EndOfStream)
              msg.release if msg.is_a?(Querious::Columnar::RecordBatch)
            end
          end
          stream.close

          # Cancelling an already-finished query returns NotCancellable
          client.cancel_query(info).should eq(Querious::Flight::CancelResult::NotCancellable)

          # Standard Arrow Flight CancelFlightInfo action (raw protobuf request/response)
          cfi_req = Querious::Flight::ActionCancelQueryRequest.new(info.to_proto).to_protobuf
          cfi_results = client.flight_client.do_action(
            Querious::Flight::Action.new(Querious::Flight::ACTION_CANCEL_FLIGHT_INFO, cfi_req)
          )
          cfi_results.size.should eq(1)
          cfi_res = Querious::Flight::ActionCancelQueryResult.from_protobuf(cfi_results[0].body)
          cfi_res.result.should eq(Querious::Flight::CancelResult::NotCancellable)

          # GetTables(include_schema: true) MUST expose table_schema as Binary (binary_view -> Arrow Binary)
          cmd_gt = Querious::Flight::CommandGetTables.new(include_schema: true)
          gt_desc = Querious::Flight::FlightDescriptor.new(
            Querious::Flight::DescriptorType::Cmd,
            Querious::Flight::ProtobufAny.pack(Querious::Flight::TYPE_URL_COMMAND_GET_TABLES, cmd_gt.to_protobuf)
          )
          gt_info = client.flight_client.get_flight_info(gt_desc)
          gt_schema = Querious::Flight::WireCodec.decode_schema(gt_info.schema_bytes)
          gt_schema[4].data_type.should eq(Querious::Columnar::DataType.binary_view)
          gt_batches = client.flight_client.do_get(gt_info.endpoints[0].ticket, pool).collect_batches
          begin
            gt_batches.should_not be_empty
            gt_batches[0]["table_schema"].data_type.should eq(Querious::Columnar::DataType.binary_view)
          ensure
            gt_batches.each(&.release)
          end
        ensure
          ch.close rescue nil
          client.close
          server.stop
          service.release_ingested
        end
      end
    end
  end
end
