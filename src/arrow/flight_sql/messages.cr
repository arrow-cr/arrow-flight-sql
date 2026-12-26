require "./protocol"

module Arrow
  module FlightSql
    {% for name in %w(
                     CommandGetPrimaryKeys CommandGetExportedKeys CommandGetImportedKeys CommandGetCrossReference
                     CommandGetXdbcTypeInfo CommandStatementIngest
                     ActionBeginTransactionRequest ActionBeginTransactionResult ActionEndTransactionRequest
                     ActionBeginSavepointRequest ActionBeginSavepointResult ActionEndSavepointRequest
                     ActionCreatePreparedSubstraitPlanRequest
                   ) %}
      # `google.protobuf.Any` type URL for `{{name.id}}`.
      TYPE_URL_{{name.underscore.upcase.gsub(/_REQUEST$/, "_REQ").gsub(/_RESULT$/, "_RES").id}} = "#{FLIGHT_SQL_TYPE_URL_PREFIX}{{name.id}}"
    {% end %}

    # Flight `DoAction` name for beginning a transaction.
    ACTION_BEGIN_TRANSACTION = "BeginTransaction"
    # Flight `DoAction` name for committing or rolling back a transaction.
    ACTION_END_TRANSACTION = "EndTransaction"
    # Flight `DoAction` name for creating a savepoint in a transaction.
    ACTION_BEGIN_SAVEPOINT = "BeginSavepoint"
    # Flight `DoAction` name for releasing or rolling back to a savepoint.
    ACTION_END_SAVEPOINT = "EndSavepoint"
    # Flight `DoAction` name for preparing a Substrait plan.
    ACTION_CREATE_PREPARED_SUBSTRAIT_PLAN = "CreatePreparedSubstraitPlan"
    # Flight `DoAction` name for extending the expiration time of a `FlightEndpoint`.
    ACTION_RENEW_FLIGHT_ENDPOINT = "RenewFlightEndpoint"

    # Defines a Protobuf message whose `fields` are declared as `name : Type = field_number`.
    # Fields of a nilable type are `optional`: present even if empty.
    private macro protobuf_message(name, *fields)
      # {{@caller.first.doc_comment}}
      struct {{name}}
        {% for field in fields %}
          # Field {{field.value}} of the message.
          getter {{field.var}} : {{field.type}}
        {% end %}

        # Creates a `{{name}}`.
        def initialize(
          {% for field in fields %}
            @{{field.var}} : {{field.type}}{% if fields.all?(&.type.resolve.nilable?) %} = nil{% end %},
          {% end %}
        )
        end

        # Encodes this message onto Protobuf writer `w`.
        def encode_to(w : Arrow::Flight::Protobuf::FastWriterRef) : Nil
          {% for field in fields %}
            {% type = field.type.resolve %}
            unless (value = @{{field.var}}).nil?
              {% if type.union_types.includes?(String) %}
                w.write_string_field({{field.value}}, value, emit_empty: {{type.nilable?}})
              {% elsif type.union_types.includes?(Bytes) %}
                w.write_bytes_field({{field.value}}, value, emit_empty: {{type.nilable?}})
              {% elsif type.union_types.includes?(Int32) %}
                w.write_int32_field({{field.value}}, value, emit_default: {{type.nilable?}})
              {% else %}
                w.write_int32_field({{field.value}}, value.value)
              {% end %}
            end
          {% end %}
        end

        # Serializes this message to Protobuf wire bytes.
        def to_protobuf : Bytes
          Arrow::Flight::Protobuf.encode_fast { |w| encode_to(w) }
        end

        # Decodes a `{{name}}` from Protobuf `SliceReader` `r`.
        def self.from_reader(r : Arrow::Flight::Protobuf::SliceReader) : {{name}}
          {% for field in fields %}
            {% type = field.type.resolve %}
            field_{{field.var}} : {{field.type}} = {% if type.nilable? %}nil{% elsif type == String %}""{% elsif type == Bytes %}Bytes.empty{% else %}{{type}}.new(0){% end %}
          {% end %}
          {% bytes = fields.select { |field| [String, Bytes].any? { |type| field.type.resolve.union_types.includes?(type.resolve) } } %}
          {% numbers = fields.reject { |field| bytes.includes?(field) } %}
          r.each_field(
            {% unless bytes.empty? %}len: { {{bytes.map(&.value).splat}} },{% end %}
            {% unless numbers.empty? %}varint: { {{numbers.map(&.value).splat}} },{% end %}
          ) do |field_number, wire_type|
            case field_number
            {% for field in fields %}
              {% type = field.type.resolve %}
              when {{field.value}}
                field_{{field.var}} = {% if type.union_types.includes?(String) %}r.read_string
                {% elsif type.union_types.includes?(Bytes) %}r.read_bytes
                {% elsif type.union_types.includes?(Int32) %}r.read_int32
                {% else %}{{type}}.from_value?(r.read_int32) || {{type}}.new(0){% end %}
            {% end %}
            else r.skip(wire_type)
            end
          end
          new({% for field in fields %} field_{{field.var}}, {% end %})
        end

        # Decodes a `{{name}}` from Protobuf wire `bytes`.
        def self.from_protobuf(bytes : Bytes) : {{name}}
          from_reader(Arrow::Flight::Protobuf::SliceReader.new(bytes))
        end
      end
    end

    # What `EndTransaction` does with the changes of the transaction.
    enum EndTransaction : Int32
      Unspecified = 0
      Commit      = 1
      Rollback    = 2
    end

    # What `EndSavepoint` does with the changes made since the savepoint.
    enum EndSavepoint : Int32
      Unspecified = 0
      # Forgets the savepoint, keeping the changes.
      Release = 1
      # Undoes the changes.
      Rollback = 2
    end

    # Flight SQL metadata command listing the primary key columns of `table`.
    protobuf_message CommandGetPrimaryKeys, catalog : String? = 1, db_schema : String? = 2, table : String = 3

    # Flight SQL metadata command listing the foreign keys that refer to the primary key of `table`.
    protobuf_message CommandGetExportedKeys, catalog : String? = 1, db_schema : String? = 2, table : String = 3

    # Flight SQL metadata command listing the foreign keys of `table`.
    protobuf_message CommandGetImportedKeys, catalog : String? = 1, db_schema : String? = 2, table : String = 3

    # Flight SQL metadata command listing the foreign keys of `fk_table` that refer to the primary
    # key of `pk_table`.
    protobuf_message(CommandGetCrossReference,
      pk_catalog : String? = 1, pk_db_schema : String? = 2, pk_table : String = 3,
      fk_catalog : String? = 4, fk_db_schema : String? = 5, fk_table : String = 6)

    # Flight SQL metadata command describing the data types of the server, or only the one with the
    # XDBC code `data_type`.
    protobuf_message CommandGetXdbcTypeInfo, data_type : Int32? = 1

    # Result of the `BeginTransaction` action.
    protobuf_message ActionBeginTransactionResult, transaction_id : Bytes = 1

    # Request of the `EndTransaction` action.
    protobuf_message ActionEndTransactionRequest, transaction_id : Bytes = 1, action : EndTransaction = 2

    # Request of the `BeginSavepoint` action.
    protobuf_message ActionBeginSavepointRequest, transaction_id : Bytes = 1, name : String = 2

    # Result of the `BeginSavepoint` action.
    protobuf_message ActionBeginSavepointResult, savepoint_id : Bytes = 1

    # Request of the `EndSavepoint` action.
    protobuf_message ActionEndSavepointRequest, savepoint_id : Bytes = 1, action : EndSavepoint = 2

    # Request of the `CreatePreparedSubstraitPlan` action.
    struct ActionCreatePreparedSubstraitPlanRequest
      # Plan to prepare.
      getter plan : SubstraitPlan
      # Transaction the prepared statement belongs to.
      getter transaction_id : Bytes?

      # Creates an `ActionCreatePreparedSubstraitPlanRequest`.
      def initialize(@plan : SubstraitPlan, @transaction_id : Bytes? = nil)
      end

      # Encodes this message onto Protobuf writer `w`.
      def encode_to(w : Arrow::Flight::Protobuf::FastWriterRef) : Nil
        # Field numbers are those of `CommandStatementSubstraitPlan`
        CommandStatementSubstraitPlan.new(@plan, @transaction_id).encode_to(w)
      end

      # Serializes this message to Protobuf wire bytes.
      def to_protobuf : Bytes
        Arrow::Flight::Protobuf.encode_fast { |w| encode_to(w) }
      end

      # Decodes an `ActionCreatePreparedSubstraitPlanRequest` from Protobuf wire `bytes`.
      def self.from_protobuf(bytes : Bytes) : ActionCreatePreparedSubstraitPlanRequest
        message = CommandStatementSubstraitPlan.from_protobuf(bytes)
        new(message.plan || SubstraitPlan.new, message.transaction_id)
      end
    end

    # What `CommandStatementIngest` does if the table does not exist.
    enum TableNotExistOption : Int32
      Unspecified = 0
      Create      = 1
      Fail        = 2
    end

    # What `CommandStatementIngest` does if the table already exists.
    enum TableExistsOption : Int32
      Unspecified = 0
      Fail        = 1
      Append      = 2
      Replace     = 3
    end

    # Flight SQL command bulk-loading the uploaded record batches into a table.
    #
    # ```
    # cmd = Arrow::FlightSql::CommandStatementIngest.new(
    #   "events",
    #   if_not_exist: Arrow::FlightSql::TableNotExistOption::Create,
    #   if_exists: Arrow::FlightSql::TableExistsOption::Append,
    # )
    # ```
    struct CommandStatementIngest
      # Target table.
      getter table : String
      # What to do if the table does not exist.
      getter if_not_exist : TableNotExistOption
      # What to do if the table exists.
      getter if_exists : TableExistsOption
      # Database schema of the table, or `nil` for the default one.
      getter schema : String?
      # Catalog of the table, or `nil` for the default one.
      getter catalog : String?
      # Whether to use a temporary table.
      getter? temporary : Bool
      # Transaction to load the data in.
      getter transaction_id : Bytes?
      # Backend-specific options.
      getter options : Hash(String, String)

      # Creates a `CommandStatementIngest`.
      def initialize(
        @table : String,
        @if_not_exist : TableNotExistOption = TableNotExistOption::Unspecified,
        @if_exists : TableExistsOption = TableExistsOption::Unspecified,
        @schema : String? = nil,
        @catalog : String? = nil,
        @temporary : Bool = false,
        @transaction_id : Bytes? = nil,
        @options : Hash(String, String) = {} of String => String,
      )
      end

      # Encodes this message onto Protobuf writer `w`.
      def encode_to(w : Arrow::Flight::Protobuf::FastWriterRef) : Nil
        w.write_message(1) do
          w.write_int32_field(1, @if_not_exist.value)
          w.write_int32_field(2, @if_exists.value)
        end
        w.write_string_field(2, @table)
        @schema.try { |name| w.write_string_field(3, name, emit_empty: true) }
        @catalog.try { |name| w.write_string_field(4, name, emit_empty: true) }
        w.write_bool_field(5, @temporary)
        @transaction_id.try { |id| w.write_bytes_field(6, id, emit_empty: true) }
        @options.each do |key, value|
          w.write_message(1000) do
            w.write_string_field(1, key)
            w.write_string_field(2, value)
          end
        end
      end

      # Serializes this message to Protobuf wire bytes.
      def to_protobuf : Bytes
        Arrow::Flight::Protobuf.encode_fast { |w| encode_to(w) }
      end

      # Decodes a `CommandStatementIngest` from Protobuf wire `bytes`.
      def self.from_protobuf(bytes : Bytes) : CommandStatementIngest
        table = ""
        if_not_exist = TableNotExistOption::Unspecified
        if_exists = TableExistsOption::Unspecified
        schema : String? = nil
        catalog : String? = nil
        temporary = false
        transaction_id : Bytes? = nil
        options = {} of String => String
        r = Arrow::Flight::Protobuf::SliceReader.new(bytes)
        r.each_field(len: {1, 2, 3, 4, 6, 1000}, varint: {5}) do |field, wire_type|
          case field
          when 1
            definition = r.read_sub_reader
            definition.each_field(varint: {1, 2}) do |option, option_type|
              case option
              when 1 then if_not_exist = TableNotExistOption.from_value?(definition.read_int32) || TableNotExistOption::Unspecified
              when 2 then if_exists = TableExistsOption.from_value?(definition.read_int32) || TableExistsOption::Unspecified
              else        definition.skip(option_type)
              end
            end
          when    2 then table = r.read_string
          when    3 then schema = r.read_string
          when    4 then catalog = r.read_string
          when    5 then temporary = r.read_bool
          when    6 then transaction_id = r.read_bytes
          when 1000 then read_option(r.read_sub_reader, options)
          else           r.skip(wire_type)
          end
        end
        new(table, if_not_exist, if_exists, schema, catalog, temporary, transaction_id, options)
      end

      private def self.read_option(entry : Arrow::Flight::Protobuf::SliceReader, options : Hash(String, String)) : Nil
        key = value = ""
        entry.each_field(len: {1, 2}) do |field, wire_type|
          case field
          when 1 then key = entry.read_string
          when 2 then value = entry.read_string
          else        entry.skip(wire_type)
          end
        end
        options[key] = value
      end
    end

    # What a foreign key does when the referenced row is updated or deleted: the `update_rule` and
    # `delete_rule` columns of `FlightSqlSchemas::GET_IMPORTED_KEYS`.
    enum UpdateDeleteRules : UInt8
      Cascade    = 0
      Restrict   = 1
      SetNull    = 2
      NoAction   = 3
      SetDefault = 4
    end

    module FlightSqlSchemas
      # Result schema for `CommandGetPrimaryKeys`.
      GET_PRIMARY_KEYS = Arrow::Schema.new([
        Arrow::Field.new("catalog_name", Arrow::DataType.utf8_view, nullable: true),
        Arrow::Field.new("db_schema_name", Arrow::DataType.utf8_view, nullable: true),
        Arrow::Field.new("table_name", Arrow::DataType.utf8_view, nullable: false),
        Arrow::Field.new("column_name", Arrow::DataType.utf8_view, nullable: false),
        Arrow::Field.new("key_name", Arrow::DataType.utf8_view, nullable: true),
        Arrow::Field.new("key_sequence", Arrow::DataType.int32, nullable: false),
      ])

      # Result schema for `CommandGetImportedKeys`, `CommandGetExportedKeys` and
      # `CommandGetCrossReference`.
      GET_IMPORTED_KEYS = Arrow::Schema.new([
        Arrow::Field.new("pk_catalog_name", Arrow::DataType.utf8_view, nullable: true),
        Arrow::Field.new("pk_db_schema_name", Arrow::DataType.utf8_view, nullable: true),
        Arrow::Field.new("pk_table_name", Arrow::DataType.utf8_view, nullable: false),
        Arrow::Field.new("pk_column_name", Arrow::DataType.utf8_view, nullable: false),
        Arrow::Field.new("fk_catalog_name", Arrow::DataType.utf8_view, nullable: true),
        Arrow::Field.new("fk_db_schema_name", Arrow::DataType.utf8_view, nullable: true),
        Arrow::Field.new("fk_table_name", Arrow::DataType.utf8_view, nullable: false),
        Arrow::Field.new("fk_column_name", Arrow::DataType.utf8_view, nullable: false),
        Arrow::Field.new("key_sequence", Arrow::DataType.int32, nullable: false),
        Arrow::Field.new("fk_key_name", Arrow::DataType.utf8_view, nullable: true),
        Arrow::Field.new("pk_key_name", Arrow::DataType.utf8_view, nullable: true),
        Arrow::Field.new("update_rule", Arrow::DataType.uint8, nullable: false),
        Arrow::Field.new("delete_rule", Arrow::DataType.uint8, nullable: false),
      ])

      # Result schema for `CommandGetXdbcTypeInfo`.
      GET_XDBC_TYPE_INFO = Arrow::Schema.new([
        Arrow::Field.new("type_name", Arrow::DataType.utf8_view, nullable: false),
        Arrow::Field.new("data_type", Arrow::DataType.int32, nullable: false),
        Arrow::Field.new("column_size", Arrow::DataType.int32, nullable: true),
        Arrow::Field.new("literal_prefix", Arrow::DataType.utf8_view, nullable: true),
        Arrow::Field.new("literal_suffix", Arrow::DataType.utf8_view, nullable: true),
        Arrow::Field.new("create_params", Arrow::DataType.list(Arrow::Field.new("item", Arrow::DataType.utf8_view, nullable: false)), nullable: true),
        Arrow::Field.new("nullable", Arrow::DataType.int32, nullable: false),
        Arrow::Field.new("case_sensitive", Arrow::DataType.boolean, nullable: false),
        Arrow::Field.new("searchable", Arrow::DataType.int32, nullable: false),
        Arrow::Field.new("unsigned_attribute", Arrow::DataType.boolean, nullable: true),
        Arrow::Field.new("fixed_prec_scale", Arrow::DataType.boolean, nullable: false),
        Arrow::Field.new("auto_increment", Arrow::DataType.boolean, nullable: true),
        Arrow::Field.new("local_type_name", Arrow::DataType.utf8_view, nullable: true),
        Arrow::Field.new("minimum_scale", Arrow::DataType.int32, nullable: true),
        Arrow::Field.new("maximum_scale", Arrow::DataType.int32, nullable: true),
        Arrow::Field.new("sql_data_type", Arrow::DataType.int32, nullable: false),
        Arrow::Field.new("datetime_subcode", Arrow::DataType.int32, nullable: true),
        Arrow::Field.new("num_prec_radix", Arrow::DataType.int32, nullable: true),
        Arrow::Field.new("interval_precision", Arrow::DataType.int32, nullable: true),
      ])

      # Returns the canonical `CommandGetPrimaryKeys` result schema.
      def get_primary_keys : Arrow::Schema
        GET_PRIMARY_KEYS
      end

      # Returns the canonical result schema of the commands describing foreign keys.
      def get_imported_keys : Arrow::Schema
        GET_IMPORTED_KEYS
      end

      # Returns the canonical `CommandGetXdbcTypeInfo` result schema.
      def get_xdbc_type_info : Arrow::Schema
        GET_XDBC_TYPE_INFO
      end
    end
  end
end
