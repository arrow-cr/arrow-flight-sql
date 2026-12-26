require "arrow-array"

module Arrow
  module FlightSql
    # A value describing a server: a member of the dense union that `CommandGetSqlInfo` and ADBC's
    # `AdbcConnectionGetInfo` use.
    alias InfoValue = String | Bool | Int64 | Int32 | Array(String) | Hash(Int32, Array(Int32))

    # Converts between `InfoValue`s and `Arrow::UnionArray`s.
    #
    # ```
    # stream = Arrow::FlightSql::InfoValues.stream(Arrow::FlightSql::FlightSqlSchemas.get_sql_info, {
    #   Arrow::FlightSql::SqlInfo::FLIGHT_SQL_SERVER_NAME => "My server",
    #   Arrow::FlightSql::SqlInfo::FLIGHT_SQL_SERVER_SQL  => true,
    # })
    # ```
    module InfoValues
      extend self

      # The dense union of all possible values. ADBC calls the 64-bit member `int64_value` and has
      # nullable members, Flight SQL calls it `bigint_value` and has none.
      def union_type(bigint_name : String, nullable : Bool) : Arrow::DataType
        Arrow::DataType.union([
          Arrow::Field.new("string_value", Arrow::DataType.utf8_view, nullable),
          Arrow::Field.new("bool_value", Arrow::DataType.boolean, nullable),
          Arrow::Field.new(bigint_name, Arrow::DataType.int64, nullable),
          Arrow::Field.new("int32_bitmask", Arrow::DataType.int32, nullable),
          Arrow::Field.new("string_list", Arrow::DataType.list(Arrow::DataType.utf8_view), nullable),
          Arrow::Field.new("int32_to_int32_list_map", Arrow::DataType.map(Arrow::DataType.int32, Arrow::DataType.list(Arrow::DataType.int32)), nullable),
        ], Arrow::UnionMode::Dense)
      end

      # Returns a stream of `schema`, whose columns are a `uint32` code and a union made by
      # `#union_type`, with the entries of `info` named by `codes`, or all of them if there are
      # none.
      def stream(
        schema : Arrow::Schema,
        info : Hash(UInt32, _),
        codes : Array(UInt32)? = nil,
        pool : Arrow::MemoryPool = Arrow::MemoryPool.default,
      ) : Arrow::BatchStream
        selected = {} of UInt32 => InfoValue
        (codes.nil? || codes.empty? ? info.keys : codes).each do |code|
          selected[code] = info[code].as(InfoValue) if info.has_key?(code)
        end
        return Arrow::SingleBatchStream.new(schema, nil) if selected.empty?
        columns = [] of Arrow::ColumnArray
        begin
          columns << Arrow::UInt32Array.from_values(selected.keys, pool: pool)
          columns << build(schema[1].data_type, selected.values, pool)
          Arrow::SingleBatchStream.new(schema, Arrow::RecordBatch.new(schema, columns))
        rescue ex
          columns.each(&.release)
          raise ex
        end
      end

      # Builds an array of `type`, a union made by `#union_type`.
      def build(type : Arrow::DataType, values : Array(InfoValue), pool : Arrow::MemoryPool = Arrow::MemoryPool.default) : Arrow::UnionArray
        builder = Arrow::UnionArrayBuilder.new(type, values.size, pool)
        begin
          values.each do |value|
            builder.append(case value
            in String                    then 0
            in Bool                      then 1
            in Int64                     then 2
            in Int32                     then 3
            in Array(String)             then 4
            in Hash(Int32, Array(Int32)) then 5
            end)
          end
          Arrow::Handles.collect do |handles|
            children = [
              Arrow::Utf8ViewArray.from_values(values.select(String), pool: pool),
              Arrow::BooleanArray.from_values(values.select(Bool), pool: pool),
              Arrow::Int64Array.from_values(values.select(Int64), pool: pool),
              Arrow::Int32Array.from_values(values.select(Int32), pool: pool),
              string_lists(values.select(Array(String)).map(&.as(Array(String)?)), pool),
              maps(values.select(Hash(Int32, Array(Int32))), type.child_types.not_nil![5], pool),
            ] of Arrow::ColumnArray
            children.each { |child| handles.add(child) }
            builder.finish(children)
          end
        ensure
          builder.release
        end
      end

      # :nodoc:
      def string_lists(
        lists : Array(Array(String)?),
        pool : Arrow::MemoryPool,
        type : Arrow::DataType = Arrow::DataType.list(Arrow::DataType.utf8_view),
      ) : Arrow::ColumnArray
        lists(lists.map(&.try(&.size)), type, pool) { Arrow::Utf8ViewArray.from_values(lists.compact.flatten, pool: pool) }
      end

      # List array whose rows have the given `sizes` (or are null) and the elements that the block
      # returns.
      private def lists(sizes : Array(Int32?), type : Arrow::DataType, pool : Arrow::MemoryPool, & : -> Arrow::ColumnArray) : Arrow::ColumnArray
        builder = Arrow::ListArrayBuilder.new(sizes.size, pool: pool)
        begin
          sizes.each { |size| size ? builder.append_list(size) : builder.append_null }
          elements = yield
          begin
            builder.finish(elements, type)
          rescue ex
            elements.release
            raise ex
          end
        ensure
          builder.release
        end
      end

      private def maps(maps : Array(Hash(Int32, Array(Int32))), type : Arrow::DataType, pool : Arrow::MemoryPool) : Arrow::ColumnArray
        builder = Arrow::MapArrayBuilder.new(maps.size, pool: pool)
        begin
          maps.each { |map| builder.append_map(map.size) }
          Arrow::Handles.collect do |handles|
            keys = handles.add(Arrow::Int32Array.from_values(maps.flat_map(&.keys), pool: pool))
            rows = maps.flat_map(&.values)
            values = handles.add(lists(rows.map(&.size.as(Int32?)), Arrow::DataType.list(Arrow::DataType.int32), pool) { Arrow::Int32Array.from_values(rows.flatten, pool: pool) })
            entries = Arrow::StructArray.new(["key", "value"], [keys, values] of Arrow::ColumnArray, keys.length)
            builder.finish(entries, type)
          end
        ensure
          builder.release
        end
      end

      # Collects the pairs of a stream with a `uint32` code and a value column, and closes it.
      #
      # The members of the union are recognised by type, whatever their names, ids and order. A
      # plain string column, as earlier versions of this library sent, is accepted as well.
      # Entries that are null or of another type are left out.
      def read(stream : Arrow::BatchStream) : Hash(UInt32, InfoValue)
        info = {} of UInt32 => InfoValue
        begin
          while batch = stream.next_batch
            begin
              raise Arrow::Error.new("Info has #{batch.columns.size} columns instead of 2") unless batch.columns.size == 2
              codes = batch[0].as?(Arrow::UInt32Array) || raise Arrow::Error.new("Info has codes of type #{batch[0].data_type}")
              batch.row_count.times do |row|
                next unless code = codes[row]
                value = value?(batch[1], row)
                info[code] = value unless value.nil?
              end
            ensure
              batch.release
            end
          end
        ensure
          stream.close
        end
        info
      end

      # Returns the value of `array` at `row`, or `nil` if it is null or not an `InfoValue`.
      def value?(array : Arrow::ColumnArray, row : Int32) : InfoValue?
        array, row = array.locate(row) if array.is_a?(Arrow::UnionArray)
        case array
        when Arrow::Utf8ViewArray then array[row]
        when Arrow::BooleanArray  then array[row]
        when Arrow::Int64Array    then array[row]
        when Arrow::Int32Array    then array[row]
        when Arrow::ListArray     then list?(array, row, Arrow::Utf8ViewArray)
        when Arrow::MapArray
          return nil if array.null?(row)
          keys, lists = array.keys.as?(Arrow::Int32Array), array.values.as?(Arrow::ListArray)
          return nil unless keys && lists
          first, last = array.value_range(row)
          map = {} of Int32 => Array(Int32)
          (first...last).each do |i|
            next unless key = keys[i]
            map[key] = list?(lists, i, Arrow::Int32Array) || [] of Int32
          end
          map
        end
      end

      # Returns the elements of row `row`, or `nil` if it is null or the elements aren't a `T`.
      private def list?(array : Arrow::ListArray, row : Int32, type : T.class) forall T
        elements = array.values.as?(T)
        return nil if elements.nil? || array.null?(row)
        first, last = array.value_range(row)
        (first...last).compact_map { |i| elements[i] }
      end
    end
  end
end
