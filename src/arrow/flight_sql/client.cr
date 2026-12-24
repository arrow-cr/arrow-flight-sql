require "./protocol"

module Arrow
  module FlightSql
    # Pure-Crystal Apache Arrow Flight SQL client built on `Arrow::Flight::FlightClient`.
    #
    # ```
    # client = Arrow::FlightSql::Client.connect("127.0.0.1", 8815)
    # begin
    #   schema, batches = client.execute("SELECT 1 AS n")
    #   begin
    #     puts batches.sum(&.row_count)
    #   ensure
    #     batches.each(&.release)
    #   end
    # ensure
    #   client.close
    # end
    # ```
    class Client
      # Handle to a server-side prepared SQL statement.
      #
      # ```
      # prep = client.prepare("SELECT * FROM users WHERE id = ?")
      # begin
      #   schema, batches = prep.execute
      #   batches.each(&.release)
      # ensure
      #   prep.close
      # end
      # ```
      class PreparedStatement
        # Opaque server-issued prepared statement handle.
        getter handle : Bytes
        # Result schema returned when executing this prepared statement.
        getter dataset_schema : Arrow::Schema
        # Parameter schema expected by `#set_parameters`, or `nil` if unparameterized.
        getter parameter_schema : Arrow::Schema?

        @client : Client
        @packed_cmd : Bytes
        @descriptor : Arrow::Flight::FlightDescriptor
        @cached_schema_bytes : Bytes?
        @cached_ticket : Arrow::Flight::Ticket? = nil

        # Creates a `PreparedStatement` handle bound to `client`.
        def initialize(
          @client : Client,
          @handle : Bytes,
          @dataset_schema : Arrow::Schema,
          @parameter_schema : Arrow::Schema? = nil,
          @cached_schema_bytes : Bytes? = nil,
        )
          cmd = CommandPreparedStatementQuery.new(@handle)
          @packed_cmd = ProtobufAny.pack_message(TYPE_URL_COMMAND_PREPARED_STATEMENT_QUERY) { |w| cmd.encode_to(w) }
          @descriptor = Arrow::Flight::FlightDescriptor.new(Arrow::Flight::DescriptorType::Cmd, @packed_cmd, [] of String)
        end

        # Binds parameter values (row 0 of `batch`) to this prepared statement
        # via `DoPut(CommandPreparedStatementQuery)`. Caller retains ownership of `batch`.
        def set_parameters(
          batch : Arrow::RecordBatch,
          pool : Arrow::MemoryPool = @client.pool,
        ) : Nil
          stream = Arrow::SingleBatchStream.new(batch.schema, batch.retain)
          @client.flight_client.do_put(@descriptor, stream, pool)
          @cached_schema_bytes = nil
          @cached_ticket = nil
          nil
        end

        # Executes this prepared statement and collects all result batches.
        # Caller owns the returned `RecordBatch`es and must call `#release` on each.
        def execute : {Arrow::Schema, Array(Arrow::RecordBatch)}
          if ticket = @cached_ticket
            return @client.execute_flight_sql_ticket(ticket, @dataset_schema)
          end
          schema, batches, reusable_ticket = @client.execute_prepared_descriptor(
            @descriptor,
            @packed_cmd,
            @cached_schema_bytes,
            @dataset_schema
          )
          @dataset_schema = schema
          @cached_ticket = reusable_ticket
          {schema, batches}
        end

        # Plans and begins streaming this prepared statement, returning `{FlightInfo, Arrow::BatchStream}`.
        def execute_stream : {Arrow::Flight::FlightInfo, Arrow::BatchStream}
          info = @client.flight_client.get_flight_info(@descriptor)
          raise Arrow::Error.new("FlightInfo returned no endpoints") if info.endpoints.empty?
          stream = @client.flight_client.do_get(info.endpoints[0].ticket, @client.pool)
          {info, stream}
        end

        # Closes this prepared statement on the server via `ClosePreparedStatement`.
        def close : Nil
          @cached_ticket = nil
          req = ActionClosePreparedStatementRequest.new(@handle)
          packed = ProtobufAny.pack_message(TYPE_URL_ACTION_CLOSE_PREPARED_STATEMENT_REQ) { |w| req.encode_to(w) }
          @client.flight_client.do_action(Arrow::Flight::Action.new(ACTION_CLOSE_PREPARED_STATEMENT, packed))
          nil
        end
      end

      # Underlying `Arrow::Flight::FlightClient` used for RPC transport.
      getter flight_client : Arrow::Flight::FlightClient
      # Memory pool used to allocate decoded Arrow buffers.
      getter pool : Arrow::MemoryPool

      # Connects to a remote Arrow Flight SQL server at `host:port`.
      #
      # ```
      # client = Arrow::FlightSql::Client.connect("127.0.0.1", 8815)
      # begin
      #   puts client.get_catalogs
      # ensure
      #   client.close
      # end
      # ```
      def self.connect(
        host : String,
        port : Int32,
        pool : Arrow::MemoryPool = Arrow::MemoryPool.default,
        tls_context : OpenSSL::SSL::Context::Client? = nil,
        auth_token : String? = nil,
        headers : Hash(String, String) = {} of String => String,
      ) : Client
        new(
          Arrow::Flight::FlightClient.connect(
            host,
            port,
            tls_context: tls_context,
            auth_token: auth_token,
            headers: headers
          ),
          pool
        )
      end

      # Creates a Flight SQL client wrapping an existing `flight_client` and memory `pool`.
      def initialize(
        @flight_client : Arrow::Flight::FlightClient,
        @pool : Arrow::MemoryPool = Arrow::MemoryPool.default,
      )
      end

      # Executes an ad-hoc SQL statement via `CommandStatementQuery`.
      # Caller owns the returned `RecordBatch`es and must call `#release` on each.
      def execute(sql : String) : {Arrow::Schema, Array(Arrow::RecordBatch)}
        cmd = CommandStatementQuery.new(sql)
        packed = ProtobufAny.pack_message(TYPE_URL_COMMAND_STATEMENT_QUERY) { |w| cmd.encode_to(w) }
        execute_flight_sql_command(packed)
      end

      # Plans and begins streaming an ad-hoc SQL query, returning `{FlightInfo, Arrow::BatchStream}`
      # so the caller can pass `FlightInfo` to `#cancel_query` while streaming.
      def execute_stream(sql : String) : {Arrow::Flight::FlightInfo, Arrow::BatchStream}
        cmd = CommandStatementQuery.new(sql)
        packed = ProtobufAny.pack_message(TYPE_URL_COMMAND_STATEMENT_QUERY) { |w| cmd.encode_to(w) }
        desc = Arrow::Flight::FlightDescriptor.new(Arrow::Flight::DescriptorType::Cmd, packed, [] of String)
        info = @flight_client.get_flight_info(desc)
        raise Arrow::Error.new("FlightInfo returned no endpoints") if info.endpoints.empty?
        stream = @flight_client.do_get(info.endpoints[0].ticket, @pool)
        {info, stream}
      end

      # Cancels a running Flight SQL query via `DoAction("CancelQuery")`.
      def cancel_query(info : Arrow::Flight::FlightInfo) : CancelResult
        req = ActionCancelQueryRequest.new(info.to_proto)
        packed = ProtobufAny.pack_message(TYPE_URL_ACTION_CANCEL_QUERY_REQ) { |w| req.encode_to(w) }
        results = @flight_client.do_action(Arrow::Flight::Action.new(ACTION_CANCEL_QUERY, packed))
        return CancelResult::NotCancellable if results.empty?

        if res = ProtobufAny.unpack_slices?(results[0].body)
          ActionCancelQueryResult.from_protobuf(res[1]).result
        else
          any = ProtobufAny.unpack(results[0].body)
          ActionCancelQueryResult.from_protobuf(any.value).result
        end
      end

      # Prepares a SQL statement on the server via `CreatePreparedStatement`.
      def prepare(sql : String) : PreparedStatement
        req = ActionCreatePreparedStatementRequest.new(sql)
        packed = ProtobufAny.pack_message(TYPE_URL_ACTION_CREATE_PREPARED_STATEMENT_REQ) { |w| req.encode_to(w) }
        results = @flight_client.do_action(Arrow::Flight::Action.new(ACTION_CREATE_PREPARED_STATEMENT, packed))
        raise Arrow::Error.new("CreatePreparedStatement returned no results") if results.empty?

        unpacked = ProtobufAny.unpack_slices?(results[0].body)
        raise Arrow::Error.new("Invalid google.protobuf.Any payload: missing type_url") unless unpacked
        type_url, val_slice = unpacked
        unless type_url == TYPE_URL_ACTION_CREATE_PREPARED_STATEMENT_RES
          raise Arrow::Error.new("Unexpected CreatePreparedStatement result type_url: #{type_url.inspect}")
        end

        res = ActionCreatePreparedStatementResult.from_protobuf(val_slice)
        ds_schema = Arrow::Flight::WireCodec.decode_schema(res.dataset_schema)
        param_schema = res.parameter_schema.empty? ? nil : Arrow::Flight::WireCodec.decode_schema(res.parameter_schema)
        PreparedStatement.new(self, res.prepared_statement_handle, ds_schema, param_schema, res.dataset_schema)
      end

      # Lists available catalogs via `CommandGetCatalogs`.
      def get_catalogs : Array(String)
        packed = ProtobufAny.pack(TYPE_URL_COMMAND_GET_CATALOGS, CommandGetCatalogs.new.to_protobuf)
        _schema, batches = execute_flight_sql_command(packed)
        out = [] of String
        begin
          batches.each do |batch|
            col = batch["catalog_name"].as(Arrow::Utf8ViewArray)
            col.length.times do |i|
              if v = col[i]
                out << v
              end
            end
          end
        ensure
          batches.each(&.release)
        end
        out
      end

      # Lists available database schemas via `CommandGetDbSchemas`.
      # Returns `{catalog_name, db_schema_name}` tuples.
      def get_db_schemas(
        catalog : String? = nil,
        schema_pattern : String? = nil,
      ) : Array({String, String})
        cmd = CommandGetDbSchemas.new(catalog, schema_pattern)
        packed = ProtobufAny.pack(TYPE_URL_COMMAND_GET_DB_SCHEMAS, cmd.to_protobuf)
        _schema, batches = execute_flight_sql_command(packed)
        out = [] of {String, String}
        begin
          batches.each do |batch|
            cat_col = batch["catalog_name"].as(Arrow::Utf8ViewArray)
            sch_col = batch["db_schema_name"].as(Arrow::Utf8ViewArray)
            batch.row_count.times do |i|
              out << {cat_col[i] || "", sch_col[i] || ""}
            end
          end
        ensure
          batches.each(&.release)
        end
        out
      end

      # Lists tables via `CommandGetTables`.
      # Returns `{catalog_name, db_schema_name, table_name, table_type}` tuples.
      def get_tables(
        catalog : String? = nil,
        schema_pattern : String? = nil,
        table_pattern : String? = nil,
        table_types : Array(String) = [] of String,
      ) : Array({String, String, String, String})
        cmd = CommandGetTables.new(catalog, schema_pattern, table_pattern, table_types, include_schema: false)
        packed = ProtobufAny.pack(TYPE_URL_COMMAND_GET_TABLES, cmd.to_protobuf)
        _schema, batches = execute_flight_sql_command(packed)
        out = [] of {String, String, String, String}
        begin
          batches.each do |batch|
            cat_col = batch["catalog_name"].as(Arrow::Utf8ViewArray)
            sch_col = batch["db_schema_name"].as(Arrow::Utf8ViewArray)
            tbl_col = batch["table_name"].as(Arrow::Utf8ViewArray)
            typ_col = batch["table_type"].as(Arrow::Utf8ViewArray)
            batch.row_count.times do |i|
              out << {cat_col[i] || "", sch_col[i] || "", tbl_col[i] || "", typ_col[i] || ""}
            end
          end
        ensure
          batches.each(&.release)
        end
        out
      end

      # Lists supported table types via `CommandGetTableTypes`.
      def get_table_types : Array(String)
        packed = ProtobufAny.pack(TYPE_URL_COMMAND_GET_TABLE_TYPES, CommandGetTableTypes.new.to_protobuf)
        _schema, batches = execute_flight_sql_command(packed)
        out = [] of String
        begin
          batches.each do |batch|
            col = batch["table_type"].as(Arrow::Utf8ViewArray)
            col.length.times do |i|
              if v = col[i]
                out << v
              end
            end
          end
        ensure
          batches.each(&.release)
        end
        out
      end

      # Fetches server capabilities and metadata via `CommandGetSqlInfo`.
      def get_sql_info(info : Array(UInt32) = [] of UInt32) : Hash(UInt32, String)
        cmd = CommandGetSqlInfo.new(info)
        packed = ProtobufAny.pack(TYPE_URL_COMMAND_GET_SQL_INFO, cmd.to_protobuf)
        _schema, batches = execute_flight_sql_command(packed)
        out = {} of UInt32 => String
        begin
          batches.each do |batch|
            id_col = batch["info_name"].as(Arrow::UInt32Array)
            val_col = batch["value"].as(Arrow::Utf8ViewArray)
            batch.row_count.times do |i|
              if (id = id_col[i]) && (v = val_col[i])
                out[id] = v
              end
            end
          end
        ensure
          batches.each(&.release)
        end
        out
      end

      # Closes the underlying `Arrow::Flight::FlightClient` connection.
      def close : Nil
        @flight_client.close
      end

      # :nodoc:
      protected def execute_flight_sql_command(packed_any : Bytes) : {Arrow::Schema, Array(Arrow::RecordBatch)}
        desc = Arrow::Flight::FlightDescriptor.new(Arrow::Flight::DescriptorType::Cmd, packed_any, [] of String)
        execute_flight_sql_descriptor(desc, nil, nil)
      end

      # :nodoc:
      protected def execute_flight_sql_ticket(
        ticket : Arrow::Flight::Ticket,
        schema : Arrow::Schema,
      ) : {Arrow::Schema, Array(Arrow::RecordBatch)}
        batches = [] of Arrow::RecordBatch
        begin
          stream = @flight_client.do_get(ticket, @pool, known_schema: schema)
          stream.each_batch { |b| batches << b }
          {schema, batches}
        rescue ex
          batches.each(&.release)
          raise ex
        end
      end

      # :nodoc:
      protected def execute_prepared_descriptor(
        desc : Arrow::Flight::FlightDescriptor,
        packed_cmd : Bytes,
        cached_schema_bytes : Bytes?,
        cached_schema : Arrow::Schema?,
      ) : {Arrow::Schema, Array(Arrow::RecordBatch), Arrow::Flight::Ticket?}
        info = @flight_client.get_flight_info(desc)
        schema : Arrow::Schema? = if cached_schema_bytes && cached_schema && info.schema_bytes == cached_schema_bytes
          cached_schema
        elsif !info.schema_bytes.empty?
          Arrow::Flight::WireCodec.decode_schema(info.schema_bytes)
        else
          nil
        end
        reusable_ticket : Arrow::Flight::Ticket? = if info.endpoints.size == 1 && info.endpoints[0].ticket.ticket == packed_cmd
          info.endpoints[0].ticket
        else
          nil
        end
        batches = [] of Arrow::RecordBatch
        begin
          info.endpoints.each do |ep|
            stream = @flight_client.do_get(ep.ticket, @pool, known_schema: schema)
            schema ||= stream.schema
            stream.each_batch { |b| batches << b }
          end
          {schema || Arrow::Schema.new([] of Arrow::Field), batches, reusable_ticket}
        rescue ex
          batches.each(&.release)
          raise ex
        end
      end

      # :nodoc:
      protected def execute_flight_sql_descriptor(
        desc : Arrow::Flight::FlightDescriptor,
        cached_schema_bytes : Bytes?,
        cached_schema : Arrow::Schema?,
      ) : {Arrow::Schema, Array(Arrow::RecordBatch)}
        info = @flight_client.get_flight_info(desc)
        schema : Arrow::Schema? = if cached_schema_bytes && cached_schema && info.schema_bytes == cached_schema_bytes
          cached_schema
        elsif !info.schema_bytes.empty?
          Arrow::Flight::WireCodec.decode_schema(info.schema_bytes)
        else
          nil
        end
        batches = [] of Arrow::RecordBatch
        begin
          info.endpoints.each do |ep|
            stream = @flight_client.do_get(ep.ticket, @pool, known_schema: schema)
            schema ||= stream.schema
            stream.each_batch { |b| batches << b }
          end
          {schema || Arrow::Schema.new([] of Arrow::Field), batches}
        rescue ex
          batches.each(&.release)
          raise ex
        end
      end
    end

    # Backwards-compatible alias for `Arrow::FlightSql::Client`.
    alias FlightSqlClient = Client
  end
end
