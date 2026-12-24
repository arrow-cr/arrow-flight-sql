require "arrow-flight"

module Arrow
  # Pure-Crystal Apache Arrow Flight SQL wire protocol, abstract server
  # service mixin (`Service`), and streaming client (`Client`).
  #
  # ```
  # require "arrow-flight-sql"
  #
  # client = Arrow::FlightSql::Client.connect("127.0.0.1", 8815)
  # begin
  #   schema, batches = client.execute("SELECT 1 AS n")
  #   begin
  #     puts "Returned #{batches.sum(&.row_count)} rows for #{schema.fields.map(&.name)}"
  #   ensure
  #     batches.each(&.release)
  #   end
  # ensure
  #   client.close
  # end
  # ```
  module FlightSql
    # Type URL prefix for official Apache Arrow Flight SQL `google.protobuf.Any` messages.
    FLIGHT_SQL_TYPE_URL_PREFIX = "type.googleapis.com/arrow.flight.protocol.sql."

    TYPE_URL_COMMAND_STATEMENT_QUERY              = "#{FLIGHT_SQL_TYPE_URL_PREFIX}CommandStatementQuery"
    TYPE_URL_COMMAND_STATEMENT_SUBSTRAIT_PLAN     = "#{FLIGHT_SQL_TYPE_URL_PREFIX}CommandStatementSubstraitPlan"
    TYPE_URL_COMMAND_PREPARED_STATEMENT_QUERY     = "#{FLIGHT_SQL_TYPE_URL_PREFIX}CommandPreparedStatementQuery"
    TYPE_URL_COMMAND_GET_CATALOGS                 = "#{FLIGHT_SQL_TYPE_URL_PREFIX}CommandGetCatalogs"
    TYPE_URL_COMMAND_GET_DB_SCHEMAS               = "#{FLIGHT_SQL_TYPE_URL_PREFIX}CommandGetDbSchemas"
    TYPE_URL_COMMAND_GET_TABLES                   = "#{FLIGHT_SQL_TYPE_URL_PREFIX}CommandGetTables"
    TYPE_URL_COMMAND_GET_TABLE_TYPES              = "#{FLIGHT_SQL_TYPE_URL_PREFIX}CommandGetTableTypes"
    TYPE_URL_COMMAND_GET_SQL_INFO                 = "#{FLIGHT_SQL_TYPE_URL_PREFIX}CommandGetSqlInfo"
    TYPE_URL_TICKET_STATEMENT_QUERY               = "#{FLIGHT_SQL_TYPE_URL_PREFIX}TicketStatementQuery"
    TYPE_URL_ACTION_CREATE_PREPARED_STATEMENT_REQ = "#{FLIGHT_SQL_TYPE_URL_PREFIX}ActionCreatePreparedStatementRequest"
    TYPE_URL_ACTION_CREATE_PREPARED_STATEMENT_RES = "#{FLIGHT_SQL_TYPE_URL_PREFIX}ActionCreatePreparedStatementResult"
    TYPE_URL_ACTION_CLOSE_PREPARED_STATEMENT_REQ  = "#{FLIGHT_SQL_TYPE_URL_PREFIX}ActionClosePreparedStatementRequest"
    TYPE_URL_DO_PUT_PREPARED_STATEMENT_RESULT     = "#{FLIGHT_SQL_TYPE_URL_PREFIX}DoPutPreparedStatementResult"
    TYPE_URL_ACTION_CANCEL_QUERY_REQ              = "#{FLIGHT_SQL_TYPE_URL_PREFIX}ActionCancelQueryRequest"
    TYPE_URL_ACTION_CANCEL_QUERY_RES              = "#{FLIGHT_SQL_TYPE_URL_PREFIX}ActionCancelQueryResult"

    ACTION_CREATE_PREPARED_STATEMENT = "CreatePreparedStatement"
    ACTION_CLOSE_PREPARED_STATEMENT  = "ClosePreparedStatement"
    ACTION_CANCEL_QUERY              = "CancelQuery"
    ACTION_CANCEL_FLIGHT_INFO        = "CancelFlightInfo"

    # Official `arrow.flight.protocol.sql.SqlInfo` enum IDs.
    module SqlInfo
      FLIGHT_SQL_SERVER_NAME          =   0_u32
      FLIGHT_SQL_SERVER_VERSION       =   1_u32
      FLIGHT_SQL_SERVER_ARROW_VERSION =   2_u32
      FLIGHT_SQL_SERVER_READ_ONLY     =   3_u32
      FLIGHT_SQL_SERVER_SQL           =   4_u32
      FLIGHT_SQL_SERVER_SUBSTRAIT     =   5_u32
      SQL_DDL_CATALOG                 = 500_u32
      SQL_DDL_SCHEMA                  = 501_u32
      SQL_DDL_TABLE                   = 502_u32
      SQL_IDENTIFIER_CASE             = 503_u32
      SQL_IDENTIFIER_QUOTE_CHAR       = 504_u32
      SQL_QUOTED_IDENTIFIER_CASE      = 505_u32
      SQL_ALL_TABLES_ARE_SELECTABLE   = 506_u32
      SQL_NULL_ORDERING               = 507_u32
      SQL_SEARCH_STRING_ESCAPE        = 510_u32
      SQL_TRANSACTIONS_SUPPORTED      = 554_u32
    end

    # Protobuf `google.protobuf.Any` wire envelope (field 1: `type_url`, field 2: `value`)
    # used to wrap Flight SQL commands, tickets, and action requests/results.
    struct ProtobufAny
      ANY_PREFIX_BYTES = "type.googleapis.com/".to_slice

      getter type_url : String
      getter value : Bytes

      def initialize(@type_url : String, @value : Bytes = Bytes.empty)
      end

      def encode_to(w : Arrow::Flight::Protobuf::FastWriterRef) : Nil
        w.write_string_field(1, @type_url)
        w.write_bytes_field(2, @value)
      end

      def to_protobuf : Bytes
        Arrow::Flight::Protobuf.encode_fast { |w| encode_to(w) }
      end

      def self.from_reader(r : Arrow::Flight::Protobuf::SliceReader) : ProtobufAny
        type_url = ""
        value = Bytes.empty
        r.each_field do |fn, wt|
          case fn
          when 1 then type_url = intern_type_url(r.read_slice)
          when 2 then value = r.read_bytes
          else        r.skip(wt)
          end
        end
        new(type_url, value)
      end

      def self.from_protobuf(bytes : Bytes) : ProtobufAny
        from_reader(Arrow::Flight::Protobuf::SliceReader.new(bytes))
      end

      # Packs a serialized Protobuf message into a `google.protobuf.Any` wire envelope.
      def self.pack(type_url : String, msg_bytes : Bytes) : Bytes
        Arrow::Flight::Protobuf.encode_fast do |w|
          w.write_string_field(1, type_url)
          w.write_bytes_field(2, msg_bytes)
        end
      end

      # Packs a Protobuf message directly into a `google.protobuf.Any` wire envelope
      # using a single stack-buffered pass with zero intermediate message `Bytes` allocation.
      def self.pack_message(type_url : String, & : Arrow::Flight::Protobuf::FastWriterRef ->) : Bytes
        Arrow::Flight::Protobuf.encode_fast do |w|
          w.write_string_field(1, type_url)
          w.write_message_if_nonempty(2) { yield w }
        end
      end

      # Unpacks a serialized `google.protobuf.Any` wire envelope.
      def self.unpack(bytes : Bytes) : ProtobufAny
        any = from_protobuf(bytes)
        raise Arrow::Error.new("Invalid google.protobuf.Any payload: missing type_url") if any.type_url.empty?
        any
      end

      # Zero-allocation slice unpacker for a `google.protobuf.Any` envelope.
      # Returns `{type_url_string_interned, value_slice}` aliasing `bytes`, or `nil`
      # if `bytes` is not a valid `type.googleapis.com/` `Any` envelope.
      def self.unpack_slices?(bytes : Bytes) : {String, Bytes}?
        return nil if bytes.empty?
        url_slice = Bytes.empty
        value = Bytes.empty
        saw_type_url = false
        r = Arrow::Flight::Protobuf::SliceReader.new(bytes)
        r.each_field do |fn, wt|
          case fn
          when 1
            return nil unless wt == Arrow::Flight::Protobuf::WIRE_LEN
            url_slice = r.read_slice
            saw_type_url = true
          when 2
            return nil unless wt == Arrow::Flight::Protobuf::WIRE_LEN
            value = r.read_slice
          else
            return nil
          end
        end
        return nil unless saw_type_url && url_slice.size >= ANY_PREFIX_BYTES.size
        return nil unless url_slice[0, ANY_PREFIX_BYTES.size] == ANY_PREFIX_BYTES
        {intern_type_url(url_slice), value}
      rescue
        nil
      end

      # Attempts to unpack a `google.protobuf.Any` envelope, returning `nil` if
      # `bytes` is not a valid `Any` message (e.g., raw SQL or legacy Flight tickets).
      def self.unpack?(bytes : Bytes) : ProtobufAny?
        res = unpack_slices?(bytes)
        return nil unless res
        type_url, val_slice = res
        owned_val = if val_slice.empty?
                      Bytes.empty
                    else
                      buf = Bytes.new(val_slice.size)
                      Intrinsics.memcpy(buf.to_unsafe.as(Void*), val_slice.to_unsafe.as(Void*), val_slice.size.to_u64, false)
                      buf
                    end
        new(type_url, owned_val)
      end

      # Fast zero-allocation check matching a `google.protobuf.Any` envelope whose
      # `type_url` equals `expected_type_url`, returning its raw `value` slice.
      def self.unpack_matching_bytes?(bytes : Bytes, expected_type_url : Bytes) : Bytes?
        return nil if bytes.empty?
        matched = false
        value = Bytes.empty
        r = Arrow::Flight::Protobuf::SliceReader.new(bytes)
        r.each_field do |fn, wt|
          case fn
          when 1
            return nil unless wt == Arrow::Flight::Protobuf::WIRE_LEN
            url_bytes = r.read_slice
            return nil unless url_bytes == expected_type_url
            matched = true
          when 2
            return nil unless wt == Arrow::Flight::Protobuf::WIRE_LEN
            value = r.read_slice
          else
            return nil
          end
        end
        matched ? value : nil
      rescue
        nil
      end

      def unpack : {String, Bytes}
        {@type_url, @value}
      end

      # Interns known Apache Arrow Flight SQL `type_url` constants to avoid allocating
      # a fresh `String` on every `Any` unpack.
      protected def self.intern_type_url(slice : Bytes) : String
        return "" if slice.empty?
        case slice.size
        when TYPE_URL_COMMAND_GET_TABLES.bytesize
          return TYPE_URL_COMMAND_GET_TABLES if slice == TYPE_URL_COMMAND_GET_TABLES.to_slice
        when TYPE_URL_COMMAND_GET_SQL_INFO.bytesize
          return TYPE_URL_COMMAND_GET_SQL_INFO if slice == TYPE_URL_COMMAND_GET_SQL_INFO.to_slice
        when TYPE_URL_COMMAND_GET_CATALOGS.bytesize
          return TYPE_URL_COMMAND_GET_CATALOGS if slice == TYPE_URL_COMMAND_GET_CATALOGS.to_slice
        when TYPE_URL_COMMAND_GET_DB_SCHEMAS.bytesize
          return TYPE_URL_COMMAND_GET_DB_SCHEMAS if slice == TYPE_URL_COMMAND_GET_DB_SCHEMAS.to_slice
        when TYPE_URL_COMMAND_GET_TABLE_TYPES.bytesize
          return TYPE_URL_COMMAND_GET_TABLE_TYPES if slice == TYPE_URL_COMMAND_GET_TABLE_TYPES.to_slice
          return TYPE_URL_TICKET_STATEMENT_QUERY if slice == TYPE_URL_TICKET_STATEMENT_QUERY.to_slice
        when TYPE_URL_COMMAND_STATEMENT_QUERY.bytesize
          return TYPE_URL_COMMAND_STATEMENT_QUERY if slice == TYPE_URL_COMMAND_STATEMENT_QUERY.to_slice
        when TYPE_URL_ACTION_CANCEL_QUERY_REQ.bytesize
          return TYPE_URL_ACTION_CANCEL_QUERY_REQ if slice == TYPE_URL_ACTION_CANCEL_QUERY_REQ.to_slice
        when TYPE_URL_ACTION_CANCEL_QUERY_RES.bytesize
          return TYPE_URL_ACTION_CANCEL_QUERY_RES if slice == TYPE_URL_ACTION_CANCEL_QUERY_RES.to_slice
        when TYPE_URL_DO_PUT_PREPARED_STATEMENT_RESULT.bytesize
          return TYPE_URL_DO_PUT_PREPARED_STATEMENT_RESULT if slice == TYPE_URL_DO_PUT_PREPARED_STATEMENT_RESULT.to_slice
        when TYPE_URL_COMMAND_PREPARED_STATEMENT_QUERY.bytesize
          return TYPE_URL_COMMAND_PREPARED_STATEMENT_QUERY if slice == TYPE_URL_COMMAND_PREPARED_STATEMENT_QUERY.to_slice
          return TYPE_URL_COMMAND_STATEMENT_SUBSTRAIT_PLAN if slice == TYPE_URL_COMMAND_STATEMENT_SUBSTRAIT_PLAN.to_slice
        when TYPE_URL_ACTION_CLOSE_PREPARED_STATEMENT_REQ.bytesize
          return TYPE_URL_ACTION_CLOSE_PREPARED_STATEMENT_REQ if slice == TYPE_URL_ACTION_CLOSE_PREPARED_STATEMENT_REQ.to_slice
          return TYPE_URL_ACTION_CREATE_PREPARED_STATEMENT_RES if slice == TYPE_URL_ACTION_CREATE_PREPARED_STATEMENT_RES.to_slice
        when TYPE_URL_ACTION_CREATE_PREPARED_STATEMENT_REQ.bytesize
          return TYPE_URL_ACTION_CREATE_PREPARED_STATEMENT_REQ if slice == TYPE_URL_ACTION_CREATE_PREPARED_STATEMENT_REQ.to_slice
        end
        String.new(slice)
      end
    end

    # Flight SQL `CommandStatementQuery` message executing an ad-hoc SQL statement.
    struct CommandStatementQuery
      getter query : String
      getter transaction_id : Bytes?

      def initialize(@query : String, @transaction_id : Bytes? = nil)
      end

      def encode_to(w : Arrow::Flight::Protobuf::FastWriterRef) : Nil
        w.write_string_field(1, @query)
        if tid = @transaction_id
          w.write_message_field(2, tid)
        end
      end

      def to_protobuf : Bytes
        Arrow::Flight::Protobuf.encode_fast { |w| encode_to(w) }
      end

      def self.from_reader(r : Arrow::Flight::Protobuf::SliceReader) : CommandStatementQuery
        query = ""
        tid : Bytes? = nil
        r.each_field do |fn, wt|
          case fn
          when 1 then query = r.read_string
          when 2 then tid = r.read_bytes
          else        r.skip(wt)
          end
        end
        new(query, tid)
      end

      def self.from_protobuf(bytes : Bytes) : CommandStatementQuery
        from_reader(Arrow::Flight::Protobuf::SliceReader.new(bytes))
      end
    end

    # Serialized Substrait plan bytes and version metadata carried by `CommandStatementSubstraitPlan`.
    struct SubstraitPlan
      getter plan : Bytes
      getter version : String

      def initialize(@plan : Bytes = Bytes.empty, @version : String = "")
      end

      def encode_to(w : Arrow::Flight::Protobuf::FastWriterRef) : Nil
        w.write_bytes_field(1, @plan)
        w.write_string_field(2, @version)
      end

      def to_protobuf : Bytes
        Arrow::Flight::Protobuf.encode_fast { |w| encode_to(w) }
      end

      def self.from_reader(r : Arrow::Flight::Protobuf::SliceReader) : SubstraitPlan
        plan = Bytes.empty
        version = ""
        r.each_field do |fn, wt|
          case fn
          when 1 then plan = r.read_bytes
          when 2 then version = r.read_string
          else        r.skip(wt)
          end
        end
        new(plan, version)
      end

      def self.from_protobuf(bytes : Bytes) : SubstraitPlan
        from_reader(Arrow::Flight::Protobuf::SliceReader.new(bytes))
      end
    end

    # Flight SQL `CommandStatementSubstraitPlan` message executing a Substrait query plan.
    struct CommandStatementSubstraitPlan
      getter plan : SubstraitPlan?
      getter transaction_id : Bytes?

      def initialize(@plan : SubstraitPlan? = nil, @transaction_id : Bytes? = nil)
      end

      def encode_to(w : Arrow::Flight::Protobuf::FastWriterRef) : Nil
        if p = @plan
          w.write_message(1) { p.encode_to(w) }
        end
        if tid = @transaction_id
          w.write_message_field(2, tid)
        end
      end

      def to_protobuf : Bytes
        Arrow::Flight::Protobuf.encode_fast { |w| encode_to(w) }
      end

      def self.from_reader(r : Arrow::Flight::Protobuf::SliceReader) : CommandStatementSubstraitPlan
        plan : SubstraitPlan? = nil
        tid : Bytes? = nil
        r.each_field do |fn, wt|
          case fn
          when 1 then plan = SubstraitPlan.from_reader(r.read_sub_reader)
          when 2 then tid = r.read_bytes
          else        r.skip(wt)
          end
        end
        new(plan, tid)
      end

      def self.from_protobuf(bytes : Bytes) : CommandStatementSubstraitPlan
        from_reader(Arrow::Flight::Protobuf::SliceReader.new(bytes))
      end
    end

    # Flight SQL `TicketStatementQuery` returned in a `FlightEndpoint` for fetching statement results via `DoGet`.
    struct TicketStatementQuery
      getter statement_handle : Bytes

      def initialize(@statement_handle : Bytes)
      end

      def encode_to(w : Arrow::Flight::Protobuf::FastWriterRef) : Nil
        w.write_bytes_field(1, @statement_handle)
      end

      def to_protobuf : Bytes
        Arrow::Flight::Protobuf.encode_fast { |w| encode_to(w) }
      end

      def self.from_reader(r : Arrow::Flight::Protobuf::SliceReader) : TicketStatementQuery
        handle = Bytes.empty
        r.each_field do |fn, wt|
          fn == 1 ? (handle = r.read_bytes) : r.skip(wt)
        end
        new(handle)
      end

      def self.from_protobuf(bytes : Bytes) : TicketStatementQuery
        from_reader(Arrow::Flight::Protobuf::SliceReader.new(bytes))
      end
    end

    # Flight SQL `CommandPreparedStatementQuery` referencing a server-side prepared statement handle.
    struct CommandPreparedStatementQuery
      getter prepared_statement_handle : Bytes

      def initialize(@prepared_statement_handle : Bytes)
      end

      def encode_to(w : Arrow::Flight::Protobuf::FastWriterRef) : Nil
        w.write_bytes_field(1, @prepared_statement_handle)
      end

      def to_protobuf : Bytes
        Arrow::Flight::Protobuf.encode_fast { |w| encode_to(w) }
      end

      def self.from_reader(r : Arrow::Flight::Protobuf::SliceReader) : CommandPreparedStatementQuery
        handle = Bytes.empty
        r.each_field do |fn, wt|
          fn == 1 ? (handle = r.read_bytes) : r.skip(wt)
        end
        new(handle)
      end

      def self.from_protobuf(bytes : Bytes) : CommandPreparedStatementQuery
        from_reader(Arrow::Flight::Protobuf::SliceReader.new(bytes))
      end
    end

    # Request payload for the `CreatePreparedStatement` Flight SQL action.
    struct ActionCreatePreparedStatementRequest
      getter query : String
      getter transaction_id : Bytes?

      def initialize(@query : String, @transaction_id : Bytes? = nil)
      end

      def encode_to(w : Arrow::Flight::Protobuf::FastWriterRef) : Nil
        w.write_string_field(1, @query)
        if tid = @transaction_id
          w.write_message_field(2, tid)
        end
      end

      def to_protobuf : Bytes
        Arrow::Flight::Protobuf.encode_fast { |w| encode_to(w) }
      end

      def self.from_reader(r : Arrow::Flight::Protobuf::SliceReader) : ActionCreatePreparedStatementRequest
        query = ""
        tid : Bytes? = nil
        r.each_field do |fn, wt|
          case fn
          when 1 then query = r.read_string
          when 2 then tid = r.read_bytes
          else        r.skip(wt)
          end
        end
        new(query, tid)
      end

      def self.from_protobuf(bytes : Bytes) : ActionCreatePreparedStatementRequest
        from_reader(Arrow::Flight::Protobuf::SliceReader.new(bytes))
      end
    end

    # Result payload returned by `CreatePreparedStatement`, containing the handle and Arrow IPC schemas.
    struct ActionCreatePreparedStatementResult
      getter prepared_statement_handle : Bytes
      getter dataset_schema : Bytes
      getter parameter_schema : Bytes

      def initialize(
        @prepared_statement_handle : Bytes,
        @dataset_schema : Bytes = Bytes.empty,
        @parameter_schema : Bytes = Bytes.empty,
      )
      end

      def encode_to(w : Arrow::Flight::Protobuf::FastWriterRef) : Nil
        w.write_bytes_field(1, @prepared_statement_handle)
        w.write_bytes_field(2, @dataset_schema)
        w.write_bytes_field(3, @parameter_schema)
      end

      def to_protobuf : Bytes
        Arrow::Flight::Protobuf.encode_fast { |w| encode_to(w) }
      end

      def self.from_reader(r : Arrow::Flight::Protobuf::SliceReader) : ActionCreatePreparedStatementResult
        handle = Bytes.empty
        ds = Bytes.empty
        ps = Bytes.empty
        r.each_field do |fn, wt|
          case fn
          when 1 then handle = r.read_bytes
          when 2 then ds = r.read_bytes
          when 3 then ps = r.read_bytes
          else        r.skip(wt)
          end
        end
        new(handle, ds, ps)
      end

      def self.from_protobuf(bytes : Bytes) : ActionCreatePreparedStatementResult
        from_reader(Arrow::Flight::Protobuf::SliceReader.new(bytes))
      end
    end

    # Request payload for the `ClosePreparedStatement` Flight SQL action.
    struct ActionClosePreparedStatementRequest
      getter prepared_statement_handle : Bytes

      def initialize(@prepared_statement_handle : Bytes)
      end

      def encode_to(w : Arrow::Flight::Protobuf::FastWriterRef) : Nil
        w.write_bytes_field(1, @prepared_statement_handle)
      end

      def to_protobuf : Bytes
        Arrow::Flight::Protobuf.encode_fast { |w| encode_to(w) }
      end

      def self.from_reader(r : Arrow::Flight::Protobuf::SliceReader) : ActionClosePreparedStatementRequest
        handle = Bytes.empty
        r.each_field do |fn, wt|
          fn == 1 ? (handle = r.read_bytes) : r.skip(wt)
        end
        new(handle)
      end

      def self.from_protobuf(bytes : Bytes) : ActionClosePreparedStatementRequest
        from_reader(Arrow::Flight::Protobuf::SliceReader.new(bytes))
      end
    end

    # Result payload returned by `DoPut` when binding parameters to a prepared statement.
    struct DoPutPreparedStatementResult
      getter prepared_statement_handle : Bytes?

      def initialize(@prepared_statement_handle : Bytes? = nil)
      end

      def encode_to(w : Arrow::Flight::Protobuf::FastWriterRef) : Nil
        if h = @prepared_statement_handle
          w.write_message_field(1, h)
        end
      end

      def to_protobuf : Bytes
        Arrow::Flight::Protobuf.encode_fast { |w| encode_to(w) }
      end

      def self.from_reader(r : Arrow::Flight::Protobuf::SliceReader) : DoPutPreparedStatementResult
        handle : Bytes? = nil
        r.each_field do |fn, wt|
          fn == 1 ? (handle = r.read_bytes) : r.skip(wt)
        end
        new(handle)
      end

      def self.from_protobuf(bytes : Bytes) : DoPutPreparedStatementResult
        from_reader(Arrow::Flight::Protobuf::SliceReader.new(bytes))
      end
    end

    # Official `arrow.flight.protocol.sql.ActionCancelQueryResult.CancelResult` enum.
    enum CancelResult : Int32
      Unspecified    = 0
      Cancelled      = 1
      Cancellable    = 2
      NotCancellable = 3
    end

    # Request payload for the `CancelQuery` / `CancelFlightInfo` Flight SQL actions.
    struct ActionCancelQueryRequest
      getter info : Bytes

      def initialize(@info : Bytes)
      end

      def encode_to(w : Arrow::Flight::Protobuf::FastWriterRef) : Nil
        w.write_bytes_field(1, @info)
      end

      def to_protobuf : Bytes
        Arrow::Flight::Protobuf.encode_fast { |w| encode_to(w) }
      end

      def self.from_reader(r : Arrow::Flight::Protobuf::SliceReader) : ActionCancelQueryRequest
        info = Bytes.empty
        r.each_field do |fn, wt|
          fn == 1 ? (info = r.read_bytes) : r.skip(wt)
        end
        new(info)
      end

      def self.from_protobuf(bytes : Bytes) : ActionCancelQueryRequest
        from_reader(Arrow::Flight::Protobuf::SliceReader.new(bytes))
      end
    end

    # Result payload returned by `CancelQuery` indicating the cancellation outcome.
    struct ActionCancelQueryResult
      getter result : CancelResult

      def initialize(@result : CancelResult = CancelResult::Unspecified)
      end

      def encode_to(w : Arrow::Flight::Protobuf::FastWriterRef) : Nil
        w.write_varint_field(1, @result.value) if @result.value != 0
      end

      def to_protobuf : Bytes
        Arrow::Flight::Protobuf.encode_fast { |w| encode_to(w) }
      end

      def self.from_reader(r : Arrow::Flight::Protobuf::SliceReader) : ActionCancelQueryResult
        code = 0_i32
        r.each_field do |fn, wt|
          fn == 1 ? (code = r.read_varint.to_i32) : r.skip(wt)
        end
        res = CancelResult.from_value?(code) || CancelResult::Unspecified
        new(res)
      end

      def self.from_protobuf(bytes : Bytes) : ActionCancelQueryResult
        from_reader(Arrow::Flight::Protobuf::SliceReader.new(bytes))
      end
    end

    # Flight SQL metadata command listing available database catalogs.
    struct CommandGetCatalogs
      def encode_to(w : Arrow::Flight::Protobuf::FastWriterRef) : Nil
      end

      def to_protobuf : Bytes
        Bytes.empty
      end

      def self.from_reader(r : Arrow::Flight::Protobuf::SliceReader) : CommandGetCatalogs
        r.each_field { |_fn, wt| r.skip(wt) }
        new
      end

      def self.from_protobuf(bytes : Bytes) : CommandGetCatalogs
        from_reader(Arrow::Flight::Protobuf::SliceReader.new(bytes))
      end
    end

    # Flight SQL metadata command listing database schemas matching optional catalog and pattern filters.
    struct CommandGetDbSchemas
      getter catalog : String?
      getter db_schema_filter_pattern : String?

      def initialize(@catalog : String? = nil, @db_schema_filter_pattern : String? = nil)
      end

      def encode_to(w : Arrow::Flight::Protobuf::FastWriterRef) : Nil
        if c = @catalog
          w.write_string_field(1, c, emit_empty: true)
        end
        if p = @db_schema_filter_pattern
          w.write_string_field(2, p, emit_empty: true)
        end
      end

      def to_protobuf : Bytes
        Arrow::Flight::Protobuf.encode_fast { |w| encode_to(w) }
      end

      def self.from_reader(r : Arrow::Flight::Protobuf::SliceReader) : CommandGetDbSchemas
        catalog : String? = nil
        pattern : String? = nil
        r.each_field do |fn, wt|
          case fn
          when 1 then catalog = r.read_string
          when 2 then pattern = r.read_string
          else        r.skip(wt)
          end
        end
        new(catalog, pattern)
      end

      def self.from_protobuf(bytes : Bytes) : CommandGetDbSchemas
        from_reader(Arrow::Flight::Protobuf::SliceReader.new(bytes))
      end
    end

    # Flight SQL metadata command listing tables matching optional catalog, schema, name, and type filters.
    struct CommandGetTables
      getter catalog : String?
      getter db_schema_filter_pattern : String?
      getter table_name_filter_pattern : String?
      getter table_types : Array(String)
      getter include_schema : Bool

      def initialize(
        @catalog : String? = nil,
        @db_schema_filter_pattern : String? = nil,
        @table_name_filter_pattern : String? = nil,
        @table_types : Array(String) = [] of String,
        @include_schema : Bool = false,
      )
      end

      def include_schema? : Bool
        @include_schema
      end

      def encode_to(w : Arrow::Flight::Protobuf::FastWriterRef) : Nil
        if c = @catalog
          w.write_string_field(1, c, emit_empty: true)
        end
        if sp = @db_schema_filter_pattern
          w.write_string_field(2, sp, emit_empty: true)
        end
        if tp = @table_name_filter_pattern
          w.write_string_field(3, tp, emit_empty: true)
        end
        @table_types.each do |tt|
          w.write_string_field(4, tt, emit_empty: true)
        end
        w.write_bool_field(5, true) if @include_schema
      end

      def to_protobuf : Bytes
        Arrow::Flight::Protobuf.encode_fast { |w| encode_to(w) }
      end

      def self.from_reader(r : Arrow::Flight::Protobuf::SliceReader) : CommandGetTables
        catalog : String? = nil
        schema_pat : String? = nil
        table_pat : String? = nil
        types = [] of String
        inc_schema = false
        r.each_field do |fn, wt|
          case fn
          when 1 then catalog = r.read_string
          when 2 then schema_pat = r.read_string
          when 3 then table_pat = r.read_string
          when 4 then types << r.read_string
          when 5 then inc_schema = r.read_bool
          else        r.skip(wt)
          end
        end
        new(catalog, schema_pat, table_pat, types, inc_schema)
      end

      def self.from_protobuf(bytes : Bytes) : CommandGetTables
        from_reader(Arrow::Flight::Protobuf::SliceReader.new(bytes))
      end
    end

    # Flight SQL metadata command listing supported table types (e.g. `"TABLE"`, `"VIEW"`).
    struct CommandGetTableTypes
      def encode_to(w : Arrow::Flight::Protobuf::FastWriterRef) : Nil
      end

      def to_protobuf : Bytes
        Bytes.empty
      end

      def self.from_reader(r : Arrow::Flight::Protobuf::SliceReader) : CommandGetTableTypes
        r.each_field { |_fn, wt| r.skip(wt) }
        new
      end

      def self.from_protobuf(bytes : Bytes) : CommandGetTableTypes
        from_reader(Arrow::Flight::Protobuf::SliceReader.new(bytes))
      end
    end

    # Flight SQL metadata command requesting server capability values for specific `SqlInfo` IDs.
    struct CommandGetSqlInfo
      getter info : Array(UInt32)

      def initialize(@info : Array(UInt32) = [] of UInt32)
      end

      def encode_to(w : Arrow::Flight::Protobuf::FastWriterRef) : Nil
        return if @info.empty?
        # Proto3 repeated uint32 uses packed length-delimited varint encoding,
        # preserving 0_u32 (SqlInfo::FLIGHT_SQL_SERVER_NAME).
        w.write_message(1) do
          @info.each { |id| w.write_varint(id.to_u64) }
        end
      end

      def to_protobuf : Bytes
        return Bytes.empty if @info.empty?
        Arrow::Flight::Protobuf.encode_fast { |w| encode_to(w) }
      end

      def self.from_reader(r : Arrow::Flight::Protobuf::SliceReader) : CommandGetSqlInfo
        ids = [] of UInt32
        r.each_field do |fn, wt|
          if fn == 1
            case wt
            when Arrow::Flight::Protobuf::WIRE_LEN
              sub = r.read_sub_reader
              while sub.remaining?
                ids << sub.read_uint32
              end
            when Arrow::Flight::Protobuf::WIRE_VARINT
              ids << r.read_uint32
            else
              r.skip(wt)
            end
          else
            r.skip(wt)
          end
        end
        new(ids)
      end

      def self.from_protobuf(bytes : Bytes) : CommandGetSqlInfo
        from_reader(Arrow::Flight::Protobuf::SliceReader.new(bytes))
      end
    end

    # Canonical Arrow `Schema` definitions for Flight SQL metadata result streams.
    module FlightSqlSchemas
      extend self

      GET_CATALOGS = Arrow::Schema.new([
        Arrow::Field.new("catalog_name", Arrow::DataType.utf8_view, nullable: false),
      ])

      GET_DB_SCHEMAS = Arrow::Schema.new([
        Arrow::Field.new("catalog_name", Arrow::DataType.utf8_view, nullable: true),
        Arrow::Field.new("db_schema_name", Arrow::DataType.utf8_view, nullable: false),
      ])

      GET_TABLES_NO_SCHEMA = Arrow::Schema.new([
        Arrow::Field.new("catalog_name", Arrow::DataType.utf8_view, nullable: true),
        Arrow::Field.new("db_schema_name", Arrow::DataType.utf8_view, nullable: true),
        Arrow::Field.new("table_name", Arrow::DataType.utf8_view, nullable: false),
        Arrow::Field.new("table_type", Arrow::DataType.utf8_view, nullable: false),
      ])

      GET_TABLES_WITH_SCHEMA = Arrow::Schema.new([
        Arrow::Field.new("catalog_name", Arrow::DataType.utf8_view, nullable: true),
        Arrow::Field.new("db_schema_name", Arrow::DataType.utf8_view, nullable: true),
        Arrow::Field.new("table_name", Arrow::DataType.utf8_view, nullable: false),
        Arrow::Field.new("table_type", Arrow::DataType.utf8_view, nullable: false),
        Arrow::Field.new("table_schema", Arrow::DataType.binary_view, nullable: false),
      ])

      GET_TABLE_TYPES = Arrow::Schema.new([
        Arrow::Field.new("table_type", Arrow::DataType.utf8_view, nullable: false),
      ])

      GET_SQL_INFO = Arrow::Schema.new([
        Arrow::Field.new("info_name", Arrow::DataType.uint32, nullable: false),
        Arrow::Field.new("value", Arrow::DataType.utf8_view, nullable: false),
      ])

      def get_catalogs : Arrow::Schema
        GET_CATALOGS
      end

      def get_db_schemas : Arrow::Schema
        GET_DB_SCHEMAS
      end

      def get_tables(include_schema : Bool = false) : Arrow::Schema
        include_schema ? GET_TABLES_WITH_SCHEMA : GET_TABLES_NO_SCHEMA
      end

      def get_table_types : Arrow::Schema
        GET_TABLE_TYPES
      end

      def get_sql_info : Arrow::Schema
        GET_SQL_INFO
      end
    end
  end
end
