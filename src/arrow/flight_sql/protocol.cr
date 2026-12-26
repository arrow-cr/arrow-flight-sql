require "arrow-flight"
require "./info_values"

# Apache Arrow columnar data platform for Crystal.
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

    # `google.protobuf.Any` type URL for `CommandStatementQuery`.
    TYPE_URL_COMMAND_STATEMENT_QUERY = "#{FLIGHT_SQL_TYPE_URL_PREFIX}CommandStatementQuery"
    # `google.protobuf.Any` type URL for `CommandStatementSubstraitPlan`.
    TYPE_URL_COMMAND_STATEMENT_SUBSTRAIT_PLAN = "#{FLIGHT_SQL_TYPE_URL_PREFIX}CommandStatementSubstraitPlan"
    # `google.protobuf.Any` type URL for `CommandPreparedStatementQuery`.
    TYPE_URL_COMMAND_PREPARED_STATEMENT_QUERY = "#{FLIGHT_SQL_TYPE_URL_PREFIX}CommandPreparedStatementQuery"
    # `google.protobuf.Any` type URL for `CommandStatementUpdate`.
    TYPE_URL_COMMAND_STATEMENT_UPDATE = "#{FLIGHT_SQL_TYPE_URL_PREFIX}CommandStatementUpdate"
    # `google.protobuf.Any` type URL for `CommandPreparedStatementUpdate`.
    TYPE_URL_COMMAND_PREPARED_STATEMENT_UPDATE = "#{FLIGHT_SQL_TYPE_URL_PREFIX}CommandPreparedStatementUpdate"
    # `google.protobuf.Any` type URL for `CommandGetCatalogs`.
    TYPE_URL_COMMAND_GET_CATALOGS = "#{FLIGHT_SQL_TYPE_URL_PREFIX}CommandGetCatalogs"
    # `google.protobuf.Any` type URL for `CommandGetDbSchemas`.
    TYPE_URL_COMMAND_GET_DB_SCHEMAS = "#{FLIGHT_SQL_TYPE_URL_PREFIX}CommandGetDbSchemas"
    # `google.protobuf.Any` type URL for `CommandGetTables`.
    TYPE_URL_COMMAND_GET_TABLES = "#{FLIGHT_SQL_TYPE_URL_PREFIX}CommandGetTables"
    # `google.protobuf.Any` type URL for `CommandGetTableTypes`.
    TYPE_URL_COMMAND_GET_TABLE_TYPES = "#{FLIGHT_SQL_TYPE_URL_PREFIX}CommandGetTableTypes"
    # `google.protobuf.Any` type URL for `CommandGetSqlInfo`.
    TYPE_URL_COMMAND_GET_SQL_INFO = "#{FLIGHT_SQL_TYPE_URL_PREFIX}CommandGetSqlInfo"
    # `google.protobuf.Any` type URL for `TicketStatementQuery`.
    TYPE_URL_TICKET_STATEMENT_QUERY = "#{FLIGHT_SQL_TYPE_URL_PREFIX}TicketStatementQuery"
    # `google.protobuf.Any` type URL for `ActionCreatePreparedStatementRequest`.
    TYPE_URL_ACTION_CREATE_PREPARED_STATEMENT_REQ = "#{FLIGHT_SQL_TYPE_URL_PREFIX}ActionCreatePreparedStatementRequest"
    # `google.protobuf.Any` type URL for `ActionCreatePreparedStatementResult`.
    TYPE_URL_ACTION_CREATE_PREPARED_STATEMENT_RES = "#{FLIGHT_SQL_TYPE_URL_PREFIX}ActionCreatePreparedStatementResult"
    # `google.protobuf.Any` type URL for `ActionClosePreparedStatementRequest`.
    TYPE_URL_ACTION_CLOSE_PREPARED_STATEMENT_REQ = "#{FLIGHT_SQL_TYPE_URL_PREFIX}ActionClosePreparedStatementRequest"
    # `google.protobuf.Any` type URL for `DoPutPreparedStatementResult`.
    TYPE_URL_DO_PUT_PREPARED_STATEMENT_RESULT = "#{FLIGHT_SQL_TYPE_URL_PREFIX}DoPutPreparedStatementResult"
    # `google.protobuf.Any` type URL for `ActionCancelQueryRequest`.
    TYPE_URL_ACTION_CANCEL_QUERY_REQ = "#{FLIGHT_SQL_TYPE_URL_PREFIX}ActionCancelQueryRequest"
    # `google.protobuf.Any` type URL for `ActionCancelQueryResult`.
    TYPE_URL_ACTION_CANCEL_QUERY_RES = "#{FLIGHT_SQL_TYPE_URL_PREFIX}ActionCancelQueryResult"

    # Flight `DoAction` name for creating a server-side prepared statement.
    ACTION_CREATE_PREPARED_STATEMENT = "CreatePreparedStatement"
    # Flight `DoAction` name for closing a server-side prepared statement.
    ACTION_CLOSE_PREPARED_STATEMENT = "ClosePreparedStatement"
    # Flight `DoAction` name for cancelling a Flight SQL query.
    ACTION_CANCEL_QUERY = "CancelQuery"
    # Flight `DoAction` name for cancelling a `FlightInfo` execution.
    ACTION_CANCEL_FLIGHT_INFO = "CancelFlightInfo"

    # Official `arrow.flight.protocol.sql.SqlInfo` enum IDs used with `CommandGetSqlInfo`.
    #
    # ```
    # info = client.get_sql_info([Arrow::FlightSql::SqlInfo::FLIGHT_SQL_SERVER_NAME])
    # puts info[Arrow::FlightSql::SqlInfo::FLIGHT_SQL_SERVER_NAME]?
    # ```
    module SqlInfo
      # Server name (`0`).
      FLIGHT_SQL_SERVER_NAME = 0_u32
      # Server version string (`1`).
      FLIGHT_SQL_SERVER_VERSION = 1_u32
      # Apache Arrow version used by the server (`2`).
      FLIGHT_SQL_SERVER_ARROW_VERSION = 2_u32
      # Whether the server is read-only (`3`).
      FLIGHT_SQL_SERVER_READ_ONLY = 3_u32
      # Whether the server supports SQL queries (`4`).
      FLIGHT_SQL_SERVER_SQL = 4_u32
      # Whether the server supports Substrait plans (`5`).
      FLIGHT_SQL_SERVER_SUBSTRAIT = 5_u32
      # Oldest supported Substrait version (`6`).
      FLIGHT_SQL_SERVER_SUBSTRAIT_MIN_VERSION = 6_u32
      # Newest supported Substrait version (`7`).
      FLIGHT_SQL_SERVER_SUBSTRAIT_MAX_VERSION = 7_u32
      # Support for transactions and savepoints, a `SupportedTransaction` (`8`).
      FLIGHT_SQL_SERVER_TRANSACTION = 8_u32
      # Whether the server supports cancelling queries (`9`).
      FLIGHT_SQL_SERVER_CANCEL = 9_u32
      # Whether the server supports `CommandStatementIngest` (`10`).
      FLIGHT_SQL_SERVER_BULK_INGESTION = 10_u32
      # Whether `CommandStatementIngest` can be part of a transaction (`11`).
      FLIGHT_SQL_SERVER_INGEST_TRANSACTIONS_SUPPORTED = 11_u32
      # Timeout of statements in milliseconds, 0 for none (`100`).
      FLIGHT_SQL_SERVER_STATEMENT_TIMEOUT = 100_u32
      # Timeout of idle transactions in milliseconds, 0 for none (`101`).
      FLIGHT_SQL_SERVER_TRANSACTION_TIMEOUT = 101_u32
      # Whether DDL statements can create/drop catalogs (`500`).
      SQL_DDL_CATALOG = 500_u32
      # Whether DDL statements can create/drop schemas (`501`).
      SQL_DDL_SCHEMA = 501_u32
      # Whether DDL statements can create/drop tables (`502`).
      SQL_DDL_TABLE = 502_u32
      # Case sensitivity of unquoted SQL identifiers (`503`).
      SQL_IDENTIFIER_CASE = 503_u32
      # Character(s) used to quote SQL identifiers (`504`).
      SQL_IDENTIFIER_QUOTE_CHAR = 504_u32
      # Case sensitivity of quoted SQL identifiers (`505`).
      SQL_QUOTED_IDENTIFIER_CASE = 505_u32
      # Whether all tables returned by `CommandGetTables` are selectable (`506`).
      SQL_ALL_TABLES_ARE_SELECTABLE = 506_u32
      # Ordering of `NULL` values in `ORDER BY` clauses (`507`).
      SQL_NULL_ORDERING = 507_u32
      # Escape character for wildcard characters in metadata search patterns (`510`).
      SQL_SEARCH_STRING_ESCAPE = 510_u32
      # Whether SQL transactions are supported (`554`).
      SQL_TRANSACTIONS_SUPPORTED = 554_u32
    end

    # Values of `SqlInfo::FLIGHT_SQL_SERVER_TRANSACTION`.
    enum SupportedTransaction : Int32
      # Transactions are not supported.
      None = 0
      # Transactions are supported, savepoints are not.
      Transaction = 1
      # Transactions and savepoints are supported.
      Savepoint = 2
    end

    # Protobuf `google.protobuf.Any` wire envelope (field 1: `type_url`, field 2: `value`)
    # used to wrap Flight SQL commands, tickets, and action requests/results.
    #
    # ```
    # cmd = Arrow::FlightSql::CommandStatementQuery.new("SELECT 1")
    # packed = Arrow::FlightSql::ProtobufAny.pack(
    #   Arrow::FlightSql::TYPE_URL_COMMAND_STATEMENT_QUERY,
    #   cmd.to_protobuf,
    # )
    # any = Arrow::FlightSql::ProtobufAny.unpack(packed)
    # any.type_url # => "type.googleapis.com/arrow.flight.protocol.sql.CommandStatementQuery"
    # ```
    struct ProtobufAny
      # :nodoc:
      ANY_PREFIX_BYTES = "type.googleapis.com/".to_slice

      # Full Protobuf type URL (e.g. `"type.googleapis.com/arrow.flight.protocol.sql.CommandStatementQuery"`).
      getter type_url : String
      # Serialized Protobuf payload bytes for the wrapped message.
      getter value : Bytes

      # Creates a `ProtobufAny` envelope with `type_url` and serialized `value`.
      def initialize(@type_url : String, @value : Bytes = Bytes.empty)
      end

      # Encodes this `ProtobufAny` onto Protobuf writer `w`.
      def encode_to(w : Arrow::Flight::Protobuf::FastWriterRef) : Nil
        w.write_string_field(1, @type_url)
        w.write_bytes_field(2, @value)
      end

      # Serializes this `ProtobufAny` to Protobuf wire bytes.
      def to_protobuf : Bytes
        Arrow::Flight::Protobuf.encode_fast { |w| encode_to(w) }
      end

      # Decodes a `ProtobufAny` from Protobuf `SliceReader` `r`.
      def self.from_reader(r : Arrow::Flight::Protobuf::SliceReader) : ProtobufAny
        type_url = ""
        value = Bytes.empty
        r.each_field(len: {1, 2}) do |fn, wt|
          case fn
          when 1 then type_url = intern_type_url(r.read_slice)
          when 2 then value = r.read_bytes
          else        r.skip(wt)
          end
        end
        new(type_url, value)
      end

      # Decodes a `ProtobufAny` from Protobuf wire `bytes`.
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

      # Returns `{type_url, value}` for this envelope.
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
    #
    # ```
    # cmd = Arrow::FlightSql::CommandStatementQuery.new("SELECT 1")
    # decoded = Arrow::FlightSql::CommandStatementQuery.from_protobuf(cmd.to_protobuf)
    # decoded.query # => "SELECT 1"
    # ```
    struct CommandStatementQuery
      # SQL statement text to execute.
      getter query : String
      # Optional opaque transaction handle.
      getter transaction_id : Bytes?

      # Creates a `CommandStatementQuery` with `query` and optional `transaction_id`.
      def initialize(@query : String, @transaction_id : Bytes? = nil)
      end

      # Encodes this message onto Protobuf writer `w`.
      def encode_to(w : Arrow::Flight::Protobuf::FastWriterRef) : Nil
        w.write_string_field(1, @query)
        if tid = @transaction_id
          w.write_message_field(2, tid)
        end
      end

      # Serializes this message to Protobuf wire bytes.
      def to_protobuf : Bytes
        Arrow::Flight::Protobuf.encode_fast { |w| encode_to(w) }
      end

      # Decodes a `CommandStatementQuery` from Protobuf `SliceReader` `r`.
      def self.from_reader(r : Arrow::Flight::Protobuf::SliceReader) : CommandStatementQuery
        query = ""
        tid : Bytes? = nil
        r.each_field(len: {1, 2}) do |fn, wt|
          case fn
          when 1 then query = r.read_string
          when 2 then tid = r.read_bytes
          else        r.skip(wt)
          end
        end
        new(query, tid)
      end

      # Decodes a `CommandStatementQuery` from Protobuf wire `bytes`.
      def self.from_protobuf(bytes : Bytes) : CommandStatementQuery
        from_reader(Arrow::Flight::Protobuf::SliceReader.new(bytes))
      end
    end

    # Serialized Substrait plan bytes and version metadata carried by `CommandStatementSubstraitPlan`.
    struct SubstraitPlan
      # Serialized Substrait `Plan` Protobuf bytes.
      getter plan : Bytes
      # Substrait specification version string (e.g. `"0.42.0"`).
      getter version : String

      # Creates a `SubstraitPlan` with serialized `plan` bytes and `version`.
      def initialize(@plan : Bytes = Bytes.empty, @version : String = "")
      end

      # Encodes this message onto Protobuf writer `w`.
      def encode_to(w : Arrow::Flight::Protobuf::FastWriterRef) : Nil
        w.write_bytes_field(1, @plan)
        w.write_string_field(2, @version)
      end

      # Serializes this message to Protobuf wire bytes.
      def to_protobuf : Bytes
        Arrow::Flight::Protobuf.encode_fast { |w| encode_to(w) }
      end

      # Decodes a `SubstraitPlan` from Protobuf `SliceReader` `r`.
      def self.from_reader(r : Arrow::Flight::Protobuf::SliceReader) : SubstraitPlan
        plan = Bytes.empty
        version = ""
        r.each_field(len: {1, 2}) do |fn, wt|
          case fn
          when 1 then plan = r.read_bytes
          when 2 then version = r.read_string
          else        r.skip(wt)
          end
        end
        new(plan, version)
      end

      # Decodes a `SubstraitPlan` from Protobuf wire `bytes`.
      def self.from_protobuf(bytes : Bytes) : SubstraitPlan
        from_reader(Arrow::Flight::Protobuf::SliceReader.new(bytes))
      end
    end

    # Flight SQL `CommandStatementSubstraitPlan` message executing a Substrait query plan.
    struct CommandStatementSubstraitPlan
      # Substrait plan payload to execute, if present.
      getter plan : SubstraitPlan?
      # Optional opaque transaction handle.
      getter transaction_id : Bytes?

      # Creates a `CommandStatementSubstraitPlan` with `plan` and optional `transaction_id`.
      def initialize(@plan : SubstraitPlan? = nil, @transaction_id : Bytes? = nil)
      end

      # Encodes this message onto Protobuf writer `w`.
      def encode_to(w : Arrow::Flight::Protobuf::FastWriterRef) : Nil
        if p = @plan
          w.write_message(1) { p.encode_to(w) }
        end
        if tid = @transaction_id
          w.write_message_field(2, tid)
        end
      end

      # Serializes this message to Protobuf wire bytes.
      def to_protobuf : Bytes
        Arrow::Flight::Protobuf.encode_fast { |w| encode_to(w) }
      end

      # Decodes a `CommandStatementSubstraitPlan` from Protobuf `SliceReader` `r`.
      def self.from_reader(r : Arrow::Flight::Protobuf::SliceReader) : CommandStatementSubstraitPlan
        plan : SubstraitPlan? = nil
        tid : Bytes? = nil
        r.each_field(len: {1, 2}) do |fn, wt|
          case fn
          when 1 then plan = SubstraitPlan.from_reader(r.read_sub_reader)
          when 2 then tid = r.read_bytes
          else        r.skip(wt)
          end
        end
        new(plan, tid)
      end

      # Decodes a `CommandStatementSubstraitPlan` from Protobuf wire `bytes`.
      def self.from_protobuf(bytes : Bytes) : CommandStatementSubstraitPlan
        from_reader(Arrow::Flight::Protobuf::SliceReader.new(bytes))
      end
    end

    # Flight SQL `TicketStatementQuery` returned in a `FlightEndpoint` for fetching statement results via `DoGet`.
    struct TicketStatementQuery
      # Opaque server-issued handle identifying the query execution.
      getter statement_handle : Bytes

      # Creates a `TicketStatementQuery` wrapping `statement_handle`.
      def initialize(@statement_handle : Bytes)
      end

      # Encodes this message onto Protobuf writer `w`.
      def encode_to(w : Arrow::Flight::Protobuf::FastWriterRef) : Nil
        w.write_bytes_field(1, @statement_handle)
      end

      # Serializes this message to Protobuf wire bytes.
      def to_protobuf : Bytes
        Arrow::Flight::Protobuf.encode_fast { |w| encode_to(w) }
      end

      # Decodes a `TicketStatementQuery` from Protobuf `SliceReader` `r`.
      def self.from_reader(r : Arrow::Flight::Protobuf::SliceReader) : TicketStatementQuery
        handle = Bytes.empty
        r.each_field(len: {1}) do |fn, wt|
          fn == 1 ? (handle = r.read_bytes) : r.skip(wt)
        end
        new(handle)
      end

      # Decodes a `TicketStatementQuery` from Protobuf wire `bytes`.
      def self.from_protobuf(bytes : Bytes) : TicketStatementQuery
        from_reader(Arrow::Flight::Protobuf::SliceReader.new(bytes))
      end
    end

    # Flight SQL `CommandPreparedStatementQuery` referencing a server-side prepared statement handle.
    struct CommandPreparedStatementQuery
      # Opaque server-issued prepared statement handle.
      getter prepared_statement_handle : Bytes

      # Creates a `CommandPreparedStatementQuery` referencing `prepared_statement_handle`.
      def initialize(@prepared_statement_handle : Bytes)
      end

      # Encodes this message onto Protobuf writer `w`.
      def encode_to(w : Arrow::Flight::Protobuf::FastWriterRef) : Nil
        w.write_bytes_field(1, @prepared_statement_handle)
      end

      # Serializes this message to Protobuf wire bytes.
      def to_protobuf : Bytes
        Arrow::Flight::Protobuf.encode_fast { |w| encode_to(w) }
      end

      # Decodes a `CommandPreparedStatementQuery` from Protobuf `SliceReader` `r`.
      def self.from_reader(r : Arrow::Flight::Protobuf::SliceReader) : CommandPreparedStatementQuery
        handle = Bytes.empty
        r.each_field(len: {1}) do |fn, wt|
          fn == 1 ? (handle = r.read_bytes) : r.skip(wt)
        end
        new(handle)
      end

      # Decodes a `CommandPreparedStatementQuery` from Protobuf wire `bytes`.
      def self.from_protobuf(bytes : Bytes) : CommandPreparedStatementQuery
        from_reader(Arrow::Flight::Protobuf::SliceReader.new(bytes))
      end
    end

    # Flight SQL command executing an ad-hoc statement that returns an affected row count
    # (DML/DDL) rather than a result set. Sent through `DoPut`.
    struct CommandStatementUpdate
      # SQL statement text to execute.
      getter query : String
      # Optional opaque transaction handle.
      getter transaction_id : Bytes?

      # Creates a `CommandStatementUpdate` for `query` with optional `transaction_id`.
      def initialize(@query : String, @transaction_id : Bytes? = nil)
      end

      # Encodes this message onto Protobuf writer `w`.
      def encode_to(w : Arrow::Flight::Protobuf::FastWriterRef) : Nil
        w.write_string_field(1, @query)
        if tid = @transaction_id
          w.write_message_field(2, tid)
        end
      end

      # Serializes this message to Protobuf wire bytes.
      def to_protobuf : Bytes
        Arrow::Flight::Protobuf.encode_fast { |w| encode_to(w) }
      end

      # Decodes a `CommandStatementUpdate` from Protobuf `SliceReader` `r`.
      def self.from_reader(r : Arrow::Flight::Protobuf::SliceReader) : CommandStatementUpdate
        query = ""
        tid : Bytes? = nil
        r.each_field(len: {1, 2}) do |fn, wt|
          case fn
          when 1 then query = r.read_string
          when 2 then tid = r.read_bytes
          else        r.skip(wt)
          end
        end
        new(query, tid)
      end

      # Decodes a `CommandStatementUpdate` from Protobuf wire `bytes`.
      def self.from_protobuf(bytes : Bytes) : CommandStatementUpdate
        from_reader(Arrow::Flight::Protobuf::SliceReader.new(bytes))
      end
    end

    # Flight SQL command executing a prepared DML/DDL statement. Sent through `DoPut`, whose
    # record batches carry the parameters (the statement runs once per row).
    struct CommandPreparedStatementUpdate
      # Opaque server-issued prepared statement handle.
      getter prepared_statement_handle : Bytes

      # Creates a `CommandPreparedStatementUpdate` referencing `prepared_statement_handle`.
      def initialize(@prepared_statement_handle : Bytes)
      end

      # Encodes this message onto Protobuf writer `w`.
      def encode_to(w : Arrow::Flight::Protobuf::FastWriterRef) : Nil
        w.write_bytes_field(1, @prepared_statement_handle)
      end

      # Serializes this message to Protobuf wire bytes.
      def to_protobuf : Bytes
        Arrow::Flight::Protobuf.encode_fast { |w| encode_to(w) }
      end

      # Decodes a `CommandPreparedStatementUpdate` from Protobuf `SliceReader` `r`.
      def self.from_reader(r : Arrow::Flight::Protobuf::SliceReader) : CommandPreparedStatementUpdate
        handle = Bytes.empty
        r.each_field(len: {1}) do |fn, wt|
          fn == 1 ? (handle = r.read_bytes) : r.skip(wt)
        end
        new(handle)
      end

      # Decodes a `CommandPreparedStatementUpdate` from Protobuf wire `bytes`.
      def self.from_protobuf(bytes : Bytes) : CommandPreparedStatementUpdate
        from_reader(Arrow::Flight::Protobuf::SliceReader.new(bytes))
      end
    end

    # Result payload returned by `DoPut` for the update commands.
    struct DoPutUpdateResult
      # Number of affected records, or `-1` when unknown.
      getter record_count : Int64

      # Creates a `DoPutUpdateResult` reporting `record_count` affected records.
      def initialize(@record_count : Int64 = 0_i64)
      end

      # Encodes this message onto Protobuf writer `w`.
      def encode_to(w : Arrow::Flight::Protobuf::FastWriterRef) : Nil
        w.write_int64_field(1, @record_count)
      end

      # Serializes this message to Protobuf wire bytes.
      def to_protobuf : Bytes
        Arrow::Flight::Protobuf.encode_fast { |w| encode_to(w) }
      end

      # Decodes a `DoPutUpdateResult` from Protobuf `SliceReader` `r`.
      def self.from_reader(r : Arrow::Flight::Protobuf::SliceReader) : DoPutUpdateResult
        count = 0_i64
        r.each_field(varint: {1}) do |fn, wt|
          fn == 1 ? (count = r.read_int64) : r.skip(wt)
        end
        new(count)
      end

      # Decodes a `DoPutUpdateResult` from Protobuf wire `bytes`.
      def self.from_protobuf(bytes : Bytes) : DoPutUpdateResult
        from_reader(Arrow::Flight::Protobuf::SliceReader.new(bytes))
      end
    end

    # Request payload for the `CreatePreparedStatement` Flight SQL action.
    struct ActionCreatePreparedStatementRequest
      # SQL query text to prepare on the server.
      getter query : String
      # Optional opaque transaction handle.
      getter transaction_id : Bytes?

      # Creates a request to prepare `query` with optional `transaction_id`.
      def initialize(@query : String, @transaction_id : Bytes? = nil)
      end

      # Encodes this message onto Protobuf writer `w`.
      def encode_to(w : Arrow::Flight::Protobuf::FastWriterRef) : Nil
        w.write_string_field(1, @query)
        if tid = @transaction_id
          w.write_message_field(2, tid)
        end
      end

      # Serializes this message to Protobuf wire bytes.
      def to_protobuf : Bytes
        Arrow::Flight::Protobuf.encode_fast { |w| encode_to(w) }
      end

      # Decodes an `ActionCreatePreparedStatementRequest` from Protobuf `SliceReader` `r`.
      def self.from_reader(r : Arrow::Flight::Protobuf::SliceReader) : ActionCreatePreparedStatementRequest
        query = ""
        tid : Bytes? = nil
        r.each_field(len: {1, 2}) do |fn, wt|
          case fn
          when 1 then query = r.read_string
          when 2 then tid = r.read_bytes
          else        r.skip(wt)
          end
        end
        new(query, tid)
      end

      # Decodes an `ActionCreatePreparedStatementRequest` from Protobuf wire `bytes`.
      def self.from_protobuf(bytes : Bytes) : ActionCreatePreparedStatementRequest
        from_reader(Arrow::Flight::Protobuf::SliceReader.new(bytes))
      end
    end

    # Result payload returned by `CreatePreparedStatement`, containing the handle and Arrow IPC schemas.
    struct ActionCreatePreparedStatementResult
      # Opaque server-issued prepared statement handle.
      getter prepared_statement_handle : Bytes
      # Encapsulated Arrow IPC Schema message describing the query's result columns.
      getter dataset_schema : Bytes
      # Encapsulated Arrow IPC Schema message describing bound parameters (empty if none).
      getter parameter_schema : Bytes

      # Creates a prepared-statement result with `prepared_statement_handle`,
      # `dataset_schema`, and optional `parameter_schema`.
      def initialize(
        @prepared_statement_handle : Bytes,
        @dataset_schema : Bytes = Bytes.empty,
        @parameter_schema : Bytes = Bytes.empty,
      )
      end

      # Encodes this message onto Protobuf writer `w`.
      def encode_to(w : Arrow::Flight::Protobuf::FastWriterRef) : Nil
        w.write_bytes_field(1, @prepared_statement_handle)
        w.write_bytes_field(2, @dataset_schema)
        w.write_bytes_field(3, @parameter_schema)
      end

      # Serializes this message to Protobuf wire bytes.
      def to_protobuf : Bytes
        Arrow::Flight::Protobuf.encode_fast { |w| encode_to(w) }
      end

      # Decodes an `ActionCreatePreparedStatementResult` from Protobuf `SliceReader` `r`.
      def self.from_reader(r : Arrow::Flight::Protobuf::SliceReader) : ActionCreatePreparedStatementResult
        handle = Bytes.empty
        ds = Bytes.empty
        ps = Bytes.empty
        r.each_field(len: {1, 2, 3}) do |fn, wt|
          case fn
          when 1 then handle = r.read_bytes
          when 2 then ds = r.read_bytes
          when 3 then ps = r.read_bytes
          else        r.skip(wt)
          end
        end
        new(handle, ds, ps)
      end

      # Decodes an `ActionCreatePreparedStatementResult` from Protobuf wire `bytes`.
      def self.from_protobuf(bytes : Bytes) : ActionCreatePreparedStatementResult
        from_reader(Arrow::Flight::Protobuf::SliceReader.new(bytes))
      end
    end

    # Request payload for the `ClosePreparedStatement` Flight SQL action.
    struct ActionClosePreparedStatementRequest
      # Opaque handle of the prepared statement to close.
      getter prepared_statement_handle : Bytes

      # Creates a request to close `prepared_statement_handle`.
      def initialize(@prepared_statement_handle : Bytes)
      end

      # Encodes this message onto Protobuf writer `w`.
      def encode_to(w : Arrow::Flight::Protobuf::FastWriterRef) : Nil
        w.write_bytes_field(1, @prepared_statement_handle)
      end

      # Serializes this message to Protobuf wire bytes.
      def to_protobuf : Bytes
        Arrow::Flight::Protobuf.encode_fast { |w| encode_to(w) }
      end

      # Decodes an `ActionClosePreparedStatementRequest` from Protobuf `SliceReader` `r`.
      def self.from_reader(r : Arrow::Flight::Protobuf::SliceReader) : ActionClosePreparedStatementRequest
        handle = Bytes.empty
        r.each_field(len: {1}) do |fn, wt|
          fn == 1 ? (handle = r.read_bytes) : r.skip(wt)
        end
        new(handle)
      end

      # Decodes an `ActionClosePreparedStatementRequest` from Protobuf wire `bytes`.
      def self.from_protobuf(bytes : Bytes) : ActionClosePreparedStatementRequest
        from_reader(Arrow::Flight::Protobuf::SliceReader.new(bytes))
      end
    end

    # Result payload returned by `DoPut` when binding parameters to a prepared statement.
    struct DoPutPreparedStatementResult
      # Optional updated prepared statement handle returned by the server.
      getter prepared_statement_handle : Bytes?

      # Creates a `DoPutPreparedStatementResult` with optional updated `prepared_statement_handle`.
      def initialize(@prepared_statement_handle : Bytes? = nil)
      end

      # Encodes this message onto Protobuf writer `w`.
      def encode_to(w : Arrow::Flight::Protobuf::FastWriterRef) : Nil
        if h = @prepared_statement_handle
          w.write_message_field(1, h)
        end
      end

      # Serializes this message to Protobuf wire bytes.
      def to_protobuf : Bytes
        Arrow::Flight::Protobuf.encode_fast { |w| encode_to(w) }
      end

      # Decodes a `DoPutPreparedStatementResult` from Protobuf `SliceReader` `r`.
      def self.from_reader(r : Arrow::Flight::Protobuf::SliceReader) : DoPutPreparedStatementResult
        handle : Bytes? = nil
        r.each_field(len: {1}) do |fn, wt|
          fn == 1 ? (handle = r.read_bytes) : r.skip(wt)
        end
        new(handle)
      end

      # Decodes a `DoPutPreparedStatementResult` from Protobuf wire `bytes`.
      def self.from_protobuf(bytes : Bytes) : DoPutPreparedStatementResult
        from_reader(Arrow::Flight::Protobuf::SliceReader.new(bytes))
      end
    end

    # Official `arrow.flight.protocol.sql.ActionCancelQueryResult.CancelResult` enum.
    enum CancelResult : Int32
      # Cancellation state is unspecified.
      Unspecified = 0
      # The query was cancelled and resources have been released.
      Cancelled = 1
      # Cancellation was requested and is in progress.
      Cancellable = 2
      # The query cannot be cancelled (e.g. already completed or unknown).
      NotCancellable = 3
    end

    # Request payload for the `CancelQuery` / `CancelFlightInfo` Flight SQL actions.
    struct ActionCancelQueryRequest
      # Serialized `Arrow::Flight::FlightInfo` Protobuf bytes identifying the query to cancel.
      getter info : Bytes

      # Creates a cancellation request carrying serialized `FlightInfo` `info` bytes.
      def initialize(@info : Bytes)
      end

      # Encodes this message onto Protobuf writer `w`.
      def encode_to(w : Arrow::Flight::Protobuf::FastWriterRef) : Nil
        w.write_bytes_field(1, @info)
      end

      # Serializes this message to Protobuf wire bytes.
      def to_protobuf : Bytes
        Arrow::Flight::Protobuf.encode_fast { |w| encode_to(w) }
      end

      # Decodes an `ActionCancelQueryRequest` from Protobuf `SliceReader` `r`.
      def self.from_reader(r : Arrow::Flight::Protobuf::SliceReader) : ActionCancelQueryRequest
        info = Bytes.empty
        r.each_field(len: {1}) do |fn, wt|
          fn == 1 ? (info = r.read_bytes) : r.skip(wt)
        end
        new(info)
      end

      # Decodes an `ActionCancelQueryRequest` from Protobuf wire `bytes`.
      def self.from_protobuf(bytes : Bytes) : ActionCancelQueryRequest
        from_reader(Arrow::Flight::Protobuf::SliceReader.new(bytes))
      end
    end

    # Result payload returned by `CancelQuery` indicating the cancellation outcome.
    struct ActionCancelQueryResult
      # Outcome reported by the server.
      getter result : CancelResult

      # Creates an `ActionCancelQueryResult` with `result`.
      def initialize(@result : CancelResult = CancelResult::Unspecified)
      end

      # Encodes this message onto Protobuf writer `w`.
      def encode_to(w : Arrow::Flight::Protobuf::FastWriterRef) : Nil
        w.write_varint_field(1, @result.value) if @result.value != 0
      end

      # Serializes this message to Protobuf wire bytes.
      def to_protobuf : Bytes
        Arrow::Flight::Protobuf.encode_fast { |w| encode_to(w) }
      end

      # Decodes an `ActionCancelQueryResult` from Protobuf `SliceReader` `r`.
      def self.from_reader(r : Arrow::Flight::Protobuf::SliceReader) : ActionCancelQueryResult
        code = 0_i32
        r.each_field(varint: {1}) do |fn, wt|
          fn == 1 ? (code = r.read_int32) : r.skip(wt)
        end
        res = CancelResult.from_value?(code) || CancelResult::Unspecified
        new(res)
      end

      # Decodes an `ActionCancelQueryResult` from Protobuf wire `bytes`.
      def self.from_protobuf(bytes : Bytes) : ActionCancelQueryResult
        from_reader(Arrow::Flight::Protobuf::SliceReader.new(bytes))
      end
    end

    # Flight SQL metadata command listing available database catalogs.
    struct CommandGetCatalogs
      # Creates a `CommandGetCatalogs` command.
      def initialize
      end

      # Encodes this empty message onto Protobuf writer `w`.
      def encode_to(w : Arrow::Flight::Protobuf::FastWriterRef) : Nil
      end

      # Serializes this empty message to Protobuf wire bytes (`Bytes.empty`).
      def to_protobuf : Bytes
        Bytes.empty
      end

      # Decodes a `CommandGetCatalogs` from Protobuf `SliceReader` `r`.
      def self.from_reader(r : Arrow::Flight::Protobuf::SliceReader) : CommandGetCatalogs
        r.each_field { |_fn, wt| r.skip(wt) }
        new
      end

      # Decodes a `CommandGetCatalogs` from Protobuf wire `bytes`.
      def self.from_protobuf(bytes : Bytes) : CommandGetCatalogs
        from_reader(Arrow::Flight::Protobuf::SliceReader.new(bytes))
      end
    end

    # Flight SQL metadata command listing database schemas matching optional catalog and pattern filters.
    struct CommandGetDbSchemas
      # Optional exact catalog name filter.
      getter catalog : String?
      # Optional SQL `LIKE` pattern filtering schema names.
      getter db_schema_filter_pattern : String?

      # Creates a `CommandGetDbSchemas` with optional `catalog` and `db_schema_filter_pattern`.
      def initialize(@catalog : String? = nil, @db_schema_filter_pattern : String? = nil)
      end

      # Encodes this message onto Protobuf writer `w`.
      def encode_to(w : Arrow::Flight::Protobuf::FastWriterRef) : Nil
        if c = @catalog
          w.write_string_field(1, c, emit_empty: true)
        end
        if p = @db_schema_filter_pattern
          w.write_string_field(2, p, emit_empty: true)
        end
      end

      # Serializes this message to Protobuf wire bytes.
      def to_protobuf : Bytes
        Arrow::Flight::Protobuf.encode_fast { |w| encode_to(w) }
      end

      # Decodes a `CommandGetDbSchemas` from Protobuf `SliceReader` `r`.
      def self.from_reader(r : Arrow::Flight::Protobuf::SliceReader) : CommandGetDbSchemas
        catalog : String? = nil
        pattern : String? = nil
        r.each_field(len: {1, 2}) do |fn, wt|
          case fn
          when 1 then catalog = r.read_string
          when 2 then pattern = r.read_string
          else        r.skip(wt)
          end
        end
        new(catalog, pattern)
      end

      # Decodes a `CommandGetDbSchemas` from Protobuf wire `bytes`.
      def self.from_protobuf(bytes : Bytes) : CommandGetDbSchemas
        from_reader(Arrow::Flight::Protobuf::SliceReader.new(bytes))
      end
    end

    # Flight SQL metadata command listing tables matching optional catalog, schema, name, and type filters.
    struct CommandGetTables
      # Optional exact catalog name filter.
      getter catalog : String?
      # Optional SQL `LIKE` pattern filtering schema names.
      getter db_schema_filter_pattern : String?
      # Optional SQL `LIKE` pattern filtering table names.
      getter table_name_filter_pattern : String?
      # Table types to include (e.g. `["TABLE", "VIEW"]`); empty matches all types.
      getter table_types : Array(String)
      # Whether the response should include the serialized `table_schema` column.
      getter include_schema : Bool

      # Creates a `CommandGetTables` filter command.
      def initialize(
        @catalog : String? = nil,
        @db_schema_filter_pattern : String? = nil,
        @table_name_filter_pattern : String? = nil,
        @table_types : Array(String) = [] of String,
        @include_schema : Bool = false,
      )
      end

      # Returns `true` if the `table_schema` IPC column was requested.
      def include_schema? : Bool
        @include_schema
      end

      # Encodes this message onto Protobuf writer `w`.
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

      # Serializes this message to Protobuf wire bytes.
      def to_protobuf : Bytes
        Arrow::Flight::Protobuf.encode_fast { |w| encode_to(w) }
      end

      # Decodes a `CommandGetTables` from Protobuf `SliceReader` `r`.
      def self.from_reader(r : Arrow::Flight::Protobuf::SliceReader) : CommandGetTables
        catalog : String? = nil
        schema_pat : String? = nil
        table_pat : String? = nil
        types = [] of String
        inc_schema = false
        r.each_field(len: {1, 2, 3, 4}, varint: {5}) do |fn, wt|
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

      # Decodes a `CommandGetTables` from Protobuf wire `bytes`.
      def self.from_protobuf(bytes : Bytes) : CommandGetTables
        from_reader(Arrow::Flight::Protobuf::SliceReader.new(bytes))
      end
    end

    # Flight SQL metadata command listing supported table types (e.g. `"TABLE"`, `"VIEW"`).
    struct CommandGetTableTypes
      # Creates a `CommandGetTableTypes` command.
      def initialize
      end

      # Encodes this empty message onto Protobuf writer `w`.
      def encode_to(w : Arrow::Flight::Protobuf::FastWriterRef) : Nil
      end

      # Serializes this empty message to Protobuf wire bytes (`Bytes.empty`).
      def to_protobuf : Bytes
        Bytes.empty
      end

      # Decodes a `CommandGetTableTypes` from Protobuf `SliceReader` `r`.
      def self.from_reader(r : Arrow::Flight::Protobuf::SliceReader) : CommandGetTableTypes
        r.each_field { |_fn, wt| r.skip(wt) }
        new
      end

      # Decodes a `CommandGetTableTypes` from Protobuf wire `bytes`.
      def self.from_protobuf(bytes : Bytes) : CommandGetTableTypes
        from_reader(Arrow::Flight::Protobuf::SliceReader.new(bytes))
      end
    end

    # Flight SQL metadata command requesting server capability values for specific `SqlInfo` IDs.
    struct CommandGetSqlInfo
      # `SqlInfo` enum IDs to query (empty requests all server capabilities).
      getter info : Array(UInt32)

      # Creates a `CommandGetSqlInfo` requesting the given `info` IDs.
      def initialize(@info : Array(UInt32) = [] of UInt32)
      end

      # Encodes this message onto Protobuf writer `w`.
      def encode_to(w : Arrow::Flight::Protobuf::FastWriterRef) : Nil
        return if @info.empty?
        # Proto3 repeated uint32 uses packed length-delimited varint encoding,
        # preserving 0_u32 (SqlInfo::FLIGHT_SQL_SERVER_NAME).
        w.write_message(1) do
          @info.each { |id| w.write_varint(id.to_u64) }
        end
      end

      # Serializes this message to Protobuf wire bytes.
      def to_protobuf : Bytes
        return Bytes.empty if @info.empty?
        Arrow::Flight::Protobuf.encode_fast { |w| encode_to(w) }
      end

      # Decodes a `CommandGetSqlInfo` from Protobuf `SliceReader` `r`.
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

      # Decodes a `CommandGetSqlInfo` from Protobuf wire `bytes`.
      def self.from_protobuf(bytes : Bytes) : CommandGetSqlInfo
        from_reader(Arrow::Flight::Protobuf::SliceReader.new(bytes))
      end
    end

    # Canonical Arrow `Schema` definitions for Flight SQL metadata result streams.
    #
    # ```
    # schema = Arrow::FlightSql::FlightSqlSchemas.get_tables(include_schema: true)
    # schema.fields.map(&.name) # => ["catalog_name", "db_schema_name", "table_name", "table_type", "table_schema"]
    # ```
    module FlightSqlSchemas
      extend self

      # Result schema for `CommandGetCatalogs` (`catalog_name`).
      GET_CATALOGS = Arrow::Schema.new([
        Arrow::Field.new("catalog_name", Arrow::DataType.utf8_view, nullable: false),
      ])

      # Result schema for `CommandGetDbSchemas` (`catalog_name`, `db_schema_name`).
      GET_DB_SCHEMAS = Arrow::Schema.new([
        Arrow::Field.new("catalog_name", Arrow::DataType.utf8_view, nullable: true),
        Arrow::Field.new("db_schema_name", Arrow::DataType.utf8_view, nullable: false),
      ])

      # Result schema for `CommandGetTables` without `table_schema`.
      GET_TABLES_NO_SCHEMA = Arrow::Schema.new([
        Arrow::Field.new("catalog_name", Arrow::DataType.utf8_view, nullable: true),
        Arrow::Field.new("db_schema_name", Arrow::DataType.utf8_view, nullable: true),
        Arrow::Field.new("table_name", Arrow::DataType.utf8_view, nullable: false),
        Arrow::Field.new("table_type", Arrow::DataType.utf8_view, nullable: false),
      ])

      # Result schema for `CommandGetTables` with the serialized IPC `table_schema` column.
      GET_TABLES_WITH_SCHEMA = Arrow::Schema.new([
        Arrow::Field.new("catalog_name", Arrow::DataType.utf8_view, nullable: true),
        Arrow::Field.new("db_schema_name", Arrow::DataType.utf8_view, nullable: true),
        Arrow::Field.new("table_name", Arrow::DataType.utf8_view, nullable: false),
        Arrow::Field.new("table_type", Arrow::DataType.utf8_view, nullable: false),
        Arrow::Field.new("table_schema", Arrow::DataType.binary_view, nullable: false),
      ])

      # Result schema for `CommandGetTableTypes` (`table_type`).
      GET_TABLE_TYPES = Arrow::Schema.new([
        Arrow::Field.new("table_type", Arrow::DataType.utf8_view, nullable: false),
      ])

      # Result schema for `CommandGetSqlInfo` (`info_name`, `value`); see `InfoValues`.
      GET_SQL_INFO = Arrow::Schema.new([
        Arrow::Field.new("info_name", Arrow::DataType.uint32, nullable: false),
        Arrow::Field.new("value", InfoValues.union_type("bigint_value", nullable: false), nullable: false),
      ])

      # Returns the canonical `CommandGetCatalogs` result schema.
      def get_catalogs : Arrow::Schema
        GET_CATALOGS
      end

      # Returns the canonical `CommandGetDbSchemas` result schema.
      def get_db_schemas : Arrow::Schema
        GET_DB_SCHEMAS
      end

      # Returns the canonical `CommandGetTables` result schema, optionally including `table_schema`.
      def get_tables(include_schema : Bool = false) : Arrow::Schema
        include_schema ? GET_TABLES_WITH_SCHEMA : GET_TABLES_NO_SCHEMA
      end

      # Returns the canonical `CommandGetTableTypes` result schema.
      def get_table_types : Arrow::Schema
        GET_TABLE_TYPES
      end

      # Returns the canonical `CommandGetSqlInfo` result schema.
      def get_sql_info : Arrow::Schema
        GET_SQL_INFO
      end
    end
  end
end
