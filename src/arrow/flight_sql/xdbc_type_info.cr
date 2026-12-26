require "arrow-array"

module Arrow
  module FlightSql
    # Describes a data type of the server in the terms of ODBC and JDBC: a row of
    # `FlightSqlSchemas::GET_XDBC_TYPE_INFO`.
    #
    # ```
    # Arrow::FlightSql::XdbcTypeInfo.new("VARCHAR", 12, literal_prefix: "'", literal_suffix: "'", create_params: ["length"])
    # ```
    struct XdbcTypeInfo
      # Name of the type, such as `"VARCHAR"`.
      getter type_name : String
      # XDBC code of the type.
      getter data_type : Int32
      # Maximum length or precision.
      getter column_size : Int32?
      # What a literal of the type starts with.
      getter literal_prefix : String?
      # What a literal of the type ends with.
      getter literal_suffix : String?
      # Parameters of the type in a column definition, such as `"length"`.
      getter create_params : Array(String)?
      # 0 if columns of the type cannot be null, 1 if they can, 2 if that is unknown.
      getter nullable : Int32
      # Whether comparisons distinguish between upper and lower case.
      getter? case_sensitive : Bool
      # 0 if `WHERE` clauses cannot use the type, 1 only with `LIKE`, 2 except with `LIKE`, 3 if
      # they can.
      getter searchable : Int32
      # Whether the type is unsigned, or `nil` if it is not numeric.
      getter? unsigned_attribute : Bool?
      # Whether the type has a fixed precision and scale, as money types do.
      getter? fixed_prec_scale : Bool
      # Whether the server assigns values to columns of the type.
      getter? auto_increment : Bool?
      # Name of the type in the server's language.
      getter local_type_name : String?
      # Smallest scale.
      getter minimum_scale : Int32?
      # Largest scale.
      getter maximum_scale : Int32?
      # XDBC code of the SQL data type, which differs from `#data_type` for dates and intervals.
      getter sql_data_type : Int32
      # Subtype code of date, time and interval types.
      getter datetime_subcode : Int32?
      # Base of `#column_size` and the scales.
      getter num_prec_radix : Int32?
      # Precision of the leading field of an interval.
      getter interval_precision : Int32?

      # Creates an `XdbcTypeInfo`.
      def initialize(
        @type_name : String,
        @data_type : Int32,
        *,
        @column_size : Int32? = nil,
        @literal_prefix : String? = nil,
        @literal_suffix : String? = nil,
        @create_params : Array(String)? = nil,
        @nullable : Int32 = 1,
        @case_sensitive : Bool = false,
        @searchable : Int32 = 3,
        @unsigned_attribute : Bool? = nil,
        @fixed_prec_scale : Bool = false,
        @auto_increment : Bool? = nil,
        @local_type_name : String? = nil,
        @minimum_scale : Int32? = nil,
        @maximum_scale : Int32? = nil,
        sql_data_type : Int32? = nil,
        @datetime_subcode : Int32? = nil,
        @num_prec_radix : Int32? = nil,
        @interval_precision : Int32? = nil,
      )
        @sql_data_type = sql_data_type || @data_type
      end

      # Returns a stream of `types` with the schema `FlightSqlSchemas::GET_XDBC_TYPE_INFO`.
      def self.stream(types : Array(XdbcTypeInfo), pool : Arrow::MemoryPool = Arrow::MemoryPool.default) : Arrow::BatchStream
        schema = FlightSqlSchemas.get_xdbc_type_info
        return Arrow::SingleBatchStream.new(schema, nil) if types.empty?
        columns = [] of Arrow::ColumnArray
        begin
          columns << text(types.map(&.type_name.as(String?)), pool)
          columns << integers(types.map(&.data_type.as(Int32?)), pool)
          columns << integers(types.map(&.column_size), pool)
          columns << text(types.map(&.literal_prefix), pool)
          columns << text(types.map(&.literal_suffix), pool)
          columns << InfoValues.string_lists(types.map(&.create_params), pool, schema[5].data_type)
          columns << integers(types.map(&.nullable.as(Int32?)), pool)
          columns << booleans(types.map(&.case_sensitive?.as(Bool?)), pool)
          columns << integers(types.map(&.searchable.as(Int32?)), pool)
          columns << booleans(types.map(&.unsigned_attribute?), pool)
          columns << booleans(types.map(&.fixed_prec_scale?.as(Bool?)), pool)
          columns << booleans(types.map(&.auto_increment?), pool)
          columns << text(types.map(&.local_type_name), pool)
          columns << integers(types.map(&.minimum_scale), pool)
          columns << integers(types.map(&.maximum_scale), pool)
          columns << integers(types.map(&.sql_data_type.as(Int32?)), pool)
          columns << integers(types.map(&.datetime_subcode), pool)
          columns << integers(types.map(&.num_prec_radix), pool)
          columns << integers(types.map(&.interval_precision), pool)
          Arrow::SingleBatchStream.new(schema, Arrow::RecordBatch.new(schema, columns))
        rescue ex
          columns.each(&.release)
          raise ex
        end
      end

      private def self.text(values : Array(String?), pool : Arrow::MemoryPool) : Arrow::ColumnArray
        Arrow::Utf8ViewArray.from_nullable(values, pool: pool)
      end

      private def self.integers(values : Array(Int32?), pool : Arrow::MemoryPool) : Arrow::ColumnArray
        Arrow::Int32Array.from_nullable(values, pool: pool)
      end

      private def self.booleans(values : Array(Bool?), pool : Arrow::MemoryPool) : Arrow::ColumnArray
        Arrow::BooleanArray.from_nullable(values, pool: pool)
      end

      # Collects the types that `stream`, such as the one of `Client#get_xdbc_type_info`,
      # describes, and closes it. Columns are found by name; those that servers may leave null
      # may also be missing.
      def self.read(stream : Arrow::BatchStream) : Array(XdbcTypeInfo)
        types = [] of XdbcTypeInfo
        begin
          while batch = stream.next_batch
            begin
              batch.row_count.times { |row| types << from_row(batch, row) }
            ensure
              batch.release
            end
          end
        ensure
          stream.close
        end
        types
      end

      private def self.from_row(batch : Arrow::RecordBatch, row : Int32) : XdbcTypeInfo
        params = value?(batch, "create_params", row)
        new(
          value?(batch, "type_name", row).as?(String) || raise(Arrow::Error.new("XDBC type info without type_name")),
          integer?(batch, "data_type", row) || raise(Arrow::Error.new("XDBC type info without data_type")),
          column_size: integer?(batch, "column_size", row),
          literal_prefix: value?(batch, "literal_prefix", row).as?(String),
          literal_suffix: value?(batch, "literal_suffix", row).as?(String),
          create_params: params.as?(Array(String)),
          nullable: integer?(batch, "nullable", row) || 2,
          case_sensitive: value?(batch, "case_sensitive", row).as?(Bool) || false,
          searchable: integer?(batch, "searchable", row) || 0,
          unsigned_attribute: value?(batch, "unsigned_attribute", row).as?(Bool),
          fixed_prec_scale: value?(batch, "fixed_prec_scale", row).as?(Bool) || false,
          auto_increment: value?(batch, "auto_increment", row).as?(Bool),
          local_type_name: value?(batch, "local_type_name", row).as?(String),
          minimum_scale: integer?(batch, "minimum_scale", row),
          maximum_scale: integer?(batch, "maximum_scale", row),
          sql_data_type: integer?(batch, "sql_data_type", row),
          datetime_subcode: integer?(batch, "datetime_subcode", row),
          num_prec_radix: integer?(batch, "num_prec_radix", row),
          interval_precision: integer?(batch, "interval_precision", row),
        )
      end

      private def self.value?(batch : Arrow::RecordBatch, name : String, row : Int32) : InfoValue?
        batch.schema.index_of?(name).try { |index| InfoValues.value?(batch[index], row) }
      end

      private def self.integer?(batch : Arrow::RecordBatch, name : String, row : Int32) : Int32?
        value?(batch, name, row).as?(Int32)
      end
    end
  end
end
