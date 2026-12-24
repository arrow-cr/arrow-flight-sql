require "./protocol"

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

      # Handles `DoGet` for `CommandGetSqlInfo`, streaming rows matching `FlightSqlSchemas::GET_SQL_INFO`.
      def do_get_sql_info(cmd : CommandGetSqlInfo) : Arrow::BatchStream
        Arrow::SingleBatchStream.new(FlightSqlSchemas.get_sql_info, nil)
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

      # Dispatches `DoPut` to `#do_put_prepared_statement_query` or `#do_put_fallback`.
      def do_put(
        descriptor : Arrow::Flight::FlightDescriptor,
        schema : Arrow::Schema,
        batches : Array(Arrow::RecordBatch),
      ) : Arrow::Flight::PutResult
        if descriptor.type.cmd? && (unpacked = ProtobufAny.unpack_slices?(descriptor.cmd))
          type_url, value_slice = unpacked
          if type_url == TYPE_URL_COMMAND_PREPARED_STATEMENT_QUERY
            cmd = CommandPreparedStatementQuery.from_protobuf(value_slice)
            res = do_put_prepared_statement_query(cmd, schema, batches)
            return Arrow::Flight::PutResult.new(res.to_protobuf)
          end
        end
        do_put_fallback(descriptor, schema, batches)
      end

      # Dispatches `DoAction` to the Flight SQL action handlers or `#do_action_fallback`.
      def do_action(action : Arrow::Flight::Action) : Array(Arrow::Flight::ActionResult)
        case action.type
        when ACTION_CREATE_PREPARED_STATEMENT
          unpacked = ProtobufAny.unpack_slices?(action.body)
          raise Arrow::Error.new("Invalid google.protobuf.Any payload: missing type_url") unless unpacked
          type_url, value_slice = unpacked
          unless type_url == TYPE_URL_ACTION_CREATE_PREPARED_STATEMENT_REQ
            raise Arrow::Error.new("Expected #{TYPE_URL_ACTION_CREATE_PREPARED_STATEMENT_REQ}, got #{type_url.inspect}")
          end
          req = ActionCreatePreparedStatementRequest.from_protobuf(value_slice)
          res = do_action_create_prepared_statement(req)
          packed = ProtobufAny.pack_message(TYPE_URL_ACTION_CREATE_PREPARED_STATEMENT_RES) { |w| res.encode_to(w) }
          [Arrow::Flight::ActionResult.new(packed)]
        when ACTION_CLOSE_PREPARED_STATEMENT
          unpacked = ProtobufAny.unpack_slices?(action.body)
          raise Arrow::Error.new("Invalid google.protobuf.Any payload: missing type_url") unless unpacked
          type_url, value_slice = unpacked
          unless type_url == TYPE_URL_ACTION_CLOSE_PREPARED_STATEMENT_REQ
            raise Arrow::Error.new("Expected #{TYPE_URL_ACTION_CLOSE_PREPARED_STATEMENT_REQ}, got #{type_url.inspect}")
          end
          req = ActionClosePreparedStatementRequest.from_protobuf(value_slice)
          do_action_close_prepared_statement(req)
          [] of Arrow::Flight::ActionResult
        when ACTION_CANCEL_QUERY
          req = if unpacked = ProtobufAny.unpack_slices?(action.body)
                  type_url, value_slice = unpacked
                  if type_url == TYPE_URL_ACTION_CANCEL_QUERY_REQ
                    ActionCancelQueryRequest.from_protobuf(value_slice)
                  else
                    owned = Bytes.new(value_slice.size)
                    Intrinsics.memcpy(owned.to_unsafe.as(Void*), value_slice.to_unsafe.as(Void*), value_slice.size.to_u64, false) unless value_slice.empty?
                    ActionCancelQueryRequest.new(owned)
                  end
                else
                  ActionCancelQueryRequest.from_protobuf(action.body)
                end
          res = do_action_cancel_query(req)
          packed = ProtobufAny.pack_message(TYPE_URL_ACTION_CANCEL_QUERY_RES) { |w| res.encode_to(w) }
          [Arrow::Flight::ActionResult.new(packed)]
        when ACTION_CANCEL_FLIGHT_INFO
          req = ActionCancelQueryRequest.from_protobuf(action.body)
          res = do_action_cancel_query(req)
          [Arrow::Flight::ActionResult.new(res.to_protobuf)]
        else
          do_action_fallback(action)
        end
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
        else
          raise Arrow::UnsupportedError.new("Unsupported Flight SQL ticket: #{type_url.inspect}")
        end
      end
    end
  end
end
