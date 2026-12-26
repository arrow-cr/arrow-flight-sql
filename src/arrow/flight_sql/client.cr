require "./protocol"
require "./messages"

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
        @cached_endpoint : Arrow::Flight::FlightEndpoint? = nil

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
          bind_parameters(Arrow::SingleBatchStream.new(batch.schema, batch.retain), pool)
        end

        # Binds every row of `stream` to this prepared statement via
        # `DoPut(CommandPreparedStatementQuery)`. Takes ownership of `stream`.
        def bind_parameters(
          stream : Arrow::BatchStream,
          pool : Arrow::MemoryPool = @client.pool,
        ) : Nil
          results = @client.flight_client.do_put(@descriptor, stream, pool)
          @cached_schema_bytes = nil
          @cached_endpoint = nil
          # Stateless servers keep the parameters in the handle, which must then be used from here on
          if result = results.first?
            if updated = DoPutPreparedStatementResult.from_protobuf(result.app_metadata).prepared_statement_handle
              use_handle(updated) unless updated.empty?
            end
          end
          nil
        end

        # Executes this prepared DML/DDL statement via `DoPut(CommandPreparedStatementUpdate)`,
        # once per row of `parameters` (taking ownership of it) or once without parameters.
        # Returns the affected row count, or `-1` if the server does not know it.
        def execute_update(
          parameters : Arrow::BatchStream? = nil,
          pool : Arrow::MemoryPool = @client.pool,
        ) : Int64
          cmd = CommandPreparedStatementUpdate.new(@handle)
          packed = ProtobufAny.pack_message(TYPE_URL_COMMAND_PREPARED_STATEMENT_UPDATE) { |w| cmd.encode_to(w) }
          @client.put_update(packed, parameters, pool)
        end

        private def use_handle(@handle : Bytes) : Nil
          cmd = CommandPreparedStatementQuery.new(@handle)
          @packed_cmd = ProtobufAny.pack_message(TYPE_URL_COMMAND_PREPARED_STATEMENT_QUERY) { |w| cmd.encode_to(w) }
          @descriptor = Arrow::Flight::FlightDescriptor.new(Arrow::Flight::DescriptorType::Cmd, @packed_cmd, [] of String)
        end

        # Executes this prepared statement and collects all result batches.
        # Caller owns the returned `RecordBatch`es and must call `#release` on each.
        def execute : {Arrow::Schema, Array(Arrow::RecordBatch)}
          if endpoint = @cached_endpoint
            return @client.fetch_endpoints([endpoint], @dataset_schema)
          end
          info = @client.flight_client.get_flight_info(@descriptor)
          known_schema = @dataset_schema if @cached_schema_bytes == info.schema_bytes
          schema, batches = @client.fetch_flight_info(info, known_schema)
          @dataset_schema = schema
          if info.endpoints.size == 1
            endpoint = info.endpoints[0]
            # A ticket that is the command itself stands for a new execution every time
            @cached_endpoint = endpoint if endpoint.ticket.ticket == @packed_cmd && endpoint.expiration_time.nil?
          end
          {schema, batches}
        end

        # Plans and begins streaming this prepared statement, returning `{FlightInfo, Arrow::BatchStream}`.
        def execute_stream : {Arrow::Flight::FlightInfo, Arrow::BatchStream}
          @client.stream_flight_info(plan)
        end

        # Plans an execution without fetching its result, for which there is `Client#stream`.
        def plan : Arrow::Flight::FlightInfo
          @client.flight_client.get_flight_info(@descriptor)
        end

        # Closes this prepared statement on the server via `ClosePreparedStatement`.
        def close : Nil
          @cached_endpoint = nil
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
        **options,
      ) : Client
        new(Arrow::Flight::FlightClient.connect(host, port, **options), pool)
      end

      # Fetches the endpoints of query results, from the servers they are located at.
      getter endpoint_client : Arrow::Flight::EndpointClient
      @owns_endpoint_client : Bool

      # Creates a Flight SQL client wrapping an existing `flight_client` and memory `pool`.
      #
      # Results are fetched from the locations their endpoints name. Pass an `endpoint_client` to
      # configure how; it stays open when this client is closed.
      def initialize(
        @flight_client : Arrow::Flight::FlightClient,
        @pool : Arrow::MemoryPool = Arrow::MemoryPool.default,
        endpoint_client : Arrow::Flight::EndpointClient? = nil,
      )
        @owns_endpoint_client = endpoint_client.nil?
        @endpoint_client = endpoint_client || Arrow::Flight::EndpointClient.new(@flight_client)
      end

      # Executes an ad-hoc SQL statement via `CommandStatementQuery`, in the transaction
      # `transaction_id` if given.
      # Caller owns the returned `RecordBatch`es and must call `#release` on each.
      def execute(sql : String, transaction_id : Bytes? = nil) : {Arrow::Schema, Array(Arrow::RecordBatch)}
        fetch_flight_info(plan_command(TYPE_URL_COMMAND_STATEMENT_QUERY, CommandStatementQuery.new(sql, transaction_id)))
      end

      # Plans and begins streaming an ad-hoc SQL query, returning `{FlightInfo, Arrow::BatchStream}`
      # so the caller can pass `FlightInfo` to `#cancel_query` while streaming.
      def execute_stream(sql : String, transaction_id : Bytes? = nil) : {Arrow::Flight::FlightInfo, Arrow::BatchStream}
        stream_flight_info(plan_command(TYPE_URL_COMMAND_STATEMENT_QUERY, CommandStatementQuery.new(sql, transaction_id)))
      end

      # Plans and begins streaming a Substrait `plan`, like `#execute_stream`.
      def execute_substrait_stream(
        plan : SubstraitPlan,
        transaction_id : Bytes? = nil,
      ) : {Arrow::Flight::FlightInfo, Arrow::BatchStream}
        stream_flight_info(plan_substrait(plan, transaction_id))
      end

      # Plans an ad-hoc SQL query without fetching its result, for which there is `#stream`.
      def plan(sql : String, transaction_id : Bytes? = nil) : Arrow::Flight::FlightInfo
        plan_command(TYPE_URL_COMMAND_STATEMENT_QUERY, CommandStatementQuery.new(sql, transaction_id))
      end

      # Plans a Substrait `plan` without fetching its result, for which there is `#stream`.
      def plan_substrait(plan : SubstraitPlan, transaction_id : Bytes? = nil) : Arrow::Flight::FlightInfo
        plan_command(TYPE_URL_COMMAND_STATEMENT_SUBSTRAIT_PLAN, CommandStatementSubstraitPlan.new(plan, transaction_id))
      end

      # Streams the results `info` describes, one endpoint after the other. The caller must close
      # the stream.
      def stream(info : Arrow::Flight::FlightInfo) : Arrow::BatchStream
        stream_flight_info(info)[1]
      end

      # Executes a Substrait `plan` that changes data and returns the affected row count, or `-1`
      # if the server does not know it.
      def execute_substrait_update(plan : SubstraitPlan, transaction_id : Bytes? = nil) : Int64
        command = CommandStatementSubstraitPlan.new(plan, transaction_id)
        put_update(pack(TYPE_URL_COMMAND_STATEMENT_SUBSTRAIT_PLAN, command), nil, @pool)
      end

      # Executes an ad-hoc DML/DDL statement via `DoPut(CommandStatementUpdate)` and returns the
      # affected row count, or `-1` if the server does not know it.
      #
      # ```
      # client.execute_update("DELETE FROM users WHERE id = 7") # => 1
      # ```
      def execute_update(sql : String, transaction_id : Bytes? = nil) : Int64
        put_update(pack(TYPE_URL_COMMAND_STATEMENT_UPDATE, CommandStatementUpdate.new(sql, transaction_id)), nil, @pool)
      end

      # Loads all batches of `stream` into a table via `DoPut(CommandStatementIngest)`, taking
      # ownership of `stream`. Returns the number of rows, or `-1` if the server does not know it.
      #
      # ```
      # command = Arrow::FlightSql::CommandStatementIngest.new(
      #   "events", if_not_exist: :create, if_exists: :append
      # )
      # client.execute_ingest(command, stream)
      # ```
      def execute_ingest(command : CommandStatementIngest, stream : Arrow::BatchStream) : Int64
        put_update(pack(TYPE_URL_COMMAND_STATEMENT_INGEST, command), stream, @pool)
      end

      # Cancels a running Flight SQL query via `DoAction("CancelQuery")`.
      # `#cancel_flight_info` supersedes it.
      def cancel_query(info : Arrow::Flight::FlightInfo) : CancelResult
        body = call_action(ACTION_CANCEL_QUERY, TYPE_URL_ACTION_CANCEL_QUERY_REQ, ActionCancelQueryRequest.new(info.to_proto))
        return CancelResult::NotCancellable unless body
        ActionCancelQueryResult.from_protobuf(unpack_result(body, TYPE_URL_ACTION_CANCEL_QUERY_RES)).result
      end

      # Cancels the query behind `info` via `DoAction("CancelFlightInfo")`.
      def cancel_flight_info(info : Arrow::Flight::FlightInfo) : Arrow::Flight::CancelStatus
        @flight_client.cancel_flight_info(info)
      end

      # Extends the expiration time of `endpoint` via `DoAction("RenewFlightEndpoint")` and returns
      # the renewed endpoint.
      def renew_flight_endpoint(endpoint : Arrow::Flight::FlightEndpoint) : Arrow::Flight::FlightEndpoint
        @flight_client.renew_flight_endpoint(endpoint)
      end

      # Begins a transaction and returns its ID, to be passed to the statements that belong to it
      # and to `#commit` or `#rollback`.
      def begin_transaction : Bytes
        body = call_action(ACTION_BEGIN_TRANSACTION, TYPE_URL_ACTION_BEGIN_TRANSACTION_REQ, nil)
        raise Arrow::Error.new("BeginTransaction returned no result") unless body
        ActionBeginTransactionResult.from_protobuf(unpack_result(body, TYPE_URL_ACTION_BEGIN_TRANSACTION_RES)).transaction_id
      end

      # Runs the block in a transaction, which is committed afterwards or rolled back if the block
      # raises.
      #
      # ```
      # client.transaction do |id|
      #   client.execute_update("UPDATE accounts SET balance = balance - 1 WHERE id = 1", id)
      #   client.execute_update("UPDATE accounts SET balance = balance + 1 WHERE id = 2", id)
      # end
      # ```
      def transaction(& : Bytes -> T) : T forall T
        id = begin_transaction
        completed = false
        begin
          result = yield id
          completed = true
        ensure
          unless completed
            # The reason for the rollback matters more than its failure
            rollback(id) rescue nil
          end
        end
        commit(id)
        result
      end

      # Commits the transaction `transaction_id`.
      def commit(transaction_id : Bytes) : Nil
        end_transaction(transaction_id, EndTransaction::Commit)
      end

      # Rolls the transaction `transaction_id` back.
      def rollback(transaction_id : Bytes) : Nil
        end_transaction(transaction_id, EndTransaction::Rollback)
      end

      # Creates the savepoint `name` in a transaction and returns its ID.
      def begin_savepoint(transaction_id : Bytes, name : String) : Bytes
        request = ActionBeginSavepointRequest.new(transaction_id, name)
        body = call_action(ACTION_BEGIN_SAVEPOINT, TYPE_URL_ACTION_BEGIN_SAVEPOINT_REQ, request)
        raise Arrow::Error.new("BeginSavepoint returned no result") unless body
        ActionBeginSavepointResult.from_protobuf(unpack_result(body, TYPE_URL_ACTION_BEGIN_SAVEPOINT_RES)).savepoint_id
      end

      # Forgets a savepoint, keeping the changes made since.
      def release_savepoint(savepoint_id : Bytes) : Nil
        end_savepoint(savepoint_id, EndSavepoint::Release)
      end

      # Undoes the changes made since a savepoint.
      def rollback_savepoint(savepoint_id : Bytes) : Nil
        end_savepoint(savepoint_id, EndSavepoint::Rollback)
      end

      private def end_transaction(id : Bytes, action : EndTransaction) : Nil
        call_action(ACTION_END_TRANSACTION, TYPE_URL_ACTION_END_TRANSACTION_REQ, ActionEndTransactionRequest.new(id, action))
      end

      private def end_savepoint(id : Bytes, action : EndSavepoint) : Nil
        call_action(ACTION_END_SAVEPOINT, TYPE_URL_ACTION_END_SAVEPOINT_REQ, ActionEndSavepointRequest.new(id, action))
      end

      # Prepares a SQL statement on the server via `CreatePreparedStatement`. It belongs to the
      # transaction `transaction_id` if given.
      def prepare(sql : String, transaction_id : Bytes? = nil) : PreparedStatement
        request = ActionCreatePreparedStatementRequest.new(sql, transaction_id)
        create_prepared_statement(ACTION_CREATE_PREPARED_STATEMENT, TYPE_URL_ACTION_CREATE_PREPARED_STATEMENT_REQ, request)
      end

      # Prepares a Substrait `plan` on the server via `CreatePreparedSubstraitPlan`.
      def prepare_substrait(plan : SubstraitPlan, transaction_id : Bytes? = nil) : PreparedStatement
        request = ActionCreatePreparedSubstraitPlanRequest.new(plan, transaction_id)
        create_prepared_statement(
          ACTION_CREATE_PREPARED_SUBSTRAIT_PLAN, TYPE_URL_ACTION_CREATE_PREPARED_SUBSTRAIT_PLAN_REQ, request
        )
      end

      private def create_prepared_statement(action : String, type_url : String, request) : PreparedStatement
        body = call_action(action, type_url, request)
        raise Arrow::Error.new("#{action} returned no results") unless body
        res = ActionCreatePreparedStatementResult.from_protobuf(
          unpack_result(body, TYPE_URL_ACTION_CREATE_PREPARED_STATEMENT_RES)
        )
        ds_schema = if res.dataset_schema.empty?
                      Arrow::Schema.new([] of Arrow::Field)
                    else
                      Arrow::Flight::WireCodec.decode_schema(res.dataset_schema)
                    end
        param_schema = res.parameter_schema.empty? ? nil : Arrow::Flight::WireCodec.decode_schema(res.parameter_schema)
        PreparedStatement.new(self, res.prepared_statement_handle, ds_schema, param_schema, res.dataset_schema)
      end

      # Performs a Flight SQL action and returns the body of its first result.
      private def call_action(action : String, type_url : String, request) : Bytes?
        body = ProtobufAny.pack_message(type_url) { |w| request.encode_to(w) unless request.nil? }
        @flight_client.do_action(Arrow::Flight::Action.new(action, body)).first?.try(&.body)
      end

      private def unpack_result(body : Bytes, expected_type_url : String) : Bytes
        type_url, value = ProtobufAny.unpack_slices?(body) ||
                          raise Arrow::Error.new("Invalid google.protobuf.Any payload: missing type_url")
        raise Arrow::Error.new("Unexpected action result type_url: #{type_url.inspect}") unless type_url == expected_type_url
        value
      end

      private def pack(type_url : String, command) : Bytes
        ProtobufAny.pack_message(type_url) { |w| command.encode_to(w) }
      end

      private def plan_command(type_url : String, command) : Arrow::Flight::FlightInfo
        descriptor = Arrow::Flight::FlightDescriptor.new(Arrow::Flight::DescriptorType::Cmd, pack(type_url, command), [] of String)
        @flight_client.get_flight_info(descriptor)
      end

      # Lists the primary key columns of `table` via `CommandGetPrimaryKeys`, with the columns of
      # `FlightSqlSchemas::GET_PRIMARY_KEYS`. The caller must close the stream.
      def get_primary_keys(table : String, catalog : String? = nil, db_schema : String? = nil) : Arrow::BatchStream
        stream_command(TYPE_URL_COMMAND_GET_PRIMARY_KEYS, CommandGetPrimaryKeys.new(catalog, db_schema, table))
      end

      # Lists the foreign keys that refer to `table` via `CommandGetExportedKeys`, with the columns
      # of `FlightSqlSchemas::GET_IMPORTED_KEYS`. The caller must close the stream.
      def get_exported_keys(table : String, catalog : String? = nil, db_schema : String? = nil) : Arrow::BatchStream
        stream_command(TYPE_URL_COMMAND_GET_EXPORTED_KEYS, CommandGetExportedKeys.new(catalog, db_schema, table))
      end

      # Lists the foreign keys of `table` via `CommandGetImportedKeys`, with the columns of
      # `FlightSqlSchemas::GET_IMPORTED_KEYS`. The caller must close the stream.
      def get_imported_keys(table : String, catalog : String? = nil, db_schema : String? = nil) : Arrow::BatchStream
        stream_command(TYPE_URL_COMMAND_GET_IMPORTED_KEYS, CommandGetImportedKeys.new(catalog, db_schema, table))
      end

      # Lists the foreign keys of one table that refer to another via `CommandGetCrossReference`,
      # with the columns of `FlightSqlSchemas::GET_IMPORTED_KEYS`. The caller must close the stream.
      def get_cross_reference(
        pk_table : String,
        fk_table : String,
        pk_catalog : String? = nil,
        pk_db_schema : String? = nil,
        fk_catalog : String? = nil,
        fk_db_schema : String? = nil,
      ) : Arrow::BatchStream
        command = CommandGetCrossReference.new(pk_catalog, pk_db_schema, pk_table, fk_catalog, fk_db_schema, fk_table)
        stream_command(TYPE_URL_COMMAND_GET_CROSS_REFERENCE, command)
      end

      # Describes the server's data types, or the one with the XDBC code `data_type`, via
      # `CommandGetXdbcTypeInfo`, with the columns of `FlightSqlSchemas::GET_XDBC_TYPE_INFO`. The
      # caller must close the stream, or pass it to `XdbcTypeInfo.read`.
      def get_xdbc_type_info(data_type : Int32? = nil) : Arrow::BatchStream
        stream_command(TYPE_URL_COMMAND_GET_XDBC_TYPE_INFO, CommandGetXdbcTypeInfo.new(data_type))
      end

      # Streams the tables `#get_tables` describes, with the columns of
      # `FlightSqlSchemas.get_tables`. With `include_schema`, `table_schema` holds the serialized
      # Arrow schema of each table. The caller must close the stream.
      def get_tables_stream(
        catalog : String? = nil,
        schema_pattern : String? = nil,
        table_pattern : String? = nil,
        table_types : Array(String) = [] of String,
        include_schema : Bool = false,
      ) : Arrow::BatchStream
        command = CommandGetTables.new(catalog, schema_pattern, table_pattern, table_types, include_schema: include_schema)
        stream_command(TYPE_URL_COMMAND_GET_TABLES, command)
      end

      private def stream_command(type_url : String, command) : Arrow::BatchStream
        stream(plan_command(type_url, command))
      end

      # Lists available catalogs via `CommandGetCatalogs`.
      def get_catalogs : Array(String)
        packed = ProtobufAny.pack(TYPE_URL_COMMAND_GET_CATALOGS, CommandGetCatalogs.new.to_protobuf)
        _schema, batches = execute_flight_sql_command(packed)
        out = [] of String
        begin
          batches.each do |batch|
            col = text_column(batch, "catalog_name")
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
            cat_col = text_column(batch, "catalog_name")
            sch_col = text_column(batch, "db_schema_name")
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
            cat_col = text_column(batch, "catalog_name")
            sch_col = text_column(batch, "db_schema_name")
            tbl_col = text_column(batch, "table_name")
            typ_col = text_column(batch, "table_type")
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
            col = text_column(batch, "table_type")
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

      private def text_column(batch : Arrow::RecordBatch, name : String) : Arrow::Utf8ViewArray
        column = batch[name]
        column.as?(Arrow::Utf8ViewArray) ||
          raise Arrow::SchemaError.new("The server sent #{name} as #{column.data_type} instead of strings")
      end

      # Fetches server capabilities and metadata via `CommandGetSqlInfo`: the entries with the
      # codes `info` (see `SqlInfo`), or all if there are none.
      def get_sql_info_values(info : Array(UInt32) = [] of UInt32) : Hash(UInt32, InfoValue)
        InfoValues.read(stream_command(TYPE_URL_COMMAND_GET_SQL_INFO, CommandGetSqlInfo.new(info)))
      end

      # Like `#get_sql_info_values`, with all values converted to strings.
      def get_sql_info(info : Array(UInt32) = [] of UInt32) : Hash(UInt32, String)
        get_sql_info_values(info).transform_values(&.to_s)
      end

      # Closes the underlying `Arrow::Flight::FlightClient` connection, and those to other servers.
      def close : Nil
        @endpoint_client.close if @owns_endpoint_client
        @flight_client.close
      end

      # :nodoc:
      protected def put_update(packed_cmd : Bytes, parameters : Arrow::BatchStream?, pool : Arrow::MemoryPool) : Int64
        desc = Arrow::Flight::FlightDescriptor.new(Arrow::Flight::DescriptorType::Cmd, packed_cmd, [] of String)
        stream = parameters || Arrow::SingleBatchStream.new(Arrow::Schema.new([] of Arrow::Field), nil)
        result = @flight_client.do_put(desc, stream, pool).first?
        raise Arrow::Error.new("Flight SQL update returned no result") unless result
        DoPutUpdateResult.from_protobuf(result.app_metadata).record_count
      end

      # :nodoc:
      protected def stream_flight_info(info : Arrow::Flight::FlightInfo) : {Arrow::Flight::FlightInfo, Arrow::BatchStream}
        raise Arrow::Error.new("FlightInfo returned no endpoints") if info.endpoints.empty?
        first = @endpoint_client.do_get(info.endpoints[0], @pool)
        return {info, first} if info.endpoints.size == 1
        {info, EndpointStream.new(@endpoint_client, @pool, first, info.endpoints)}
      end

      # Streams the endpoints of a `FlightInfo` one after the other.
      private class EndpointStream
        include Arrow::BatchStream

        getter schema : Arrow::Schema
        @current : Arrow::BatchStream?
        @next_endpoint = 1

        def initialize(
          @endpoint_client : Arrow::Flight::EndpointClient,
          @pool : Arrow::MemoryPool,
          first : Arrow::BatchStream,
          @endpoints : Array(Arrow::Flight::FlightEndpoint),
        )
          @current = first
          @schema = first.schema
        end

        def next_batch : Arrow::RecordBatch?
          while current = @current
            if batch = current.next_batch
              return batch
            end
            current.close
            @current = nil
            if endpoint = @endpoints[@next_endpoint]?
              @next_endpoint += 1
              @current = @endpoint_client.do_get(endpoint, @pool)
            end
          end
          nil
        rescue ex
          close
          raise ex
        end

        def close : Nil
          @current.try(&.close)
          @current = nil
        end
      end

      private def execute_flight_sql_command(packed_any : Bytes) : {Arrow::Schema, Array(Arrow::RecordBatch)}
        desc = Arrow::Flight::FlightDescriptor.new(Arrow::Flight::DescriptorType::Cmd, packed_any, [] of String)
        fetch_flight_info(@flight_client.get_flight_info(desc))
      end

      # :nodoc:
      # Collects the batches of all endpoints. `known_schema` is the decoded schema of `info`, if
      # the caller already has it.
      protected def fetch_flight_info(
        info : Arrow::Flight::FlightInfo,
        known_schema : Arrow::Schema? = nil,
      ) : {Arrow::Schema, Array(Arrow::RecordBatch)}
        schema = known_schema
        schema ||= Arrow::Flight::WireCodec.decode_schema(info.schema_bytes) unless info.schema_bytes.empty?
        fetch_endpoints(info.endpoints, schema)
      end

      # :nodoc:
      protected def fetch_endpoints(
        endpoints : Array(Arrow::Flight::FlightEndpoint),
        schema : Arrow::Schema?,
      ) : {Arrow::Schema, Array(Arrow::RecordBatch)}
        batches = [] of Arrow::RecordBatch
        begin
          endpoints.each_with_index do |endpoint, index|
            stream = @endpoint_client.do_get(endpoint, @pool, known_schema: schema)
            schema = stream.schema if index == 0
            stream.each_batch { |batch| batches << batch }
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
