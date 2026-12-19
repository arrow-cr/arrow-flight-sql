require "querious-flight"

module Querious
  module Flight
    # ------------------------------------------------------------------
    # Official Apache Arrow Flight SQL Type URLs, Actions, & SqlInfo IDs
    # ------------------------------------------------------------------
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

    # ------------------------------------------------------------------
    # `google.protobuf.Any` Envelope (field 1: type_url, field 2: value)
    # ------------------------------------------------------------------
    struct ProtobufAny
      getter type_url : String
      getter value : Bytes

      def initialize(@type_url : String, @value : Bytes = Bytes.empty)
      end

      def to_protobuf : Bytes
        w = Protobuf::Writer.new
        w.write_string_field(1, @type_url)
        w.write_bytes_field(2, @value)
        w.to_slice
      end

      def self.from_protobuf(bytes : Bytes) : ProtobufAny
        type_url = ""
        value = Bytes.empty
        r = Protobuf::Reader.new(bytes)
        r.each_field do |fn, wt|
          case fn
          when 1 then type_url = r.read_string
          when 2 then value = r.read_bytes
          else        r.skip(wt)
          end
        end
        new(type_url, value)
      end

      # Packs a serialized Protobuf message into a `google.protobuf.Any` wire envelope.
      def self.pack(type_url : String, msg_bytes : Bytes) : Bytes
        new(type_url, msg_bytes).to_protobuf
      end

      # Unpacks a serialized `google.protobuf.Any` wire envelope.
      def self.unpack(bytes : Bytes) : ProtobufAny
        any = from_protobuf(bytes)
        raise Error.new("Invalid google.protobuf.Any payload: missing type_url") if any.type_url.empty?
        any
      end

      # Attempts to unpack a `google.protobuf.Any` envelope, returning `nil` if
      # `bytes` is not a valid `Any` message (e.g., raw SQL or legacy Flight tickets).
      def self.unpack?(bytes : Bytes) : ProtobufAny?
        return nil if bytes.empty?
        type_url = ""
        value = Bytes.empty
        saw_type_url = false
        r = Protobuf::Reader.new(bytes)
        r.each_field do |fn, wt|
          case fn
          when 1
            return nil unless wt == Protobuf::WIRE_LEN
            type_url = r.read_string
            saw_type_url = true
          when 2
            return nil unless wt == Protobuf::WIRE_LEN
            value = r.read_bytes
          else
            return nil
          end
        end
        return nil unless saw_type_url && type_url.starts_with?("type.googleapis.com/")
        new(type_url, value)
      rescue
        nil
      end

      # Fast zero-allocation check matching a `google.protobuf.Any` envelope whose
      # `type_url` equals `expected_type_url_bytes`, returning its raw `value` slice.
      def self.unpack_matching_bytes?(bytes : Bytes, expected_type_url : Bytes) : Bytes?
        return nil if bytes.empty?
        matched = false
        value = Bytes.empty
        r = Protobuf::Reader.new(bytes)
        r.each_field do |fn, wt|
          case fn
          when 1
            return nil unless wt == Protobuf::WIRE_LEN
            url_bytes = r.read_bytes
            return nil unless url_bytes == expected_type_url
            matched = true
          when 2
            return nil unless wt == Protobuf::WIRE_LEN
            value = r.read_bytes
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
    end

    # ------------------------------------------------------------------
    # Official `arrow.flight.protocol.sql.*` Wire Messages
    # ------------------------------------------------------------------

    struct CommandStatementQuery
      getter query : String
      getter transaction_id : Bytes?

      def initialize(@query : String, @transaction_id : Bytes? = nil)
      end

      def to_protobuf : Bytes
        w = Protobuf::Writer.new
        w.write_string_field(1, @query)
        if tid = @transaction_id
          w.write_message_field(2, tid)
        end
        w.to_slice
      end

      def self.from_protobuf(bytes : Bytes) : CommandStatementQuery
        query = ""
        tid : Bytes? = nil
        r = Protobuf::Reader.new(bytes)
        r.each_field do |fn, wt|
          case fn
          when 1 then query = r.read_string
          when 2 then tid = r.read_bytes
          else        r.skip(wt)
          end
        end
        new(query, tid)
      end
    end

    struct SubstraitPlan
      getter plan : Bytes
      getter version : String

      def initialize(@plan : Bytes = Bytes.empty, @version : String = "")
      end

      def to_protobuf : Bytes
        w = Protobuf::Writer.new
        w.write_bytes_field(1, @plan)
        w.write_string_field(2, @version)
        w.to_slice
      end

      def self.from_protobuf(bytes : Bytes) : SubstraitPlan
        plan = Bytes.empty
        version = ""
        r = Protobuf::Reader.new(bytes)
        r.each_field do |fn, wt|
          case fn
          when 1 then plan = r.read_bytes
          when 2 then version = r.read_string
          else        r.skip(wt)
          end
        end
        new(plan, version)
      end
    end

    struct CommandStatementSubstraitPlan
      getter plan : SubstraitPlan?
      getter transaction_id : Bytes?

      def initialize(@plan : SubstraitPlan? = nil, @transaction_id : Bytes? = nil)
      end

      def to_protobuf : Bytes
        w = Protobuf::Writer.new
        if p = @plan
          w.write_message_field(1, p.to_protobuf)
        end
        if tid = @transaction_id
          w.write_message_field(2, tid)
        end
        w.to_slice
      end

      def self.from_protobuf(bytes : Bytes) : CommandStatementSubstraitPlan
        plan : SubstraitPlan? = nil
        tid : Bytes? = nil
        r = Protobuf::Reader.new(bytes)
        r.each_field do |fn, wt|
          case fn
          when 1 then plan = SubstraitPlan.from_protobuf(r.read_bytes)
          when 2 then tid = r.read_bytes
          else        r.skip(wt)
          end
        end
        new(plan, tid)
      end
    end

    struct TicketStatementQuery
      getter statement_handle : Bytes

      def initialize(@statement_handle : Bytes)
      end

      def to_protobuf : Bytes
        w = Protobuf::Writer.new
        w.write_bytes_field(1, @statement_handle)
        w.to_slice
      end

      def self.from_protobuf(bytes : Bytes) : TicketStatementQuery
        handle = Bytes.empty
        r = Protobuf::Reader.new(bytes)
        r.each_field do |fn, wt|
          fn == 1 ? (handle = r.read_bytes) : r.skip(wt)
        end
        new(handle)
      end
    end

    struct CommandPreparedStatementQuery
      getter prepared_statement_handle : Bytes

      def initialize(@prepared_statement_handle : Bytes)
      end

      def to_protobuf : Bytes
        w = Protobuf::Writer.new
        w.write_bytes_field(1, @prepared_statement_handle)
        w.to_slice
      end

      def self.from_protobuf(bytes : Bytes) : CommandPreparedStatementQuery
        handle = Bytes.empty
        r = Protobuf::Reader.new(bytes)
        r.each_field do |fn, wt|
          fn == 1 ? (handle = r.read_bytes) : r.skip(wt)
        end
        new(handle)
      end
    end

    struct ActionCreatePreparedStatementRequest
      getter query : String
      getter transaction_id : Bytes?

      def initialize(@query : String, @transaction_id : Bytes? = nil)
      end

      def to_protobuf : Bytes
        w = Protobuf::Writer.new
        w.write_string_field(1, @query)
        if tid = @transaction_id
          w.write_message_field(2, tid)
        end
        w.to_slice
      end

      def self.from_protobuf(bytes : Bytes) : ActionCreatePreparedStatementRequest
        query = ""
        tid : Bytes? = nil
        r = Protobuf::Reader.new(bytes)
        r.each_field do |fn, wt|
          case fn
          when 1 then query = r.read_string
          when 2 then tid = r.read_bytes
          else        r.skip(wt)
          end
        end
        new(query, tid)
      end
    end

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

      def to_protobuf : Bytes
        w = Protobuf::Writer.new
        w.write_bytes_field(1, @prepared_statement_handle)
        w.write_bytes_field(2, @dataset_schema)
        w.write_bytes_field(3, @parameter_schema)
        w.to_slice
      end

      def self.from_protobuf(bytes : Bytes) : ActionCreatePreparedStatementResult
        handle = Bytes.empty
        ds = Bytes.empty
        ps = Bytes.empty
        r = Protobuf::Reader.new(bytes)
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
    end

    struct ActionClosePreparedStatementRequest
      getter prepared_statement_handle : Bytes

      def initialize(@prepared_statement_handle : Bytes)
      end

      def to_protobuf : Bytes
        w = Protobuf::Writer.new
        w.write_bytes_field(1, @prepared_statement_handle)
        w.to_slice
      end

      def self.from_protobuf(bytes : Bytes) : ActionClosePreparedStatementRequest
        handle = Bytes.empty
        r = Protobuf::Reader.new(bytes)
        r.each_field do |fn, wt|
          fn == 1 ? (handle = r.read_bytes) : r.skip(wt)
        end
        new(handle)
      end
    end

    struct DoPutPreparedStatementResult
      getter prepared_statement_handle : Bytes?

      def initialize(@prepared_statement_handle : Bytes? = nil)
      end

      def to_protobuf : Bytes
        w = Protobuf::Writer.new
        if h = @prepared_statement_handle
          w.write_message_field(1, h)
        end
        w.to_slice
      end

      def self.from_protobuf(bytes : Bytes) : DoPutPreparedStatementResult
        handle : Bytes? = nil
        r = Protobuf::Reader.new(bytes)
        r.each_field do |fn, wt|
          fn == 1 ? (handle = r.read_bytes) : r.skip(wt)
        end
        new(handle)
      end
    end

    # Official `arrow.flight.protocol.sql.ActionCancelQueryResult.CancelResult` enum.
    enum CancelResult : Int32
      Unspecified    = 0
      Cancelled      = 1
      Cancellable    = 2
      NotCancellable = 3
    end

    struct ActionCancelQueryRequest
      getter info : Bytes

      def initialize(@info : Bytes)
      end

      def to_protobuf : Bytes
        w = Protobuf::Writer.new
        w.write_bytes_field(1, @info)
        w.to_slice
      end

      def self.from_protobuf(bytes : Bytes) : ActionCancelQueryRequest
        info = Bytes.empty
        r = Protobuf::Reader.new(bytes)
        r.each_field do |fn, wt|
          fn == 1 ? (info = r.read_bytes) : r.skip(wt)
        end
        new(info)
      end
    end

    struct ActionCancelQueryResult
      getter result : CancelResult

      def initialize(@result : CancelResult = CancelResult::Unspecified)
      end

      def to_protobuf : Bytes
        w = Protobuf::Writer.new
        w.write_varint_field(1, @result.value) if @result.value != 0
        w.to_slice
      end

      def self.from_protobuf(bytes : Bytes) : ActionCancelQueryResult
        code = 0_i32
        r = Protobuf::Reader.new(bytes)
        r.each_field do |fn, wt|
          fn == 1 ? (code = r.read_varint.to_i32) : r.skip(wt)
        end
        res = CancelResult.from_value?(code) || CancelResult::Unspecified
        new(res)
      end
    end

    struct CommandGetCatalogs
      def to_protobuf : Bytes
        Bytes.empty
      end

      def self.from_protobuf(bytes : Bytes) : CommandGetCatalogs
        r = Protobuf::Reader.new(bytes)
        r.each_field { |_fn, wt| r.skip(wt) }
        new
      end
    end

    struct CommandGetDbSchemas
      getter catalog : String?
      getter db_schema_filter_pattern : String?

      def initialize(@catalog : String? = nil, @db_schema_filter_pattern : String? = nil)
      end

      def to_protobuf : Bytes
        w = Protobuf::Writer.new
        if c = @catalog
          w.write_message_field(1, c.to_slice)
        end
        if p = @db_schema_filter_pattern
          w.write_message_field(2, p.to_slice)
        end
        w.to_slice
      end

      def self.from_protobuf(bytes : Bytes) : CommandGetDbSchemas
        catalog : String? = nil
        pattern : String? = nil
        r = Protobuf::Reader.new(bytes)
        r.each_field do |fn, wt|
          case fn
          when 1 then catalog = r.read_string
          when 2 then pattern = r.read_string
          else        r.skip(wt)
          end
        end
        new(catalog, pattern)
      end
    end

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

      def to_protobuf : Bytes
        w = Protobuf::Writer.new
        if c = @catalog
          w.write_message_field(1, c.to_slice)
        end
        if sp = @db_schema_filter_pattern
          w.write_message_field(2, sp.to_slice)
        end
        if tp = @table_name_filter_pattern
          w.write_message_field(3, tp.to_slice)
        end
        @table_types.each do |tt|
          w.write_message_field(4, tt.to_slice)
        end
        w.write_varint_field(5, 1_i32) if @include_schema
        w.to_slice
      end

      def self.from_protobuf(bytes : Bytes) : CommandGetTables
        catalog : String? = nil
        schema_pat : String? = nil
        table_pat : String? = nil
        types = [] of String
        inc_schema = false
        r = Protobuf::Reader.new(bytes)
        r.each_field do |fn, wt|
          case fn
          when 1 then catalog = r.read_string
          when 2 then schema_pat = r.read_string
          when 3 then table_pat = r.read_string
          when 4 then types << r.read_string
          when 5 then inc_schema = (r.read_varint != 0_u64)
          else        r.skip(wt)
          end
        end
        new(catalog, schema_pat, table_pat, types, inc_schema)
      end
    end

    struct CommandGetTableTypes
      def to_protobuf : Bytes
        Bytes.empty
      end

      def self.from_protobuf(bytes : Bytes) : CommandGetTableTypes
        r = Protobuf::Reader.new(bytes)
        r.each_field { |_fn, wt| r.skip(wt) }
        new
      end
    end

    struct CommandGetSqlInfo
      getter info : Array(UInt32)

      def initialize(@info : Array(UInt32) = [] of UInt32)
      end

      def to_protobuf : Bytes
        return Bytes.empty if @info.empty?
        # Proto3 repeated uint32 uses packed length-delimited varint encoding,
        # preserving 0_u32 (SqlInfo::FLIGHT_SQL_SERVER_NAME).
        packed = IO::Memory.new
        @info.each do |id|
          v = id.to_u64
          loop do
            b = (v & 0x7F_u64).to_u8
            v >>= 7
            if v != 0_u64
              packed.write_byte(b | 0x80_u8)
            else
              packed.write_byte(b)
              break
            end
          end
        end
        w = Protobuf::Writer.new
        w.write_bytes_field(1, packed.to_slice)
        w.to_slice
      end

      def self.from_protobuf(bytes : Bytes) : CommandGetSqlInfo
        ids = [] of UInt32
        r = Protobuf::Reader.new(bytes)
        r.each_field do |fn, wt|
          if fn == 1
            case wt
            when Protobuf::WIRE_LEN
              sub = r.read_bytes
              io = IO::Memory.new(sub, writable: false)
              while io.pos < sub.size
                val = 0_u64
                shift = 0
                loop do
                  b = io.read_byte || raise Error.new("Unexpected EOF in packed uint32 varint")
                  val |= ((b.to_u64 & 0x7F_u64) << shift)
                  break if (b & 0x80_u8) == 0_u8
                  shift += 7
                  raise Error.new("Packed uint32 varint overflow") if shift > 63
                end
                ids << val.to_u32
              end
            when Protobuf::WIRE_VARINT
              ids << r.read_varint.to_u32
            else
              r.skip(wt)
            end
          else
            r.skip(wt)
          end
        end
        new(ids)
      end
    end

    # ------------------------------------------------------------------
    # Arrow Flight SQL Metadata Schemas
    # ------------------------------------------------------------------
    module FlightSqlSchemas
      extend self

      def get_catalogs : Columnar::Schema
        Columnar::Schema.new([
          Columnar::Field.new("catalog_name", Columnar::DataType.utf8_view, nullable: false),
        ])
      end

      def get_db_schemas : Columnar::Schema
        Columnar::Schema.new([
          Columnar::Field.new("catalog_name", Columnar::DataType.utf8_view, nullable: true),
          Columnar::Field.new("db_schema_name", Columnar::DataType.utf8_view, nullable: false),
        ])
      end

      def get_tables(include_schema : Bool = false) : Columnar::Schema
        fields = [
          Columnar::Field.new("catalog_name", Columnar::DataType.utf8_view, nullable: true),
          Columnar::Field.new("db_schema_name", Columnar::DataType.utf8_view, nullable: true),
          Columnar::Field.new("table_name", Columnar::DataType.utf8_view, nullable: false),
          Columnar::Field.new("table_type", Columnar::DataType.utf8_view, nullable: false),
        ]
        if include_schema
          fields << Columnar::Field.new("table_schema", Columnar::DataType.binary_view, nullable: false)
        end
        Columnar::Schema.new(fields)
      end

      def get_table_types : Columnar::Schema
        Columnar::Schema.new([
          Columnar::Field.new("table_type", Columnar::DataType.utf8_view, nullable: false),
        ])
      end

      def get_sql_info : Columnar::Schema
        Columnar::Schema.new([
          Columnar::Field.new("info_name", Columnar::DataType.uint32, nullable: false),
          Columnar::Field.new("value", Columnar::DataType.utf8_view, nullable: false),
        ])
      end
    end

    # ------------------------------------------------------------------
    # Arrow Flight SQL Server Service (`Querious::Flight::FlightSqlService`)
    # ------------------------------------------------------------------
    # Implements the official Apache Arrow Flight SQL protocol on top of
    # `Querious::Flight::FlightService` and `Querious::Session`:
    #
    # - `GetFlightInfo`: Ad-hoc SQL (`CommandStatementQuery`), prepared
    #   statements (`CommandPreparedStatementQuery`), and catalog/metadata
    #   discovery (`CommandGetCatalogs`, `CommandGetDbSchemas`,
    #   `CommandGetTables`, `CommandGetTableTypes`, `CommandGetSqlInfo`), plus
    #   graceful fallback for standard Flight `PATH` / raw SQL descriptors.
    # - `DoGet`: Streams `RecordBatch`es for statement tickets, prepared
    #   statement handles, and dynamically-allocated metadata batches (zero
    #   statically retained off-GC memory).
    # - `DoAction`: Thread-safe `CreatePreparedStatement` and
    #   `ClosePreparedStatement` lifecycle management.
    class FlightSqlService
      include FlightService
      include FastInlineDoGetService

      DEFAULT_PREPARED_TTL            = 15.minutes
      DEFAULT_MAX_PREPARED_STATEMENTS = 1024
      private PREPARED_TYPE_URL_BYTES         = TYPE_URL_COMMAND_PREPARED_STATEMENT_QUERY.to_slice

      private class PreparedEntry
        getter handle_id : Int64
        getter handle_str : String
        getter sql : String
        property plan : LogicalPlan?
        property phys_plan : ExecutionPlan?
        property? bounded_phys : Bool
        property schema : Columnar::Schema
        property encoded_schema : Bytes
        property encoded_schema_header : Bytes
        getter param_count : Int32
        property last_accessed : Time::Instant
        property bound_params : Columnar::RecordBatch?
        property prev : PreparedEntry? = nil
        property next : PreparedEntry? = nil

        def initialize(
          @handle_id : Int64,
          @handle_str : String,
          @sql : String,
          @plan : LogicalPlan?,
          @phys_plan : ExecutionPlan?,
          @schema : Columnar::Schema,
          @param_count : Int32 = 0,
          @last_accessed : Time::Instant = Time.instant,
          @bound_params : Columnar::RecordBatch? = nil,
          encoded_schema : Bytes? = nil,
          encoded_schema_header : Bytes? = nil,
        )
          @bounded_phys = !@phys_plan.nil? && @phys_plan.not_nil!.boundedness.bounded?
          @encoded_schema = encoded_schema || WireCodec.encode_schema(@schema)
          @encoded_schema_header = encoded_schema_header || WireCodec.encode_flight_schema_header(@schema)
        end

        def bind(batch : Columnar::RecordBatch?) : Nil
          if old = @bound_params
            old.release
          end
          @bound_params = batch
          @last_accessed = Time.instant
        end

        def update_plan(new_plan : LogicalPlan, new_phys : ExecutionPlan) : Nil
          @plan = new_plan
          @phys_plan = new_phys
          @bounded_phys = new_phys.boundedness.bounded?
          @schema = new_plan.schema
          @encoded_schema = WireCodec.encode_schema(@schema)
          @encoded_schema_header = WireCodec.encode_flight_schema_header(@schema)
        end

        def release : Nil
          if b = @bound_params
            @bound_params = nil
            b.release
          end
        end
      end

      getter session : Session
      getter location_uri : String
      getter server_name : String
      getter server_version : String
      getter prepared_ttl : Time::Span
      getter max_prepared_statements : Int32

      @mutex = Mutex.new
      @prepared = {} of String => PreparedEntry
      @prepared_by_id = {} of Int64 => PreparedEntry
      @prep_head : PreparedEntry? = nil
      @prep_tail : PreparedEntry? = nil
      @pending_adhoc = {} of String => {LogicalPlan, Bytes}
      @next_handle_id = Atomic(Int64).new(0_i64)
      @extra_catalogs = [] of String
      @ingested_tables = [] of MemoryTable
      @actions = {} of String => Proc(Bytes, Array(ActionResult))
      @active_queries = {} of String => Array(CancellationToken)

      def initialize(
        @session : Session,
        @location_uri : String = "grpc://127.0.0.1:8815",
        @server_name : String = "Querious",
        @server_version : String = Querious::VERSION,
        extra_catalogs : Array(String) = [] of String,
        @prepared_ttl : Time::Span = DEFAULT_PREPARED_TTL,
        @max_prepared_statements : Int32 = DEFAULT_MAX_PREPARED_STATEMENTS,
      )
        @extra_catalogs = extra_catalogs.dup
      end

      def prepared_statement_count : Int32
        evicted, count = @mutex.synchronize do
          ev = evict_expired_locked
          {ev, @prepared.size}
        end
        evicted.each(&.release)
        count
      end

      def evict_expired_prepared_statements : Int32
        evicted = @mutex.synchronize { evict_expired_locked }
        evicted.each(&.release)
        evicted.size
      end

      def active_query_count : Int32
        @mutex.synchronize { @active_queries.values.sum(&.size) }
      end

      def register_action(type : String, &block : Bytes -> Array(ActionResult)) : Nil
        @mutex.synchronize { @actions[type] = block }
      end

      def register_catalog_name(name : String) : Nil
        @mutex.synchronize do
          @extra_catalogs << name unless @extra_catalogs.includes?(name)
        end
      end

      def get_flight_info(descriptor : FlightDescriptor) : FlightInfo
        case descriptor.type
        when .cmd?
          if any = ProtobufAny.unpack?(descriptor.cmd)
            if any.type_url.starts_with?(FLIGHT_SQL_TYPE_URL_PREFIX)
              return flight_sql_get_flight_info(descriptor, any)
            end
          end

          # Graceful fallback for legacy/raw SQL CMD descriptors
          raw_sql = String.new(descriptor.cmd)
          plan = @session.sql(raw_sql).build
          schema_bytes = WireCodec.encode_schema(plan.schema)
          ep = FlightEndpoint.new(Ticket.new("sql:#{raw_sql}".to_slice), [Location.new(@location_uri)])
          FlightInfo.new(schema_bytes, descriptor, [ep])
        when .path?
          # Graceful fallback for standard Flight PATH descriptors
          table_name = descriptor.path.join(".")
          plan = @session.table(table_name).build
          schema_bytes = WireCodec.encode_schema(plan.schema)
          ep = FlightEndpoint.new(Ticket.new("table:#{table_name}".to_slice), [Location.new(@location_uri)])
          FlightInfo.new(schema_bytes, descriptor, [ep])
        else
          raise Error.new("FlightDescriptor must specify CMD or PATH")
        end
      end

      def list_flights(criteria : Criteria) : Array(FlightInfo)
        default_sch = @session.default_catalog.schema?(@session.default_schema_name)
        return [] of FlightInfo unless default_sch

        default_sch.table_names.sort!.map do |tname|
          get_flight_info(FlightDescriptor.for_path([tname]))
        end
      end

      def do_get(ticket : Ticket) : RecordBatchStream
        raw_bytes = ticket.ticket
        # Fast zero-String-allocation path for prepared statement queries
        if val_bytes = ProtobufAny.unpack_matching_bytes?(raw_bytes, PREPARED_TYPE_URL_BYTES)
          cmd = CommandPreparedStatementQuery.from_protobuf(val_bytes)
          return execute_prepared_do_get(cmd.prepared_statement_handle, raw_bytes)
        end

        if any = ProtobufAny.unpack?(raw_bytes)
          if any.type_url.starts_with?(FLIGHT_SQL_TYPE_URL_PREFIX)
            return flight_sql_do_get(any, raw_bytes)
          end
        end

        ticket_key = raw_bytes.hexstring
        # Graceful fallback for regular Flight tickets
        raw = String.new(raw_bytes)
        plan = if raw.starts_with?("sql:")
                 @session.sql(raw.lchop("sql:"))
               elsif raw.starts_with?("table:")
                 @session.table(raw.lchop("table:"))
               else
                 @session.sql(raw)
               end
        execute_tracked_query(ticket_key, plan.build)
      end

      # Returns `true` when `ticket_proto` targets a cached, bounded prepared statement
      # that can execute inline without spawning a new worker fiber.
      def fast_inline_bounded_ticket?(ticket_proto : Bytes) : Bool
        ticket = Ticket.from_proto(ticket_proto)
        val_bytes = ProtobufAny.unpack_matching_bytes?(ticket.ticket, PREPARED_TYPE_URL_BYTES)
        return false unless val_bytes
        cmd = CommandPreparedStatementQuery.from_protobuf(val_bytes)
        handle = cmd.prepared_statement_handle
        if id = parse_qps_handle_id(handle)
          @mutex.synchronize do
            entry = @prepared_by_id[id]?
            !entry.nil? && entry.bounded_phys?
          end
        else
          handle_str = String.new(handle)
          @mutex.synchronize do
            entry = @prepared[handle_str]?
            !entry.nil? && entry.bounded_phys?
          end
        end
      rescue
        false
      end

      def do_put(
        descriptor : FlightDescriptor,
        schema : Columnar::Schema,
        batches : Array(Columnar::RecordBatch),
      ) : PutResult
        if descriptor.type.cmd?
          if any = ProtobufAny.unpack?(descriptor.cmd)
            if any.type_url == TYPE_URL_COMMAND_PREPARED_STATEMENT_QUERY
              cmd = CommandPreparedStatementQuery.from_protobuf(any.value)
              param_batch : Columnar::RecordBatch? = nil
              batches.each do |b|
                if param_batch.nil? && b.row_count > 0
                  param_batch = b
                else
                  b.release
                end
              end

              begin
                entry = lookup_prepared!(cmd.prepared_statement_handle)
                if pb = param_batch
                  effective_sql = substitute_parameters(entry.sql, pb)
                  new_plan = @session.sql(effective_sql).build
                  new_phys = build_executable_physical_plan(new_plan)
                  @mutex.synchronize do
                    entry.bind(pb)
                    entry.update_plan(new_plan, new_phys)
                  end
                  param_batch = nil # ownership transferred to entry
                end
              ensure
                param_batch.try(&.release)
              end

              res = DoPutPreparedStatementResult.new(cmd.prepared_statement_handle)
              return PutResult.new(res.to_protobuf)
            end
          end
        end

        table_name = descriptor.path.empty? ? "flight_put" : descriptor.path.join(".")
        total_rows = batches.sum(&.row_count).to_i64
        tbl = @session.register_batches(table_name, schema, batches)
        @mutex.synchronize { @ingested_tables << tbl }
        PutResult.new("rows=#{total_rows}".to_slice)
      end

      def do_action(action : Action) : Array(ActionResult)
        if custom = @mutex.synchronize { @actions[action.type]? }
          return custom.call(action.body)
        end

        case action.type
        when ACTION_CREATE_PREPARED_STATEMENT
          any = ProtobufAny.unpack(action.body)
          unless any.type_url == TYPE_URL_ACTION_CREATE_PREPARED_STATEMENT_REQ
            raise Error.new("Expected #{TYPE_URL_ACTION_CREATE_PREPARED_STATEMENT_REQ}, got #{any.type_url.inspect}")
          end
          req = ActionCreatePreparedStatementRequest.from_protobuf(any.value)
          param_count = count_sql_placeholders(req.query)

          plan : LogicalPlan? = nil
          phys_plan : ExecutionPlan? = nil
          ds_schema : Columnar::Schema
          param_schema_bytes = Bytes.empty

          if param_count == 0
            p = @session.sql(req.query).build
            plan = p
            phys_plan = build_executable_physical_plan(p)
            ds_schema = p.schema
          else
            # Build parameter schema ($1..$N) and try planning with NULL placeholders to infer dataset_schema
            p_fields = Array(Columnar::Field).new(param_count) do |i|
              Columnar::Field.new("$#{i + 1}", Columnar::DataType.utf8_view, nullable: true)
            end
            param_schema_bytes = WireCodec.encode_schema(Columnar::Schema.new(p_fields))

            ds_schema = begin
              probe_sql = substitute_placeholder_literals(req.query, Array(String).new(param_count, "NULL"))
              @session.sql(probe_sql).build.schema
            rescue
              Columnar::Schema.new([] of Columnar::Field)
            end
          end

          handle_id = @next_handle_id.add(1)
          handle_str = "qps-#{handle_id}"
          handle_bytes = handle_str.to_slice.dup
          entry = PreparedEntry.new(handle_id, handle_str, req.query, plan, phys_plan, ds_schema, param_count)

          evicted = [] of PreparedEntry
          @mutex.synchronize do
            evicted.concat(evict_expired_locked)
            while @max_prepared_statements > 0 && @prepared.size >= @max_prepared_statements
              if oldest = @prep_head
                unlink_prepared_locked(oldest)
                @prepared.delete(oldest.handle_str)
                @prepared_by_id.delete(oldest.handle_id)
                evicted << oldest
              else
                break
              end
            end
            @prepared[handle_str] = entry
            @prepared_by_id[handle_id] = entry
            append_prepared_tail_locked(entry)
          end
          evicted.each(&.release)

          res = ActionCreatePreparedStatementResult.new(
            prepared_statement_handle: handle_bytes,
            dataset_schema: entry.encoded_schema,
            parameter_schema: param_schema_bytes
          )
          packed = ProtobufAny.pack(TYPE_URL_ACTION_CREATE_PREPARED_STATEMENT_RES, res.to_protobuf)
          [ActionResult.new(packed)]
        when ACTION_CLOSE_PREPARED_STATEMENT
          any = ProtobufAny.unpack(action.body)
          unless any.type_url == TYPE_URL_ACTION_CLOSE_PREPARED_STATEMENT_REQ
            raise Error.new("Expected #{TYPE_URL_ACTION_CLOSE_PREPARED_STATEMENT_REQ}, got #{any.type_url.inspect}")
          end
          req = ActionClosePreparedStatementRequest.from_protobuf(any.value)
          handle_str = String.new(req.prepared_statement_handle)
          removed = @mutex.synchronize do
            if e = @prepared.delete(handle_str)
              @prepared_by_id.delete(e.handle_id)
              unlink_prepared_locked(e)
              e
            else
              nil
            end
          end
          removed.try(&.release)
          [] of ActionResult
        when ACTION_CANCEL_QUERY
          cancel_res = handle_cancel_query(action.body, wrapped_any: true)
          packed = ProtobufAny.pack(TYPE_URL_ACTION_CANCEL_QUERY_RES, cancel_res.to_protobuf)
          [ActionResult.new(packed)]
        when ACTION_CANCEL_FLIGHT_INFO
          cancel_res = handle_cancel_query(action.body, wrapped_any: false)
          [ActionResult.new(cancel_res.to_protobuf)]
        when "health"
          [ActionResult.new("ok".to_slice)]
        else
          raise UnsupportedError.new("Unknown Flight SQL action: #{action.type.inspect}")
        end
      end

      # Releases all `MemoryTable`s ingested via `DoPut` and all prepared statement bound batches.
      def release_ingested : Nil
        entries = [] of PreparedEntry
        @mutex.synchronize do
          @ingested_tables.each(&.release)
          @ingested_tables.clear
          @prepared.each_value { |e| entries << e }
          @prepared.clear
          @prepared_by_id.clear
          @prep_head = nil
          @prep_tail = nil
          @pending_adhoc.clear
        end
        entries.each(&.release)
      end

      private def handle_cancel_query(body : Bytes, wrapped_any : Bool = true) : ActionCancelQueryResult
        info_bytes = if wrapped_any && (any = ProtobufAny.unpack?(body))
                       if any.type_url == TYPE_URL_ACTION_CANCEL_QUERY_REQ
                         ActionCancelQueryRequest.from_protobuf(any.value).info
                       else
                         any.value
                       end
                     else
                       ActionCancelQueryRequest.from_protobuf(body).info
                     end

        keys = [] of String
        begin
          fi = FlightInfo.from_proto(info_bytes)
          fi.endpoints.each do |ep|
            keys << ep.ticket.ticket.hexstring
          end
        rescue
          # Allow raw ticket bytes fallback
          keys << info_bytes.hexstring unless info_bytes.empty?
        end

        cancelled_any = false
        tokens = [] of CancellationToken
        @mutex.synchronize do
          keys.each do |k|
            if list = @active_queries[k]?
              tokens.concat(list)
            end
          end
        end

        tokens.each do |tok|
          tok.cancel("Cancelled via Flight SQL CancelQuery")
          cancelled_any = true
        end

        ActionCancelQueryResult.new(cancelled_any ? CancelResult::Cancelled : CancelResult::NotCancellable)
      end

      private def build_executable_physical_plan(plan : LogicalPlan) : ExecutionPlan
        phys = @session.create_physical_plan(plan)
        if phys.output_partitions > 1
          phys = Physical::CoalescePartitionsExec.new(phys)
        end
        phys
      end

      private def execute_tracked_physical(
        ticket_key : String,
        phys : ExecutionPlan,
        cached_schema_header : Bytes? = nil,
      ) : RecordBatchStream
        token = CancellationToken.new
        req_cancel = RequestContext.current.try(&.cancellation)
        @mutex.synchronize do
          (@active_queries[ticket_key] ||= [] of CancellationToken) << token
        end

        begin
          cfg_snap = @session.config
          env = @session.runtime_env
          ctx = TaskContext.new(
            env,
            token,
            max_groups: cfg_snap.max_groups,
            query_timeout: cfg_snap.query_timeout,
            disk_manager: env.disk_manager,
            spill_memory_budget: cfg_snap.spill_memory_budget || env.spill_memory_budget,
            scan_bytes_limit: cfg_snap.scan_bytes_limit,
            memory_limit_bytes: cfg_snap.memory_limit_bytes,
          )
          inner = phys.execute(0, ctx)
          TrackedQueryStream.new(
            inner,
            token,
            req_cancel,
            -> { unregister_active_query(ticket_key, token) },
            cached_schema_header,
            phys.boundedness.bounded?,
          )
        rescue ex
          unregister_active_query(ticket_key, token)
          raise ex
        end
      end

      private def execute_tracked_query(
        ticket_key : String,
        plan : LogicalPlan,
        cached_schema_header : Bytes? = nil,
      ) : RecordBatchStream
        token = CancellationToken.new
        req_cancel = RequestContext.current.try(&.cancellation)
        @mutex.synchronize do
          (@active_queries[ticket_key] ||= [] of CancellationToken) << token
        end

        begin
          inner = @session.execute_stream(plan, token)
          TrackedQueryStream.new(
            inner,
            token,
            req_cancel,
            -> { unregister_active_query(ticket_key, token) },
            cached_schema_header,
          )
        rescue ex
          unregister_active_query(ticket_key, token)
          raise ex
        end
      end

      private def unregister_active_query(ticket_key : String, token : CancellationToken) : Nil
        @mutex.synchronize do
          if list = @active_queries[ticket_key]?
            list.reject!(&.same?(token))
            @active_queries.delete(ticket_key) if list.empty?
          end
        end
      end

      private def flight_sql_get_flight_info(descriptor : FlightDescriptor, any : ProtobufAny) : FlightInfo
        case any.type_url
        when TYPE_URL_COMMAND_STATEMENT_QUERY
          cmd = CommandStatementQuery.from_protobuf(any.value)
          plan = @session.sql(cmd.query).build
          schema_bytes = WireCodec.encode_schema(plan.schema)
          schema_hdr = WireCodec.encode_flight_schema_header(plan.schema)
          @mutex.synchronize do
            @pending_adhoc.shift if @pending_adhoc.size >= 64
            @pending_adhoc[cmd.query] = {plan, schema_hdr}
          end
          ticket_msg = TicketStatementQuery.new(cmd.query.to_slice)
          ticket_bytes = ProtobufAny.pack(TYPE_URL_TICKET_STATEMENT_QUERY, ticket_msg.to_protobuf)
          make_flight_info(schema_bytes, descriptor, ticket_bytes)
        when TYPE_URL_COMMAND_PREPARED_STATEMENT_QUERY
          cmd = CommandPreparedStatementQuery.from_protobuf(any.value)
          entry = lookup_prepared!(cmd.prepared_statement_handle)
          make_flight_info(entry.encoded_schema, descriptor, descriptor.cmd)
        when TYPE_URL_COMMAND_GET_CATALOGS
          CommandGetCatalogs.from_protobuf(any.value)
          schema_bytes = WireCodec.encode_schema(FlightSqlSchemas.get_catalogs)
          make_flight_info(schema_bytes, descriptor, descriptor.cmd)
        when TYPE_URL_COMMAND_GET_DB_SCHEMAS
          CommandGetDbSchemas.from_protobuf(any.value)
          schema_bytes = WireCodec.encode_schema(FlightSqlSchemas.get_db_schemas)
          make_flight_info(schema_bytes, descriptor, descriptor.cmd)
        when TYPE_URL_COMMAND_GET_TABLES
          cmd = CommandGetTables.from_protobuf(any.value)
          schema_bytes = WireCodec.encode_schema(FlightSqlSchemas.get_tables(cmd.include_schema?))
          make_flight_info(schema_bytes, descriptor, descriptor.cmd)
        when TYPE_URL_COMMAND_GET_TABLE_TYPES
          CommandGetTableTypes.from_protobuf(any.value)
          schema_bytes = WireCodec.encode_schema(FlightSqlSchemas.get_table_types)
          make_flight_info(schema_bytes, descriptor, descriptor.cmd)
        when TYPE_URL_COMMAND_GET_SQL_INFO
          CommandGetSqlInfo.from_protobuf(any.value)
          schema_bytes = WireCodec.encode_schema(FlightSqlSchemas.get_sql_info)
          make_flight_info(schema_bytes, descriptor, descriptor.cmd)
        else
          raise UnsupportedError.new("Unsupported Flight SQL command: #{any.type_url.inspect}")
        end
      end

      private def execute_prepared_do_get(handle : Bytes, raw_ticket : Bytes) : RecordBatchStream
        entry = lookup_prepared!(handle)
        if phys = entry.phys_plan
          if entry.bounded_phys?
            # Fast path for bounded prepared statement: execute directly without
            # hexstring/active-query-hash overhead while still honoring cancellation.
            cfg_snap = @session.config
            env = @session.runtime_env
            token = RequestContext.current.try(&.cancellation) || CancellationToken.new
            ctx = TaskContext.new(
              env,
              token,
              max_groups: cfg_snap.max_groups,
              query_timeout: cfg_snap.query_timeout,
              disk_manager: env.disk_manager,
              spill_memory_budget: cfg_snap.spill_memory_budget || env.spill_memory_budget,
              scan_bytes_limit: cfg_snap.scan_bytes_limit,
              memory_limit_bytes: cfg_snap.memory_limit_bytes,
            )
            return BoundedPreparedStream.new(phys.execute(0, ctx), entry.encoded_schema_header)
          end
          return execute_tracked_physical(raw_ticket.hexstring, phys, entry.encoded_schema_header)
        end
        plan = entry.plan || begin
          if pb = entry.bound_params
            @session.sql(substitute_parameters(entry.sql, pb)).build
          elsif entry.param_count > 0
            raise Error.new("Prepared statement requires #{entry.param_count} bound parameter(s) before execution")
          else
            @session.sql(entry.sql).build
          end
        end
        execute_tracked_query(raw_ticket.hexstring, plan)
      end

      private def flight_sql_do_get(any : ProtobufAny, raw_ticket : Bytes) : RecordBatchStream
        case any.type_url
        when TYPE_URL_TICKET_STATEMENT_QUERY
          tsq = TicketStatementQuery.from_protobuf(any.value)
          sql = String.new(tsq.statement_handle)
          pending = @mutex.synchronize { @pending_adhoc.delete(sql) }
          if pending
            plan, schema_hdr = pending
            execute_tracked_query(raw_ticket.hexstring, plan, schema_hdr)
          else
            execute_tracked_query(raw_ticket.hexstring, @session.sql(sql).build)
          end
        when TYPE_URL_COMMAND_PREPARED_STATEMENT_QUERY
          cmd = CommandPreparedStatementQuery.from_protobuf(any.value)
          execute_prepared_do_get(cmd.prepared_statement_handle, raw_ticket)
        when TYPE_URL_COMMAND_GET_CATALOGS
          CommandGetCatalogs.from_protobuf(any.value)
          stream_get_catalogs
        when TYPE_URL_COMMAND_GET_DB_SCHEMAS
          cmd = CommandGetDbSchemas.from_protobuf(any.value)
          stream_get_db_schemas(cmd)
        when TYPE_URL_COMMAND_GET_TABLES
          cmd = CommandGetTables.from_protobuf(any.value)
          stream_get_tables(cmd)
        when TYPE_URL_COMMAND_GET_TABLE_TYPES
          CommandGetTableTypes.from_protobuf(any.value)
          stream_get_table_types
        when TYPE_URL_COMMAND_GET_SQL_INFO
          cmd = CommandGetSqlInfo.from_protobuf(any.value)
          stream_get_sql_info(cmd)
        else
          raise UnsupportedError.new("Unsupported Flight SQL ticket: #{any.type_url.inspect}")
        end
      end

      private def make_flight_info(schema_bytes : Bytes, descriptor : FlightDescriptor, ticket_bytes : Bytes) : FlightInfo
        ep = FlightEndpoint.new(Ticket.new(ticket_bytes), [Location.new(@location_uri)])
        FlightInfo.new(schema_bytes, descriptor, [ep])
      end

      private def parse_qps_handle_id(handle : Bytes) : Int64?
        n = handle.size
        return nil if n < 5
        return nil unless handle[0] == 'q'.ord.to_u8 && handle[1] == 'p'.ord.to_u8 &&
                          handle[2] == 's'.ord.to_u8 && handle[3] == '-'.ord.to_u8
        val = 0_i64
        i = 4
        while i < n
          b = handle[i]
          return nil if b < '0'.ord.to_u8 || b > '9'.ord.to_u8
          val = val * 10_i64 + (b - '0'.ord.to_u8).to_i64
          i += 1
        end
        val
      end

      private def append_prepared_tail_locked(entry : PreparedEntry) : Nil
        entry.prev = @prep_tail
        entry.next = nil
        if tail = @prep_tail
          tail.next = entry
        else
          @prep_head = entry
        end
        @prep_tail = entry
      end

      private def unlink_prepared_locked(entry : PreparedEntry) : Nil
        p = entry.prev
        n = entry.next
        if p
          p.next = n
        else
          @prep_head = n
        end
        if n
          n.prev = p
        else
          @prep_tail = p
        end
        entry.prev = nil
        entry.next = nil
      end

      private def move_prepared_to_tail_locked(entry : PreparedEntry) : Nil
        return if entry.same?(@prep_tail)
        unlink_prepared_locked(entry)
        append_prepared_tail_locked(entry)
      end

      private def lookup_prepared!(handle : Bytes) : PreparedEntry
        id = parse_qps_handle_id(handle)
        handle_str = id ? nil : String.new(handle)
        evicted : Array(PreparedEntry)? = nil
        found : PreparedEntry? = nil
        now = Time.instant

        @mutex.synchronize do
          # Fast O(1) check: `@prep_head` is the oldest (LRU) entry.
          if (oldest = @prep_head) && (now - oldest.last_accessed) >= @prepared_ttl
            evicted = evict_expired_locked(now)
          end
          entry = if id
                    @prepared_by_id[id]?
                  else
                    @prepared[handle_str.not_nil!]?
                  end
          if entry
            entry.last_accessed = now
            move_prepared_to_tail_locked(entry)
            found = entry
          end
        end

        evicted.try(&.each(&.release))
        found || raise Error.new("Prepared statement handle not found, expired, or closed: #{(handle_str || String.new(handle)).inspect}")
      end

      private def evict_expired_locked(now : Time::Instant = Time.instant) : Array(PreparedEntry)
        evicted = [] of PreparedEntry
        while (oldest = @prep_head) && (now - oldest.last_accessed) >= @prepared_ttl
          unlink_prepared_locked(oldest)
          @prepared.delete(oldest.handle_str)
          @prepared_by_id.delete(oldest.handle_id)
          evicted << oldest
        end
        evicted
      end

      private def count_sql_placeholders(sql : String) : Int32
        max_pos = 0
        q_count = 0
        in_single = false
        in_double = false
        i = 0
        bytes = sql.to_slice
        while i < bytes.size
          b = bytes[i]
          if in_single
            if b == '\''.ord.to_u8
              if i + 1 < bytes.size && bytes[i + 1] == '\''.ord.to_u8
                i += 2
                next
              end
              in_single = false
            end
            i += 1
          elsif in_double
            if b == '"'.ord.to_u8
              if i + 1 < bytes.size && bytes[i + 1] == '"'.ord.to_u8
                i += 2
                next
              end
              in_double = false
            end
            i += 1
          elsif b == '\''.ord.to_u8
            in_single = true
            i += 1
          elsif b == '"'.ord.to_u8
            in_double = true
            i += 1
          elsif b == '?'.ord.to_u8
            q_count += 1
            max_pos = q_count if q_count > max_pos
            i += 1
          elsif b == '$'.ord.to_u8 && i + 1 < bytes.size && bytes[i + 1] >= '1'.ord.to_u8 && bytes[i + 1] <= '9'.ord.to_u8
            j = i + 1
            num = 0
            while j < bytes.size && bytes[j] >= '0'.ord.to_u8 && bytes[j] <= '9'.ord.to_u8
              num = num * 10 + (bytes[j] - '0'.ord.to_u8).to_i32
              j += 1
            end
            max_pos = num if num > max_pos
            i = j
          else
            i += 1
          end
        end
        max_pos
      end

      private def substitute_parameters(sql : String, batch : Columnar::RecordBatch) : String
        raise Error.new("Parameter RecordBatch must have at least 1 row") if batch.row_count == 0
        literals = Array(String).new(batch.column_count) do |col_idx|
          format_sql_literal(batch[col_idx], 0)
        end
        substitute_placeholder_literals(sql, literals)
      end

      private def substitute_placeholder_literals(sql : String, literals : Array(String)) : String
        String.build(sql.bytesize + 32) do |io|
          q_idx = 0
          in_single = false
          in_double = false
          i = 0
          bytes = sql.to_slice
          while i < bytes.size
            b = bytes[i]
            if in_single
              io.write_byte(b)
              if b == '\''.ord.to_u8
                if i + 1 < bytes.size && bytes[i + 1] == '\''.ord.to_u8
                  io.write_byte(bytes[i + 1])
                  i += 2
                  next
                end
                in_single = false
              end
              i += 1
            elsif in_double
              io.write_byte(b)
              if b == '"'.ord.to_u8
                if i + 1 < bytes.size && bytes[i + 1] == '"'.ord.to_u8
                  io.write_byte(bytes[i + 1])
                  i += 2
                  next
                end
                in_double = false
              end
              i += 1
            elsif b == '\''.ord.to_u8
              in_single = true
              io.write_byte(b)
              i += 1
            elsif b == '"'.ord.to_u8
              in_double = true
              io.write_byte(b)
              i += 1
            elsif b == '?'.ord.to_u8
              if q_idx >= literals.size
                raise Error.new("Missing bound parameter for placeholder ##{q_idx + 1}")
              end
              io << literals[q_idx]
              q_idx += 1
              i += 1
            elsif b == '$'.ord.to_u8 && i + 1 < bytes.size && bytes[i + 1] >= '1'.ord.to_u8 && bytes[i + 1] <= '9'.ord.to_u8
              j = i + 1
              num = 0
              while j < bytes.size && bytes[j] >= '0'.ord.to_u8 && bytes[j] <= '9'.ord.to_u8
                num = num * 10 + (bytes[j] - '0'.ord.to_u8).to_i32
                j += 1
              end
              if num < 1 || num > literals.size
                raise Error.new("Missing bound parameter for placeholder $#{num}")
              end
              io << literals[num - 1]
              i = j
            else
              io.write_byte(b)
              i += 1
            end
          end
        end
      end

      private def format_sql_literal(col : Columnar::ColumnArray, row : Int32) : String
        return "NULL" if col.null?(row)
        case col
        when Columnar::BooleanArray
          col[row] ? "TRUE" : "FALSE"
        when Columnar::Int8Array   then col[row].not_nil!.to_s
        when Columnar::Int16Array  then col[row].not_nil!.to_s
        when Columnar::Int32Array  then col[row].not_nil!.to_s
        when Columnar::Int64Array  then col[row].not_nil!.to_s
        when Columnar::UInt8Array  then col[row].not_nil!.to_s
        when Columnar::UInt16Array then col[row].not_nil!.to_s
        when Columnar::UInt32Array then col[row].not_nil!.to_s
        when Columnar::UInt64Array then col[row].not_nil!.to_s
        when Columnar::Float32Array
          v = col[row].not_nil!
          raise Error.new("Cannot bind NaN/Infinity float parameter") unless v.finite?
          v.to_s
        when Columnar::Float64Array
          v = col[row].not_nil!
          raise Error.new("Cannot bind NaN/Infinity float parameter") unless v.finite?
          v.to_s
        when Columnar::Utf8ViewArray
          s = col[row].not_nil!
          "'#{s.gsub('\'', "''")}'"
        else
          raise UnsupportedError.new("Unsupported prepared statement parameter column type: #{col.data_type}")
        end
      end

      # Zero-overhead wrapper for bounded prepared statement execution carrying
      # the cached Arrow IPC schema Flatbuffer header.
      private class BoundedPreparedStream < RecordBatchStream
        include CachedFlightSchemaStream

        @inner : RecordBatchStream
        @cached_schema_header : Bytes

        def initialize(@inner : RecordBatchStream, @cached_schema_header : Bytes)
        end

        def schema : Columnar::Schema
          @inner.schema
        end

        def cached_flight_schema_header : Bytes?
          @cached_schema_header
        end

        def bounded_flight_stream? : Bool
          true
        end

        def next_message : StreamMessage
          @inner.next_message
        end

        def close : Nil
          @inner.close
        end
      end

      private class TrackedQueryStream < RecordBatchStream
        include CachedFlightSchemaStream

        @inner : RecordBatchStream
        @token : CancellationToken
        @req_cancel : CancellationToken?
        @on_done : Proc(Nil)
        @cached_schema_header : Bytes?
        @bounded : Bool
        @done = Atomic(Bool).new(false)

        def initialize(
          @inner : RecordBatchStream,
          @token : CancellationToken,
          @req_cancel : CancellationToken?,
          @on_done : Proc(Nil),
          @cached_schema_header : Bytes? = nil,
          @bounded : Bool = false,
        )
        end

        def cached_flight_schema_header : Bytes?
          @cached_schema_header
        end

        def bounded_flight_stream? : Bool
          @bounded
        end

        def schema : Columnar::Schema
          @inner.schema
        end

        def next_message : StreamMessage
          @token.check!
          @req_cancel.try(&.check!)
          msg = @inner.next_message
          if @token.cancelled? || @req_cancel.try(&.cancelled?)
            msg.release if msg.is_a?(Columnar::RecordBatch)
            @token.check!
            @req_cancel.try(&.check!)
          end
          if msg.is_a?(EndOfStream)
            mark_done
          end
          msg
        rescue ex
          mark_done
          raise ex
        end

        def close : Nil
          mark_done
          @inner.close
        end

        private def mark_done : Nil
          return if @done.swap(true)
          @on_done.call
        end
      end

      private def known_catalog_names : Array(String)
        names = [@session.default_catalog_name]
        @mutex.synchronize do
          @extra_catalogs.each do |c|
            names << c if !names.includes?(c) && @session.catalog?(c)
          end
        end
        names.sort!
      end

      private def stream_get_catalogs : RecordBatchStream
        schema = FlightSqlSchemas.get_catalogs
        cats = known_catalog_names
        return SingleBatchStream.new(schema, nil) if cats.empty?

        pool = @session.memory_pool
        col = Columnar::Utf8ViewArray.from_values(cats, pool: pool)
        batch = Columnar::RecordBatch.new(schema, [col] of Columnar::ColumnArray)
        SingleBatchStream.new(schema, batch)
      end

      private def stream_get_db_schemas(cmd : CommandGetDbSchemas) : RecordBatchStream
        schema = FlightSqlSchemas.get_db_schemas
        cat_col_vals = [] of String
        sch_col_vals = [] of String

        target_catalogs = if c = cmd.catalog
                            @session.catalog?(c) ? [c] : [] of String
                          else
                            known_catalog_names
                          end

        target_catalogs.each do |cat_name|
          cat = @session.catalog?(cat_name)
          next unless cat
          cat.schema_names.sort!.each do |sch_name|
            if pat = cmd.db_schema_filter_pattern
              next unless sql_like_match?(sch_name, pat)
            end
            cat_col_vals << cat_name
            sch_col_vals << sch_name
          end
        end

        return SingleBatchStream.new(schema, nil) if sch_col_vals.empty?

        pool = @session.memory_pool
        cols = [] of Columnar::ColumnArray
        begin
          cols << Columnar::Utf8ViewArray.from_values(cat_col_vals, pool: pool)
          cols << Columnar::Utf8ViewArray.from_values(sch_col_vals, pool: pool)
          batch = Columnar::RecordBatch.new(schema, cols)
          SingleBatchStream.new(schema, batch)
        rescue ex
          cols.each(&.release)
          raise ex
        end
      end

      private def stream_get_tables(cmd : CommandGetTables) : RecordBatchStream
        schema = FlightSqlSchemas.get_tables(cmd.include_schema?)
        cat_vals = [] of String
        sch_vals = [] of String
        tbl_vals = [] of String
        type_vals = [] of String
        schema_bytes_vals = [] of Bytes

        target_catalogs = if c = cmd.catalog
                            @session.catalog?(c) ? [c] : [] of String
                          else
                            known_catalog_names
                          end

        target_catalogs.each do |cat_name|
          cat = @session.catalog?(cat_name)
          next unless cat
          cat.schema_names.sort!.each do |sch_name|
            if sp = cmd.db_schema_filter_pattern
              next unless sql_like_match?(sch_name, sp)
            end
            sch = cat.schema?(sch_name)
            next unless sch
            sch.table_names.sort!.each do |tbl_name|
              if tp = cmd.table_name_filter_pattern
                next unless sql_like_match?(tbl_name, tp)
              end
              provider = sch.table?(tbl_name)
              next unless provider
              ttype = provider.boundedness.unbounded? ? "STREAM" : "TABLE"
              unless cmd.table_types.empty?
                next unless cmd.table_types.includes?(ttype)
              end
              cat_vals << cat_name
              sch_vals << sch_name
              tbl_vals << tbl_name
              type_vals << ttype
              if cmd.include_schema?
                schema_bytes_vals << WireCodec.encode_schema(provider.schema)
              end
            end
          end
        end

        return SingleBatchStream.new(schema, nil) if tbl_vals.empty?

        pool = @session.memory_pool
        cols = [] of Columnar::ColumnArray
        begin
          cols << Columnar::Utf8ViewArray.from_values(cat_vals, pool: pool)
          cols << Columnar::Utf8ViewArray.from_values(sch_vals, pool: pool)
          cols << Columnar::Utf8ViewArray.from_values(tbl_vals, pool: pool)
          cols << Columnar::Utf8ViewArray.from_values(type_vals, pool: pool)
          if cmd.include_schema?
            builder = Columnar::Utf8ViewArrayBuilder.new(schema_bytes_vals.size, pool: pool)
            begin
              schema_bytes_vals.each { |sb| builder.append_bytes(sb) }
              finished = builder.finish
              begin
                cols << SchemaEvolution::BinaryViewNullArray.new(
                  finished.views.retain,
                  finished.data_buffers.map(&.retain),
                  finished.length,
                  finished.validity.try(&.retain),
                )
              ensure
                finished.release
              end
            rescue ex
              builder.release
              raise ex
            end
          end
          batch = Columnar::RecordBatch.new(schema, cols)
          SingleBatchStream.new(schema, batch)
        rescue ex
          cols.each(&.release)
          raise ex
        end
      end

      private def stream_get_table_types : RecordBatchStream
        schema = FlightSqlSchemas.get_table_types
        pool = @session.memory_pool
        col = Columnar::Utf8ViewArray.from_values(["TABLE", "STREAM", "VIEW"], pool: pool)
        batch = Columnar::RecordBatch.new(schema, [col] of Columnar::ColumnArray)
        SingleBatchStream.new(schema, batch)
      end

      private def stream_get_sql_info(cmd : CommandGetSqlInfo) : RecordBatchStream
        schema = FlightSqlSchemas.get_sql_info
        all_info = sql_info_map

        keys = [] of UInt32
        vals = [] of String
        if cmd.info.empty?
          all_info.each do |k, v|
            keys << k
            vals << v
          end
        else
          cmd.info.each do |id|
            if v = all_info[id]?
              keys << id
              vals << v
            end
          end
        end

        return SingleBatchStream.new(schema, nil) if keys.empty?

        pool = @session.memory_pool
        cols = [] of Columnar::ColumnArray
        begin
          cols << Columnar::UInt32Array.from_values(keys, pool: pool)
          cols << Columnar::Utf8ViewArray.from_values(vals, pool: pool)
          batch = Columnar::RecordBatch.new(schema, cols)
          SingleBatchStream.new(schema, batch)
        rescue ex
          cols.each(&.release)
          raise ex
        end
      end

      private def sql_info_map : Hash(UInt32, String)
        {
          SqlInfo::FLIGHT_SQL_SERVER_NAME          => @server_name,
          SqlInfo::FLIGHT_SQL_SERVER_VERSION       => @server_version,
          SqlInfo::FLIGHT_SQL_SERVER_ARROW_VERSION => "15.0.0",
          SqlInfo::FLIGHT_SQL_SERVER_READ_ONLY     => "false",
          SqlInfo::FLIGHT_SQL_SERVER_SQL           => "true",
          SqlInfo::FLIGHT_SQL_SERVER_SUBSTRAIT     => "true",
          SqlInfo::SQL_IDENTIFIER_QUOTE_CHAR       => "\"",
          SqlInfo::SQL_ALL_TABLES_ARE_SELECTABLE   => "true",
          SqlInfo::SQL_SEARCH_STRING_ESCAPE        => "\\",
          SqlInfo::SQL_TRANSACTIONS_SUPPORTED      => "false",
        }
      end

      # SQL LIKE pattern matcher (`%` = 0+ chars, `_` = 1 char, `\` = escape).
      private def sql_like_match?(value : String, pattern : String) : Bool
        v = value.chars
        p_chars = pattern.chars
        tokens = [] of Char | Symbol
        i = 0
        while i < p_chars.size
          ch = p_chars[i]
          if ch == '\\' && i + 1 < p_chars.size
            tokens << p_chars[i + 1]
            i += 2
          elsif ch == '%'
            tokens << :any_seq unless tokens.last? == :any_seq
            i += 1
          elsif ch == '_'
            tokens << :any_char
            i += 1
          else
            tokens << ch
            i += 1
          end
        end

        vi = 0
        ti = 0
        star_ti = -1
        star_vi = 0

        while vi < v.size
          if ti < tokens.size && (tokens[ti] == :any_char || tokens[ti] == v[vi])
            vi += 1
            ti += 1
          elsif ti < tokens.size && tokens[ti] == :any_seq
            star_ti = ti
            star_vi = vi
            ti += 1
          elsif star_ti != -1
            ti = star_ti + 1
            star_vi += 1
            vi = star_vi
          else
            return false
          end
        end

        while ti < tokens.size && tokens[ti] == :any_seq
          ti += 1
        end

        ti == tokens.size
      end

      # Single-batch owning `RecordBatchStream` that transfers batch ownership on
      # `next_message` and releases any unyielded batch on `close`.
      private class SingleBatchStream < RecordBatchStream
        getter schema : Columnar::Schema

        @batch : Columnar::RecordBatch?
        @wm_sent = false
        @closed = false

        def initialize(@schema : Columnar::Schema, @batch : Columnar::RecordBatch? = nil)
        end

        def next_message : StreamMessage
          return EndOfStream.new if @closed

          if b = @batch
            @batch = nil
            return b
          end

          unless @wm_sent
            @wm_sent = true
            return Watermark::MAX
          end

          @closed = true
          EndOfStream.new
        end

        def close : Nil
          @closed = true
          if b = @batch
            @batch = nil
            b.release
          end
        end
      end
    end

    # ------------------------------------------------------------------
    # Arrow Flight SQL Client (`Querious::Flight::FlightSqlClient`)
    # ------------------------------------------------------------------
    class FlightSqlClient
      # Handle to a server-side prepared SQL statement.
      class PreparedStatement
        getter handle : Bytes
        getter dataset_schema : Columnar::Schema
        getter parameter_schema : Columnar::Schema?

        @client : FlightSqlClient
        @packed_cmd : Bytes
        @descriptor : FlightDescriptor
        @cached_schema_bytes : Bytes?
        @cached_ticket : Ticket? = nil

        def initialize(
          @client : FlightSqlClient,
          @handle : Bytes,
          @dataset_schema : Columnar::Schema,
          @parameter_schema : Columnar::Schema? = nil,
          @cached_schema_bytes : Bytes? = nil,
        )
          cmd = CommandPreparedStatementQuery.new(@handle)
          @packed_cmd = ProtobufAny.pack(TYPE_URL_COMMAND_PREPARED_STATEMENT_QUERY, cmd.to_protobuf)
          @descriptor = FlightDescriptor.new(DescriptorType::Cmd, @packed_cmd, [] of String)
        end

        # Binds parameter values (row 0 of `batch`) to this prepared statement
        # via `DoPut(CommandPreparedStatementQuery)`. Caller retains ownership of `batch`.
        def set_parameters(
          batch : Columnar::RecordBatch,
          pool : Columnar::MemoryPool = @client.pool,
        ) : Nil
          src = Physical::MemorySourceExec.new(batch.schema, [batch])
          stream = src.execute(0, TaskContext.new(RuntimeEnv.new(memory_pool: pool)))
          @client.flight_client.do_put(@descriptor, stream, pool)
          @cached_schema_bytes = nil
          @cached_ticket = nil
          nil
        end

        def execute : {Columnar::Schema, Array(Columnar::RecordBatch)}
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

        def close : Nil
          @cached_ticket = nil
          req = ActionClosePreparedStatementRequest.new(@handle)
          packed = ProtobufAny.pack(TYPE_URL_ACTION_CLOSE_PREPARED_STATEMENT_REQ, req.to_protobuf)
          @client.flight_client.do_action(Action.new(ACTION_CLOSE_PREPARED_STATEMENT, packed))
          nil
        end
      end

      getter flight_client : FlightClient
      getter pool : Columnar::MemoryPool

      def self.connect(
        host : String,
        port : Int32,
        pool : Columnar::MemoryPool = Columnar::MemoryPool.default,
        tls_context : OpenSSL::SSL::Context::Client? = nil,
        auth_token : String? = nil,
        headers : Hash(String, String) = {} of String => String,
      ) : FlightSqlClient
        new(
          FlightClient.connect(
            host,
            port,
            tls_context: tls_context,
            auth_token: auth_token,
            headers: headers
          ),
          pool
        )
      end

      def initialize(
        @flight_client : FlightClient,
        @pool : Columnar::MemoryPool = Columnar::MemoryPool.default,
      )
      end

      # Executes an ad-hoc SQL statement via `CommandStatementQuery`.
      # Caller owns the returned `RecordBatch`es and must call `#release` on each.
      def execute(sql : String) : {Columnar::Schema, Array(Columnar::RecordBatch)}
        cmd = CommandStatementQuery.new(sql)
        packed = ProtobufAny.pack(TYPE_URL_COMMAND_STATEMENT_QUERY, cmd.to_protobuf)
        execute_flight_sql_command(packed)
      end

      # Plans and begins streaming an ad-hoc SQL query, returning `{FlightInfo, RecordBatchStream}`
      # so the caller can pass `FlightInfo` to `#cancel_query` while streaming.
      def execute_stream(sql : String) : {FlightInfo, RecordBatchStream}
        cmd = CommandStatementQuery.new(sql)
        packed = ProtobufAny.pack(TYPE_URL_COMMAND_STATEMENT_QUERY, cmd.to_protobuf)
        desc = FlightDescriptor.new(DescriptorType::Cmd, packed, [] of String)
        info = @flight_client.get_flight_info(desc)
        raise Error.new("FlightInfo returned no endpoints") if info.endpoints.empty?
        stream = @flight_client.do_get(info.endpoints[0].ticket, @pool)
        {info, stream}
      end

      # Cancels a running Flight SQL query via `DoAction("CancelQuery")`.
      def cancel_query(info : FlightInfo) : CancelResult
        req = ActionCancelQueryRequest.new(info.to_proto)
        packed = ProtobufAny.pack(TYPE_URL_ACTION_CANCEL_QUERY_REQ, req.to_protobuf)
        results = @flight_client.do_action(Action.new(ACTION_CANCEL_QUERY, packed))
        return CancelResult::NotCancellable if results.empty?

        any = ProtobufAny.unpack(results[0].body)
        ActionCancelQueryResult.from_protobuf(any.value).result
      end

      # Prepares a SQL statement on the server via `CreatePreparedStatement`.
      def prepare(sql : String) : PreparedStatement
        req = ActionCreatePreparedStatementRequest.new(sql)
        packed = ProtobufAny.pack(TYPE_URL_ACTION_CREATE_PREPARED_STATEMENT_REQ, req.to_protobuf)
        results = @flight_client.do_action(Action.new(ACTION_CREATE_PREPARED_STATEMENT, packed))
        raise Error.new("CreatePreparedStatement returned no results") if results.empty?

        any = ProtobufAny.unpack(results[0].body)
        unless any.type_url == TYPE_URL_ACTION_CREATE_PREPARED_STATEMENT_RES
          raise Error.new("Unexpected CreatePreparedStatement result type_url: #{any.type_url.inspect}")
        end

        res = ActionCreatePreparedStatementResult.from_protobuf(any.value)
        ds_schema = WireCodec.decode_schema(res.dataset_schema)
        param_schema = res.parameter_schema.empty? ? nil : WireCodec.decode_schema(res.parameter_schema)
        PreparedStatement.new(self, res.prepared_statement_handle, ds_schema, param_schema, res.dataset_schema)
      end

      # Lists available catalogs via `CommandGetCatalogs`.
      def get_catalogs : Array(String)
        packed = ProtobufAny.pack(TYPE_URL_COMMAND_GET_CATALOGS, CommandGetCatalogs.new.to_protobuf)
        _schema, batches = execute_flight_sql_command(packed)
        out = [] of String
        begin
          batches.each do |batch|
            col = batch["catalog_name"].as(Columnar::Utf8ViewArray)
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
            cat_col = batch["catalog_name"].as(Columnar::Utf8ViewArray)
            sch_col = batch["db_schema_name"].as(Columnar::Utf8ViewArray)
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
            cat_col = batch["catalog_name"].as(Columnar::Utf8ViewArray)
            sch_col = batch["db_schema_name"].as(Columnar::Utf8ViewArray)
            tbl_col = batch["table_name"].as(Columnar::Utf8ViewArray)
            typ_col = batch["table_type"].as(Columnar::Utf8ViewArray)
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
            col = batch["table_type"].as(Columnar::Utf8ViewArray)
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
            id_col = batch["info_name"].as(Columnar::UInt32Array)
            val_col = batch["value"].as(Columnar::Utf8ViewArray)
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

      def close : Nil
        @flight_client.close
      end

      # Internal helper shared by ad-hoc queries, prepared statements, and metadata RPCs.
      protected def execute_flight_sql_command(packed_any : Bytes) : {Columnar::Schema, Array(Columnar::RecordBatch)}
        desc = FlightDescriptor.new(DescriptorType::Cmd, packed_any, [] of String)
        execute_flight_sql_descriptor(desc, nil, nil)
      end

      protected def execute_flight_sql_ticket(
        ticket : Ticket,
        schema : Columnar::Schema,
      ) : {Columnar::Schema, Array(Columnar::RecordBatch)}
        batches = [] of Columnar::RecordBatch
        begin
          stream = @flight_client.do_get(ticket, @pool, known_schema: schema)
          stream.each_batch { |b| batches << b }
          {schema, batches}
        rescue ex
          batches.each(&.release)
          raise ex
        end
      end

      protected def execute_prepared_descriptor(
        desc : FlightDescriptor,
        packed_cmd : Bytes,
        cached_schema_bytes : Bytes?,
        cached_schema : Columnar::Schema?,
      ) : {Columnar::Schema, Array(Columnar::RecordBatch), Ticket?}
        info = @flight_client.get_flight_info(desc)
        schema : Columnar::Schema? = if cached_schema_bytes && cached_schema && info.schema_bytes == cached_schema_bytes
          cached_schema
        elsif !info.schema_bytes.empty?
          WireCodec.decode_schema(info.schema_bytes)
        else
          nil
        end
        reusable_ticket : Ticket? = if info.endpoints.size == 1 && info.endpoints[0].ticket.ticket == packed_cmd
          info.endpoints[0].ticket
        else
          nil
        end
        batches = [] of Columnar::RecordBatch
        begin
          info.endpoints.each do |ep|
            stream = @flight_client.do_get(ep.ticket, @pool, known_schema: schema)
            schema ||= stream.schema
            stream.each_batch { |b| batches << b }
          end
          {schema || Columnar::Schema.new([] of Columnar::Field), batches, reusable_ticket}
        rescue ex
          batches.each(&.release)
          raise ex
        end
      end

      protected def execute_flight_sql_descriptor(
        desc : FlightDescriptor,
        cached_schema_bytes : Bytes?,
        cached_schema : Columnar::Schema?,
      ) : {Columnar::Schema, Array(Columnar::RecordBatch)}
        info = @flight_client.get_flight_info(desc)
        schema : Columnar::Schema? = if cached_schema_bytes && cached_schema && info.schema_bytes == cached_schema_bytes
          cached_schema
        elsif !info.schema_bytes.empty?
          WireCodec.decode_schema(info.schema_bytes)
        else
          nil
        end
        batches = [] of Columnar::RecordBatch
        begin
          info.endpoints.each do |ep|
            stream = @flight_client.do_get(ep.ticket, @pool, known_schema: schema)
            schema ||= stream.schema
            stream.each_batch { |b| batches << b }
          end
          {schema || Columnar::Schema.new([] of Columnar::Field), batches}
        rescue ex
          batches.each(&.release)
          raise ex
        end
      end
    end
  end
end
