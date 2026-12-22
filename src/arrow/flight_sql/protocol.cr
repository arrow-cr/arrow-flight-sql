require "arrow-flight"

module Arrow
  module FlightSql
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
        w = Arrow::Flight::Protobuf::Writer.new
        w.write_string_field(1, @type_url)
        w.write_bytes_field(2, @value)
        w.to_slice
      end

      def self.from_protobuf(bytes : Bytes) : ProtobufAny
        type_url = ""
        value = Bytes.empty
        r = Arrow::Flight::Protobuf::Reader.new(bytes)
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
        raise Arrow::Error.new("Invalid google.protobuf.Any payload: missing type_url") if any.type_url.empty?
        any
      end

      # Attempts to unpack a `google.protobuf.Any` envelope, returning `nil` if
      # `bytes` is not a valid `Any` message (e.g., raw SQL or legacy Flight tickets).
      def self.unpack?(bytes : Bytes) : ProtobufAny?
        return nil if bytes.empty?
        type_url = ""
        value = Bytes.empty
        saw_type_url = false
        r = Arrow::Flight::Protobuf::Reader.new(bytes)
        r.each_field do |fn, wt|
          case fn
          when 1
            return nil unless wt == Arrow::Flight::Protobuf::WIRE_LEN
            type_url = r.read_string
            saw_type_url = true
          when 2
            return nil unless wt == Arrow::Flight::Protobuf::WIRE_LEN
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
      # `type_url` equals `expected_type_url`, returning its raw `value` slice.
      def self.unpack_matching_bytes?(bytes : Bytes, expected_type_url : Bytes) : Bytes?
        return nil if bytes.empty?
        matched = false
        value = Bytes.empty
        r = Arrow::Flight::Protobuf::Reader.new(bytes)
        r.each_field do |fn, wt|
          case fn
          when 1
            return nil unless wt == Arrow::Flight::Protobuf::WIRE_LEN
            url_bytes = r.read_bytes
            return nil unless url_bytes == expected_type_url
            matched = true
          when 2
            return nil unless wt == Arrow::Flight::Protobuf::WIRE_LEN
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
        w = Arrow::Flight::Protobuf::Writer.new
        w.write_string_field(1, @query)
        if tid = @transaction_id
          w.write_message_field(2, tid)
        end
        w.to_slice
      end

      def self.from_protobuf(bytes : Bytes) : CommandStatementQuery
        query = ""
        tid : Bytes? = nil
        r = Arrow::Flight::Protobuf::Reader.new(bytes)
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
        w = Arrow::Flight::Protobuf::Writer.new
        w.write_bytes_field(1, @plan)
        w.write_string_field(2, @version)
        w.to_slice
      end

      def self.from_protobuf(bytes : Bytes) : SubstraitPlan
        plan = Bytes.empty
        version = ""
        r = Arrow::Flight::Protobuf::Reader.new(bytes)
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
        w = Arrow::Flight::Protobuf::Writer.new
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
        r = Arrow::Flight::Protobuf::Reader.new(bytes)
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
        w = Arrow::Flight::Protobuf::Writer.new
        w.write_bytes_field(1, @statement_handle)
        w.to_slice
      end

      def self.from_protobuf(bytes : Bytes) : TicketStatementQuery
        handle = Bytes.empty
        r = Arrow::Flight::Protobuf::Reader.new(bytes)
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
        w = Arrow::Flight::Protobuf::Writer.new
        w.write_bytes_field(1, @prepared_statement_handle)
        w.to_slice
      end

      def self.from_protobuf(bytes : Bytes) : CommandPreparedStatementQuery
        handle = Bytes.empty
        r = Arrow::Flight::Protobuf::Reader.new(bytes)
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
        w = Arrow::Flight::Protobuf::Writer.new
        w.write_string_field(1, @query)
        if tid = @transaction_id
          w.write_message_field(2, tid)
        end
        w.to_slice
      end

      def self.from_protobuf(bytes : Bytes) : ActionCreatePreparedStatementRequest
        query = ""
        tid : Bytes? = nil
        r = Arrow::Flight::Protobuf::Reader.new(bytes)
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
        w = Arrow::Flight::Protobuf::Writer.new
        w.write_bytes_field(1, @prepared_statement_handle)
        w.write_bytes_field(2, @dataset_schema)
        w.write_bytes_field(3, @parameter_schema)
        w.to_slice
      end

      def self.from_protobuf(bytes : Bytes) : ActionCreatePreparedStatementResult
        handle = Bytes.empty
        ds = Bytes.empty
        ps = Bytes.empty
        r = Arrow::Flight::Protobuf::Reader.new(bytes)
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
        w = Arrow::Flight::Protobuf::Writer.new
        w.write_bytes_field(1, @prepared_statement_handle)
        w.to_slice
      end

      def self.from_protobuf(bytes : Bytes) : ActionClosePreparedStatementRequest
        handle = Bytes.empty
        r = Arrow::Flight::Protobuf::Reader.new(bytes)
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
        w = Arrow::Flight::Protobuf::Writer.new
        if h = @prepared_statement_handle
          w.write_message_field(1, h)
        end
        w.to_slice
      end

      def self.from_protobuf(bytes : Bytes) : DoPutPreparedStatementResult
        handle : Bytes? = nil
        r = Arrow::Flight::Protobuf::Reader.new(bytes)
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
        w = Arrow::Flight::Protobuf::Writer.new
        w.write_bytes_field(1, @info)
        w.to_slice
      end

      def self.from_protobuf(bytes : Bytes) : ActionCancelQueryRequest
        info = Bytes.empty
        r = Arrow::Flight::Protobuf::Reader.new(bytes)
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
        w = Arrow::Flight::Protobuf::Writer.new
        w.write_varint_field(1, @result.value) if @result.value != 0
        w.to_slice
      end

      def self.from_protobuf(bytes : Bytes) : ActionCancelQueryResult
        code = 0_i32
        r = Arrow::Flight::Protobuf::Reader.new(bytes)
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
        r = Arrow::Flight::Protobuf::Reader.new(bytes)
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
        w = Arrow::Flight::Protobuf::Writer.new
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
        r = Arrow::Flight::Protobuf::Reader.new(bytes)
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
        w = Arrow::Flight::Protobuf::Writer.new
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
        r = Arrow::Flight::Protobuf::Reader.new(bytes)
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
        r = Arrow::Flight::Protobuf::Reader.new(bytes)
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
        w = Arrow::Flight::Protobuf::Writer.new
        w.write_bytes_field(1, packed.to_slice)
        w.to_slice
      end

      def self.from_protobuf(bytes : Bytes) : CommandGetSqlInfo
        ids = [] of UInt32
        r = Arrow::Flight::Protobuf::Reader.new(bytes)
        r.each_field do |fn, wt|
          if fn == 1
            case wt
            when Arrow::Flight::Protobuf::WIRE_LEN
              sub = r.read_bytes
              io = IO::Memory.new(sub, writable: false)
              while io.pos < sub.size
                val = 0_u64
                shift = 0
                loop do
                  b = io.read_byte || raise Arrow::Error.new("Unexpected EOF in packed uint32 varint")
                  val |= ((b.to_u64 & 0x7F_u64) << shift)
                  break if (b & 0x80_u8) == 0_u8
                  shift += 7
                  raise Arrow::Error.new("Packed uint32 varint overflow") if shift > 63
                end
                ids << val.to_u32
              end
            when Arrow::Flight::Protobuf::WIRE_VARINT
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

      def get_catalogs : Arrow::Schema
        Arrow::Schema.new([
          Arrow::Field.new("catalog_name", Arrow::DataType.utf8_view, nullable: false),
        ])
      end

      def get_db_schemas : Arrow::Schema
        Arrow::Schema.new([
          Arrow::Field.new("catalog_name", Arrow::DataType.utf8_view, nullable: true),
          Arrow::Field.new("db_schema_name", Arrow::DataType.utf8_view, nullable: false),
        ])
      end

      def get_tables(include_schema : Bool = false) : Arrow::Schema
        fields = [
          Arrow::Field.new("catalog_name", Arrow::DataType.utf8_view, nullable: true),
          Arrow::Field.new("db_schema_name", Arrow::DataType.utf8_view, nullable: true),
          Arrow::Field.new("table_name", Arrow::DataType.utf8_view, nullable: false),
          Arrow::Field.new("table_type", Arrow::DataType.utf8_view, nullable: false),
        ]
        if include_schema
          fields << Arrow::Field.new("table_schema", Arrow::DataType.binary_view, nullable: false)
        end
        Arrow::Schema.new(fields)
      end

      def get_table_types : Arrow::Schema
        Arrow::Schema.new([
          Arrow::Field.new("table_type", Arrow::DataType.utf8_view, nullable: false),
        ])
      end

      def get_sql_info : Arrow::Schema
        Arrow::Schema.new([
          Arrow::Field.new("info_name", Arrow::DataType.uint32, nullable: false),
          Arrow::Field.new("value", Arrow::DataType.utf8_view, nullable: false),
        ])
      end
    end
  end
end
