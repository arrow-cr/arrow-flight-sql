require "./protocol"
require "./messages"

module Arrow
  module FlightSql
    # Abstract Arrow Flight SQL service mixin implementing `Arrow::Flight::FlightService`.
    #
    # Automatically unpacks `google.protobuf.Any` envelopes for all Flight SQL
    # `GetFlightInfo`, `DoGet`, `DoPut`, and `DoAction` RPCs and dispatches to
    # clean overridable handler methods so any SQL engine can expose Flight SQL
    # over `Arrow::Flight::FlightServer`.
    #
    # ```
    # class MySqlService
    #   include Arrow::FlightSql::Service
    #
    #   def get_flight_info_statement(cmd, descriptor) : Arrow::Flight::FlightInfo
    #     ticket = Arrow::FlightSql::TicketStatementQuery.new(cmd.query.to_slice)
    #     packed = Arrow::FlightSql::ProtobufAny.pack(
    #       Arrow::FlightSql::TYPE_URL_TICKET_STATEMENT_QUERY,
    #       ticket.to_protobuf,
    #     )
    #     make_flight_sql_info(my_schema, descriptor, packed)
    #   end
    #
    #   def do_get_statement(ticket, raw_ticket) : Arrow::BatchStream
    #     run_query(String.new(ticket.statement_handle))
    #   end
    # end
    # ```
    module Service
      include Arrow::Flight::FlightService

      # Location URI advertised inside generated `FlightEndpoint`s (optional).
      def flight_sql_location_uri : String
        ""
      end

      # Handles `GetFlightInfo` for an ad-hoc `CommandStatementQuery`.
      abstract def get_flight_info_statement(
        cmd : CommandStatementQuery,
        descriptor : Arrow::Flight::FlightDescriptor,
      ) : Arrow::Flight::FlightInfo

      # Handles `DoGet` for a `TicketStatementQuery` previously issued by `#get_flight_info_statement`.
      abstract def do_get_statement(
        ticket : TicketStatementQuery,
        raw_ticket : Bytes,
      ) : Arrow::BatchStream

      # Handles `GetFlightInfo` for a `CommandStatementSubstraitPlan` (override to support Substrait).
      def get_flight_info_substrait_plan(
        cmd : CommandStatementSubstraitPlan,
        descriptor : Arrow::Flight::FlightDescriptor,
      ) : Arrow::Flight::FlightInfo
        raise Arrow::UnsupportedError.new("CommandStatementSubstraitPlan is not implemented")
      end

      # Handles `GetFlightInfo` for a `CommandPreparedStatementQuery`.
      def get_flight_info_prepared_statement(
        cmd : CommandPreparedStatementQuery,
        descriptor : Arrow::Flight::FlightDescriptor,
      ) : Arrow::Flight::FlightInfo
        raise Arrow::UnsupportedError.new("CommandPreparedStatementQuery is not implemented")
      end

      # Handles `DoGet` for a `CommandPreparedStatementQuery` ticket.
      def do_get_prepared_statement(
        cmd : CommandPreparedStatementQuery,
        raw_ticket : Bytes,
      ) : Arrow::BatchStream
        raise Arrow::UnsupportedError.new("CommandPreparedStatementQuery DoGet is not implemented")
      end

      # Handles `DoPut` parameter binding for a `CommandPreparedStatementQuery`.
      # Implementations take ownership of `batches` and must release them.
      def do_put_prepared_statement_query(
        cmd : CommandPreparedStatementQuery,
        schema : Arrow::Schema,
        batches : Array(Arrow::RecordBatch),
      ) : DoPutPreparedStatementResult
        batches.each(&.release)
        raise Arrow::UnsupportedError.new("Prepared statement parameter binding is not implemented")
      end

      # Handles `DoPut` for an ad-hoc `CommandStatementUpdate` and returns the affected row count
      # (`-1` if unknown).
      def do_put_statement_update(cmd : CommandStatementUpdate) : Int64
        raise Arrow::UnsupportedError.new("CommandStatementUpdate is not implemented")
      end

      # Handles `DoPut` for a `CommandStatementSubstraitPlan` that changes data, and returns the
      # affected row count (`-1` if unknown).
      def do_put_statement_substrait_plan(cmd : CommandStatementSubstraitPlan) : Int64
        raise Arrow::UnsupportedError.new("CommandStatementSubstraitPlan is not implemented for updates")
      end

      # Handles `DoPut` for a `CommandPreparedStatementUpdate`, whose `batches` carry one row of
      # parameters per execution (none for unparameterized statements), and returns the affected
      # row count (`-1` if unknown). Implementations take ownership of `batches` and must
      # release them.
      def do_put_prepared_statement_update(
        cmd : CommandPreparedStatementUpdate,
        schema : Arrow::Schema,
        batches : Array(Arrow::RecordBatch),
      ) : Int64
        batches.each(&.release)
        raise Arrow::UnsupportedError.new("CommandPreparedStatementUpdate is not implemented")
      end

      # Handles `DoAction("CreatePreparedStatement")` and returns the prepared handle and schemas.
      def do_action_create_prepared_statement(
        req : ActionCreatePreparedStatementRequest,
      ) : ActionCreatePreparedStatementResult
        raise Arrow::UnsupportedError.new("CreatePreparedStatement is not implemented")
      end

      # Handles `DoAction("ClosePreparedStatement")` to release server-side prepared statement resources.
      def do_action_close_prepared_statement(
        req : ActionClosePreparedStatementRequest,
      ) : Nil
        raise Arrow::UnsupportedError.new("ClosePreparedStatement is not implemented")
      end

      # Handles `DoAction("CancelQuery")` / `DoAction("CancelFlightInfo")`.
      def do_action_cancel_query(
        req : ActionCancelQueryRequest,
      ) : ActionCancelQueryResult
        ActionCancelQueryResult.new(CancelResult::NotCancellable)
      end

      # Handles `DoAction("CreatePreparedSubstraitPlan")` like `#do_action_create_prepared_statement`.
      def do_action_create_prepared_substrait_plan(
        req : ActionCreatePreparedSubstraitPlanRequest,
      ) : ActionCreatePreparedStatementResult
        raise Arrow::UnsupportedError.new("CreatePreparedSubstraitPlan is not implemented")
      end

      # Handles `DoAction("BeginTransaction")` and returns the ID of the new transaction, which
      # clients send as the `transaction_id` of the statements that belong to it.
      def do_action_begin_transaction : Bytes
        raise Arrow::UnsupportedError.new("BeginTransaction is not implemented")
      end

      # Handles `DoAction("EndTransaction")`: commits or rolls back a transaction.
      def do_action_end_transaction(req : ActionEndTransactionRequest) : Nil
        raise Arrow::UnsupportedError.new("EndTransaction is not implemented")
      end

      # Handles `DoAction("BeginSavepoint")` and returns the ID of the new savepoint.
      def do_action_begin_savepoint(req : ActionBeginSavepointRequest) : Bytes
        raise Arrow::UnsupportedError.new("BeginSavepoint is not implemented")
      end

      # Handles `DoAction("EndSavepoint")`: releases or rolls back to a savepoint.
      def do_action_end_savepoint(req : ActionEndSavepointRequest) : Nil
        raise Arrow::UnsupportedError.new("EndSavepoint is not implemented")
      end

      # Handles `DoAction("RenewFlightEndpoint")` and returns the endpoint with a later
      # expiration time.
      def do_action_renew_flight_endpoint(endpoint : Arrow::Flight::FlightEndpoint) : Arrow::Flight::FlightEndpoint
        raise Arrow::UnsupportedError.new("RenewFlightEndpoint is not implemented")
      end

      # Handles `DoPut` for a `CommandStatementIngest`: loads the batches of `reader` into a table
      # and returns the number of rows (`-1` if unknown). Batches are pulled while the client is
      # still sending, and must be released.
      def do_put_statement_ingest(cmd : CommandStatementIngest, reader : Arrow::Flight::FlightDataReader) : Int64
        raise Arrow::UnsupportedError.new("CommandStatementIngest is not implemented")
      end

      # Handles `GetFlightInfo` for `CommandGetCatalogs`.
      def get_flight_info_catalogs(
        cmd : CommandGetCatalogs,
        descriptor : Arrow::Flight::FlightDescriptor,
      ) : Arrow::Flight::FlightInfo
        make_flight_sql_info(FlightSqlSchemas.get_catalogs, descriptor, descriptor.cmd)
      end

      # Handles `DoGet` for `CommandGetCatalogs`, streaming rows matching `FlightSqlSchemas::GET_CATALOGS`.
      def do_get_catalogs(cmd : CommandGetCatalogs) : Arrow::BatchStream
        Arrow::SingleBatchStream.new(FlightSqlSchemas.get_catalogs, nil)
      end

      # Handles `GetFlightInfo` for `CommandGetDbSchemas`.
      def get_flight_info_db_schemas(
        cmd : CommandGetDbSchemas,
        descriptor : Arrow::Flight::FlightDescriptor,
      ) : Arrow::Flight::FlightInfo
        make_flight_sql_info(FlightSqlSchemas.get_db_schemas, descriptor, descriptor.cmd)
      end

      # Handles `DoGet` for `CommandGetDbSchemas`, streaming rows matching `FlightSqlSchemas::GET_DB_SCHEMAS`.
      def do_get_db_schemas(cmd : CommandGetDbSchemas) : Arrow::BatchStream
        Arrow::SingleBatchStream.new(FlightSqlSchemas.get_db_schemas, nil)
      end

      # Handles `GetFlightInfo` for `CommandGetTables`.
      def get_flight_info_tables(
        cmd : CommandGetTables,
        descriptor : Arrow::Flight::FlightDescriptor,
      ) : Arrow::Flight::FlightInfo
        make_flight_sql_info(FlightSqlSchemas.get_tables(cmd.include_schema?), descriptor, descriptor.cmd)
      end

      # Handles `DoGet` for `CommandGetTables`, streaming rows matching `FlightSqlSchemas.get_tables`.
      def do_get_tables(cmd : CommandGetTables) : Arrow::BatchStream
        Arrow::SingleBatchStream.new(FlightSqlSchemas.get_tables(cmd.include_schema?), nil)
      end

      # Handles `GetFlightInfo` for `CommandGetTableTypes`.
      def get_flight_info_table_types(
        cmd : CommandGetTableTypes,
        descriptor : Arrow::Flight::FlightDescriptor,
      ) : Arrow::Flight::FlightInfo
        make_flight_sql_info(FlightSqlSchemas.get_table_types, descriptor, descriptor.cmd)
      end

      # Handles `DoGet` for `CommandGetTableTypes`, streaming rows matching `FlightSqlSchemas::GET_TABLE_TYPES`.
      def do_get_table_types(cmd : CommandGetTableTypes) : Arrow::BatchStream
        Arrow::SingleBatchStream.new(FlightSqlSchemas.get_table_types, nil)
      end

      # Handles `GetFlightInfo` for `CommandGetSqlInfo`.
      def get_flight_info_sql_info(
        cmd : CommandGetSqlInfo,
        descriptor : Arrow::Flight::FlightDescriptor,
      ) : Arrow::Flight::FlightInfo
        make_flight_sql_info(FlightSqlSchemas.get_sql_info, descriptor, descriptor.cmd)
      end

      # What the server tells about itself, by the codes in `SqlInfo`. Override this to be able to
      # answer `CommandGetSqlInfo`.
      #
      # ```
      # def sql_info : Hash(UInt32, Arrow::FlightSql::InfoValue)
      #   {
      #     Arrow::FlightSql::SqlInfo::FLIGHT_SQL_SERVER_NAME => "My server",
      #     Arrow::FlightSql::SqlInfo::FLIGHT_SQL_SERVER_SQL  => true,
      #   } of UInt32 => Arrow::FlightSql::InfoValue
      # end
      # ```
      def sql_info : Hash(UInt32, InfoValue)
        {} of UInt32 => InfoValue
      end

      # Handles `DoGet` for `CommandGetSqlInfo`, streaming rows matching
      # `FlightSqlSchemas::GET_SQL_INFO`: by default, the requested entries of `#sql_info`.
      def do_get_sql_info(cmd : CommandGetSqlInfo) : Arrow::BatchStream
        InfoValues.stream(FlightSqlSchemas.get_sql_info, sql_info, cmd.info)
      end

      # Handles `GetFlightInfo` for `CommandGetPrimaryKeys`.
      def get_flight_info_primary_keys(
        cmd : CommandGetPrimaryKeys,
        descriptor : Arrow::Flight::FlightDescriptor,
      ) : Arrow::Flight::FlightInfo
        make_flight_sql_info(FlightSqlSchemas.get_primary_keys, descriptor, descriptor.cmd)
      end

      # Handles `DoGet` for `CommandGetPrimaryKeys`, streaming rows matching `FlightSqlSchemas::GET_PRIMARY_KEYS`.
      def do_get_primary_keys(cmd : CommandGetPrimaryKeys) : Arrow::BatchStream
        Arrow::SingleBatchStream.new(FlightSqlSchemas.get_primary_keys, nil)
      end

      # Handles `GetFlightInfo` for `CommandGetExportedKeys`.
      def get_flight_info_exported_keys(
        cmd : CommandGetExportedKeys,
        descriptor : Arrow::Flight::FlightDescriptor,
      ) : Arrow::Flight::FlightInfo
        make_flight_sql_info(FlightSqlSchemas.get_imported_keys, descriptor, descriptor.cmd)
      end

      # Handles `DoGet` for `CommandGetExportedKeys`, streaming rows matching `FlightSqlSchemas::GET_IMPORTED_KEYS`.
      def do_get_exported_keys(cmd : CommandGetExportedKeys) : Arrow::BatchStream
        Arrow::SingleBatchStream.new(FlightSqlSchemas.get_imported_keys, nil)
      end

      # Handles `GetFlightInfo` for `CommandGetImportedKeys`.
      def get_flight_info_imported_keys(
        cmd : CommandGetImportedKeys,
        descriptor : Arrow::Flight::FlightDescriptor,
      ) : Arrow::Flight::FlightInfo
        make_flight_sql_info(FlightSqlSchemas.get_imported_keys, descriptor, descriptor.cmd)
      end

      # Handles `DoGet` for `CommandGetImportedKeys`, streaming rows matching `FlightSqlSchemas::GET_IMPORTED_KEYS`.
      def do_get_imported_keys(cmd : CommandGetImportedKeys) : Arrow::BatchStream
        Arrow::SingleBatchStream.new(FlightSqlSchemas.get_imported_keys, nil)
      end

      # Handles `GetFlightInfo` for `CommandGetCrossReference`.
      def get_flight_info_cross_reference(
        cmd : CommandGetCrossReference,
        descriptor : Arrow::Flight::FlightDescriptor,
      ) : Arrow::Flight::FlightInfo
        make_flight_sql_info(FlightSqlSchemas.get_imported_keys, descriptor, descriptor.cmd)
      end

      # Handles `DoGet` for `CommandGetCrossReference`, streaming rows matching `FlightSqlSchemas::GET_IMPORTED_KEYS`.
      def do_get_cross_reference(cmd : CommandGetCrossReference) : Arrow::BatchStream
        Arrow::SingleBatchStream.new(FlightSqlSchemas.get_imported_keys, nil)
      end

      # Handles `GetFlightInfo` for `CommandGetXdbcTypeInfo`.
      def get_flight_info_xdbc_type_info(
        cmd : CommandGetXdbcTypeInfo,
        descriptor : Arrow::Flight::FlightDescriptor,
      ) : Arrow::Flight::FlightInfo
        make_flight_sql_info(FlightSqlSchemas.get_xdbc_type_info, descriptor, descriptor.cmd)
      end

      # The data types of the server. Override this to be able to answer `CommandGetXdbcTypeInfo`.
      def xdbc_type_info : Array(XdbcTypeInfo)
        [] of XdbcTypeInfo
      end

      # Handles `DoGet` for `CommandGetXdbcTypeInfo`, streaming rows matching
      # `FlightSqlSchemas::GET_XDBC_TYPE_INFO`: by default, the requested ones of
      # `#xdbc_type_info`, ordered by code.
      def do_get_xdbc_type_info(cmd : CommandGetXdbcTypeInfo) : Arrow::BatchStream
        types = xdbc_type_info
        types = types.select { |type| type.data_type == cmd.data_type } if cmd.data_type
        XdbcTypeInfo.stream(types.sort_by(&.data_type))
      end

      # Fallback hook for non-Flight-SQL `GetFlightInfo` descriptors.
      def get_flight_info_fallback(descriptor : Arrow::Flight::FlightDescriptor) : Arrow::Flight::FlightInfo
        raise Arrow::UnsupportedError.new("Unsupported FlightDescriptor: #{descriptor.type}")
      end

      # Fallback hook for non-Flight-SQL `DoGet` tickets.
      def do_get_fallback(ticket : Arrow::Flight::Ticket) : Arrow::BatchStream
        raise Arrow::UnsupportedError.new("Unsupported Flight ticket")
      end

      # Fallback hook for non-Flight-SQL `DoPut` uploads.
      def do_put_fallback(
        descriptor : Arrow::Flight::FlightDescriptor,
        schema : Arrow::Schema,
        batches : Array(Arrow::RecordBatch),
      ) : Arrow::Flight::PutResult
        batches.each(&.release)
        raise Arrow::UnsupportedError.new("Unsupported Flight DoPut")
      end

      # Fallback hook for unknown `DoAction` requests.
      def do_action_fallback(action : Arrow::Flight::Action) : Array(Arrow::Flight::ActionResult)
        raise Arrow::UnsupportedError.new("Unknown Flight SQL action: #{action.type.inspect}")
      end

      # Lists available flights (defaults to an empty array).
      def list_flights(criteria : Arrow::Flight::Criteria) : Array(Arrow::Flight::FlightInfo)
        [] of Arrow::Flight::FlightInfo
      end

      # Dispatches `GetFlightInfo` to the appropriate Flight SQL handler or `#get_flight_info_fallback`.
      def get_flight_info(descriptor : Arrow::Flight::FlightDescriptor) : Arrow::Flight::FlightInfo
        if descriptor.type.cmd? && (unpacked = ProtobufAny.unpack_slices?(descriptor.cmd))
          type_url, value_slice = unpacked
          if type_url.starts_with?(FLIGHT_SQL_TYPE_URL_PREFIX)
            return dispatch_flight_sql_get_flight_info(descriptor, type_url, value_slice)
          end
        end
        get_flight_info_fallback(descriptor)
      end

      # Dispatches `DoGet` to the appropriate Flight SQL handler or `#do_get_fallback`.
      def do_get(ticket : Arrow::Flight::Ticket) : Arrow::BatchStream
        raw_bytes = ticket.ticket
        if unpacked = ProtobufAny.unpack_slices?(raw_bytes)
          type_url, value_slice = unpacked
          if type_url.starts_with?(FLIGHT_SQL_TYPE_URL_PREFIX)
            return dispatch_flight_sql_do_get(type_url, value_slice, raw_bytes)
          end
        end
        do_get_fallback(ticket)
      end

      # Dispatches `CommandStatementIngest` uploads to `#do_put_statement_ingest` as they arrive,
      # and complete ones of any other kind to `#do_put`.
      def do_put_stream(reader : Arrow::Flight::FlightDataReader, results : Arrow::Flight::PutResultWriter) : Nil
        descriptor = reader.descriptor
        if descriptor.type.cmd? && (unpacked = ProtobufAny.unpack_slices?(descriptor.cmd)) &&
           unpacked[0] == TYPE_URL_COMMAND_STATEMENT_INGEST
          count = do_put_statement_ingest(CommandStatementIngest.from_protobuf(unpacked[1]), reader)
          results.write(DoPutUpdateResult.new(count).to_protobuf)
          return
        end
        super
      end

      # Dispatches `DoPut` to `#do_put_prepared_statement_query`, `#do_put_statement_update`,
      # `#do_put_prepared_statement_update`, or `#do_put_fallback`.
      def do_put(
        descriptor : Arrow::Flight::FlightDescriptor,
        schema : Arrow::Schema,
        batches : Array(Arrow::RecordBatch),
      ) : Arrow::Flight::PutResult
        unpacked = releasing_on_error(batches) { ProtobufAny.unpack_slices?(descriptor.cmd) } if descriptor.type.cmd?
        if unpacked
          type_url, value_slice = unpacked
          case type_url
          when TYPE_URL_COMMAND_PREPARED_STATEMENT_QUERY
            cmd = releasing_on_error(batches) { CommandPreparedStatementQuery.from_protobuf(value_slice) }
            res = do_put_prepared_statement_query(cmd, schema, batches)
            return Arrow::Flight::PutResult.new(res.to_protobuf)
          when TYPE_URL_COMMAND_STATEMENT_UPDATE
            batches.each(&.release)
            count = do_put_statement_update(CommandStatementUpdate.from_protobuf(value_slice))
            return Arrow::Flight::PutResult.new(DoPutUpdateResult.new(count).to_protobuf)
          when TYPE_URL_COMMAND_STATEMENT_SUBSTRAIT_PLAN
            batches.each(&.release)
            count = do_put_statement_substrait_plan(CommandStatementSubstraitPlan.from_protobuf(value_slice))
            return Arrow::Flight::PutResult.new(DoPutUpdateResult.new(count).to_protobuf)
          when TYPE_URL_COMMAND_PREPARED_STATEMENT_UPDATE
            cmd = releasing_on_error(batches) { CommandPreparedStatementUpdate.from_protobuf(value_slice) }
            count = do_put_prepared_statement_update(cmd, schema, batches)
            return Arrow::Flight::PutResult.new(DoPutUpdateResult.new(count).to_protobuf)
          end
        end
        do_put_fallback(descriptor, schema, batches)
      end

      private def releasing_on_error(batches : Array(Arrow::RecordBatch), & : -> T) : T forall T
        yield
      rescue ex
        batches.each(&.release)
        raise ex
      end

      # Lists the actions of Flight SQL. Those that are not implemented fail when invoked.
      def list_actions : Array(Arrow::Flight::ActionType)
        [
          Arrow::Flight::ActionType.new(ACTION_CREATE_PREPARED_STATEMENT, "Creates a reusable prepared statement resource on the server."),
          Arrow::Flight::ActionType.new(ACTION_CREATE_PREPARED_SUBSTRAIT_PLAN, "Creates a reusable prepared statement from a Substrait plan."),
          Arrow::Flight::ActionType.new(ACTION_CLOSE_PREPARED_STATEMENT, "Closes a reusable prepared statement resource on the server."),
          Arrow::Flight::ActionType.new(ACTION_BEGIN_TRANSACTION, "Begins a transaction."),
          Arrow::Flight::ActionType.new(ACTION_END_TRANSACTION, "Commits or rolls back a transaction."),
          Arrow::Flight::ActionType.new(ACTION_BEGIN_SAVEPOINT, "Creates a savepoint in a transaction."),
          Arrow::Flight::ActionType.new(ACTION_END_SAVEPOINT, "Releases or rolls back to a savepoint."),
          Arrow::Flight::ActionType.new(ACTION_CANCEL_QUERY, "Cancels a query (superseded by CancelFlightInfo)."),
          Arrow::Flight::ActionType.new(ACTION_CANCEL_FLIGHT_INFO, "Cancels a query."),
          Arrow::Flight::ActionType.new(ACTION_RENEW_FLIGHT_ENDPOINT, "Extends the expiration time of an endpoint."),
        ]
      end

      # Dispatches `DoAction` to the Flight SQL action handlers or `#do_action_fallback`.
      def do_action(action : Arrow::Flight::Action) : Array(Arrow::Flight::ActionResult)
        body = action.body
        case action.type
        when ACTION_CREATE_PREPARED_STATEMENT
          value = unpack_action(body, TYPE_URL_ACTION_CREATE_PREPARED_STATEMENT_REQ)
          result = do_action_create_prepared_statement(ActionCreatePreparedStatementRequest.from_protobuf(value))
          pack_action_result(TYPE_URL_ACTION_CREATE_PREPARED_STATEMENT_RES, result)
        when ACTION_CREATE_PREPARED_SUBSTRAIT_PLAN
          value = unpack_action(body, TYPE_URL_ACTION_CREATE_PREPARED_SUBSTRAIT_PLAN_REQ)
          result = do_action_create_prepared_substrait_plan(ActionCreatePreparedSubstraitPlanRequest.from_protobuf(value))
          pack_action_result(TYPE_URL_ACTION_CREATE_PREPARED_STATEMENT_RES, result)
        when ACTION_CLOSE_PREPARED_STATEMENT
          value = unpack_action(body, TYPE_URL_ACTION_CLOSE_PREPARED_STATEMENT_REQ)
          do_action_close_prepared_statement(ActionClosePreparedStatementRequest.from_protobuf(value))
          no_action_result
        when ACTION_BEGIN_TRANSACTION
          unpack_action(body, TYPE_URL_ACTION_BEGIN_TRANSACTION_REQ)
          pack_action_result(TYPE_URL_ACTION_BEGIN_TRANSACTION_RES, ActionBeginTransactionResult.new(do_action_begin_transaction))
        when ACTION_END_TRANSACTION
          value = unpack_action(body, TYPE_URL_ACTION_END_TRANSACTION_REQ)
          request = ActionEndTransactionRequest.from_protobuf(value)
          raise ArgumentError.new("EndTransaction requires COMMIT or ROLLBACK") if request.action.unspecified?
          do_action_end_transaction(request)
          no_action_result
        when ACTION_BEGIN_SAVEPOINT
          value = unpack_action(body, TYPE_URL_ACTION_BEGIN_SAVEPOINT_REQ)
          savepoint = do_action_begin_savepoint(ActionBeginSavepointRequest.from_protobuf(value))
          pack_action_result(TYPE_URL_ACTION_BEGIN_SAVEPOINT_RES, ActionBeginSavepointResult.new(savepoint))
        when ACTION_END_SAVEPOINT
          value = unpack_action(body, TYPE_URL_ACTION_END_SAVEPOINT_REQ)
          request = ActionEndSavepointRequest.from_protobuf(value)
          raise ArgumentError.new("EndSavepoint requires RELEASE or ROLLBACK") if request.action.unspecified?
          do_action_end_savepoint(request)
          no_action_result
        when ACTION_CANCEL_QUERY
          result = do_action_cancel_query(cancel_query_request(body))
          pack_action_result(TYPE_URL_ACTION_CANCEL_QUERY_RES, result)
        when ACTION_CANCEL_FLIGHT_INFO
          # `CancelFlightInfoRequest` and `CancelFlightInfoResult` have the same encoding
          result = do_action_cancel_query(ActionCancelQueryRequest.from_protobuf(body))
          [Arrow::Flight::ActionResult.new(result.to_protobuf)]
        when ACTION_RENEW_FLIGHT_ENDPOINT
          request = Arrow::Flight::RenewFlightEndpointRequest.from_proto(body)
          [Arrow::Flight::ActionResult.new(do_action_renew_flight_endpoint(request.endpoint).to_proto)]
        else
          do_action_fallback(action)
        end
      end

      private def no_action_result : Array(Arrow::Flight::ActionResult)
        [] of Arrow::Flight::ActionResult
      end

      private def unpack_action(body : Bytes, expected_type_url : String) : Bytes
        type_url, value = ProtobufAny.unpack_slices?(body) ||
                          raise Arrow::Error.new("Invalid google.protobuf.Any payload: missing type_url")
        raise Arrow::Error.new("Expected #{expected_type_url}, got #{type_url.inspect}") unless type_url == expected_type_url
        value
      end

      private def pack_action_result(type_url : String, message) : Array(Arrow::Flight::ActionResult)
        [Arrow::Flight::ActionResult.new(ProtobufAny.pack_message(type_url) { |w| message.encode_to(w) })]
      end

      private def cancel_query_request(body : Bytes) : ActionCancelQueryRequest
        return ActionCancelQueryRequest.from_protobuf(body) unless unpacked = ProtobufAny.unpack_slices?(body)
        type_url, value = unpacked
        type_url == TYPE_URL_ACTION_CANCEL_QUERY_REQ ? ActionCancelQueryRequest.from_protobuf(value) : ActionCancelQueryRequest.new(value.dup)
      end

      # Helper that constructs a single-endpoint `Arrow::Flight::FlightInfo`
      # encoding `schema`, `descriptor`, `ticket_bytes`, and `#flight_sql_location_uri`.
      protected def make_flight_sql_info(
        schema : Arrow::Schema,
        descriptor : Arrow::Flight::FlightDescriptor,
        ticket_bytes : Bytes,
      ) : Arrow::Flight::FlightInfo
        locs = flight_sql_location_uri.empty? ? [] of Arrow::Flight::Location : [Arrow::Flight::Location.new(flight_sql_location_uri)]
        ep = Arrow::Flight::FlightEndpoint.new(Arrow::Flight::Ticket.new(ticket_bytes), locs)
        Arrow::Flight::FlightInfo.new(
          Arrow::Flight::WireCodec.encode_schema(schema),
          descriptor,
          [ep],
        )
      end

      private def dispatch_flight_sql_get_flight_info(
        descriptor : Arrow::Flight::FlightDescriptor,
        type_url : String,
        value_slice : Bytes,
      ) : Arrow::Flight::FlightInfo
        case type_url
        when TYPE_URL_COMMAND_STATEMENT_QUERY
          get_flight_info_statement(CommandStatementQuery.from_protobuf(value_slice), descriptor)
        when TYPE_URL_COMMAND_STATEMENT_SUBSTRAIT_PLAN
          get_flight_info_substrait_plan(CommandStatementSubstraitPlan.from_protobuf(value_slice), descriptor)
        when TYPE_URL_COMMAND_PREPARED_STATEMENT_QUERY
          get_flight_info_prepared_statement(CommandPreparedStatementQuery.from_protobuf(value_slice), descriptor)
        when TYPE_URL_COMMAND_GET_CATALOGS
          get_flight_info_catalogs(CommandGetCatalogs.from_protobuf(value_slice), descriptor)
        when TYPE_URL_COMMAND_GET_DB_SCHEMAS
          get_flight_info_db_schemas(CommandGetDbSchemas.from_protobuf(value_slice), descriptor)
        when TYPE_URL_COMMAND_GET_TABLES
          get_flight_info_tables(CommandGetTables.from_protobuf(value_slice), descriptor)
        when TYPE_URL_COMMAND_GET_TABLE_TYPES
          get_flight_info_table_types(CommandGetTableTypes.from_protobuf(value_slice), descriptor)
        when TYPE_URL_COMMAND_GET_SQL_INFO
          get_flight_info_sql_info(CommandGetSqlInfo.from_protobuf(value_slice), descriptor)
        when TYPE_URL_COMMAND_GET_PRIMARY_KEYS
          get_flight_info_primary_keys(CommandGetPrimaryKeys.from_protobuf(value_slice), descriptor)
        when TYPE_URL_COMMAND_GET_EXPORTED_KEYS
          get_flight_info_exported_keys(CommandGetExportedKeys.from_protobuf(value_slice), descriptor)
        when TYPE_URL_COMMAND_GET_IMPORTED_KEYS
          get_flight_info_imported_keys(CommandGetImportedKeys.from_protobuf(value_slice), descriptor)
        when TYPE_URL_COMMAND_GET_CROSS_REFERENCE
          get_flight_info_cross_reference(CommandGetCrossReference.from_protobuf(value_slice), descriptor)
        when TYPE_URL_COMMAND_GET_XDBC_TYPE_INFO
          get_flight_info_xdbc_type_info(CommandGetXdbcTypeInfo.from_protobuf(value_slice), descriptor)
        else
          raise Arrow::UnsupportedError.new("Unsupported Flight SQL command: #{type_url.inspect}")
        end
      end

      private def dispatch_flight_sql_do_get(type_url : String, value_slice : Bytes, raw_ticket : Bytes) : Arrow::BatchStream
        case type_url
        when TYPE_URL_TICKET_STATEMENT_QUERY
          do_get_statement(TicketStatementQuery.from_protobuf(value_slice), raw_ticket)
        when TYPE_URL_COMMAND_PREPARED_STATEMENT_QUERY
          do_get_prepared_statement(CommandPreparedStatementQuery.from_protobuf(value_slice), raw_ticket)
        when TYPE_URL_COMMAND_GET_CATALOGS
          do_get_catalogs(CommandGetCatalogs.from_protobuf(value_slice))
        when TYPE_URL_COMMAND_GET_DB_SCHEMAS
          do_get_db_schemas(CommandGetDbSchemas.from_protobuf(value_slice))
        when TYPE_URL_COMMAND_GET_TABLES
          do_get_tables(CommandGetTables.from_protobuf(value_slice))
        when TYPE_URL_COMMAND_GET_TABLE_TYPES
          do_get_table_types(CommandGetTableTypes.from_protobuf(value_slice))
        when TYPE_URL_COMMAND_GET_SQL_INFO
          do_get_sql_info(CommandGetSqlInfo.from_protobuf(value_slice))
        when TYPE_URL_COMMAND_GET_PRIMARY_KEYS
          do_get_primary_keys(CommandGetPrimaryKeys.from_protobuf(value_slice))
        when TYPE_URL_COMMAND_GET_EXPORTED_KEYS
          do_get_exported_keys(CommandGetExportedKeys.from_protobuf(value_slice))
        when TYPE_URL_COMMAND_GET_IMPORTED_KEYS
          do_get_imported_keys(CommandGetImportedKeys.from_protobuf(value_slice))
        when TYPE_URL_COMMAND_GET_CROSS_REFERENCE
          do_get_cross_reference(CommandGetCrossReference.from_protobuf(value_slice))
        when TYPE_URL_COMMAND_GET_XDBC_TYPE_INFO
          do_get_xdbc_type_info(CommandGetXdbcTypeInfo.from_protobuf(value_slice))
        else
          raise Arrow::UnsupportedError.new("Unsupported Flight SQL ticket: #{type_url.inspect}")
        end
      end
    end
  end
end
