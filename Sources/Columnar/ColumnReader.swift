// SPDX-License-Identifier: Apache-2.0
import CDuckDB

/// Copies the values of one result column out of DuckDB's vectors.
struct ColumnReader {
    let type: ColumnarType
    private let source: duckdb_type
    /// The integer type that a decimal column is stored in.
    private let storage: duckdb_type

    /// `nil` if the type has no ``ColumnarValue``.
    init?(_ logicalType: duckdb_logical_type?) {
        source = duckdb_get_type_id(logicalType)
        storage = source == DUCKDB_TYPE_DECIMAL ? duckdb_decimal_internal_type(logicalType) : source
        switch source {
        case DUCKDB_TYPE_BOOLEAN: type = .boolean
        case DUCKDB_TYPE_TINYINT, DUCKDB_TYPE_SMALLINT, DUCKDB_TYPE_INTEGER, DUCKDB_TYPE_BIGINT, DUCKDB_TYPE_HUGEINT,
             DUCKDB_TYPE_UTINYINT, DUCKDB_TYPE_USMALLINT, DUCKDB_TYPE_UINTEGER, DUCKDB_TYPE_UBIGINT: type = .integer
        case DUCKDB_TYPE_FLOAT, DUCKDB_TYPE_DOUBLE: type = .double
        case DUCKDB_TYPE_DECIMAL: type = .decimal(scale: Int(duckdb_decimal_scale(logicalType)))
        case DUCKDB_TYPE_VARCHAR: type = .text
        case DUCKDB_TYPE_BLOB: type = .bytes
        case DUCKDB_TYPE_DATE: type = .date
        case DUCKDB_TYPE_TIMESTAMP, DUCKDB_TYPE_TIMESTAMP_S, DUCKDB_TYPE_TIMESTAMP_MS, DUCKDB_TYPE_TIMESTAMP_NS:
            type = .localTimestamp
        case DUCKDB_TYPE_TIMESTAMP_TZ: type = .instant
        case DUCKDB_TYPE_SQLNULL: type = .null
        default: return nil
        }
    }

    /// Returns false if a value can't be represented.
    func append(_ vector: duckdb_vector?, count: Int, to values: inout [ColumnarValue]) -> Bool {
        let validity = duckdb_vector_get_validity(vector)
        guard type != .null, let data = duckdb_vector_get_data(vector) else {
            values.append(contentsOf: repeatElement(.null, count: count))
            return type == .null
        }

        func each<Stored>(_: Stored.Type, _ convert: (UnsafeMutablePointer<Stored>) -> ColumnarValue?) -> Bool {
            let stored = data.assumingMemoryBound(to: Stored.self)
            for row in 0..<count {
                if let validity, !duckdb_validity_row_is_valid(validity, idx_t(row)) {
                    values.append(.null)
                } else if let value = convert(stored + row) {
                    values.append(value)
                } else {
                    return false
                }
            }
            return true
        }
        func integers<Stored: FixedWidthInteger>(_: Stored.Type) -> Bool {
            if case .decimal(let scale) = type {
                return each(Stored.self) { .decimal(ColumnarDecimal(unscaled: Int128($0.pointee), scale: scale)) }
            }
            return each(Stored.self) { .integer(Int128($0.pointee)) }
        }
        /// Timestamps of every unit become microseconds. The largest and smallest number stand for infinity.
        func timestamps(_ convert: (Int64) -> Int64?) -> Bool {
            each(Int64.self) { stored in
                guard stored.pointee < .max, stored.pointee > -.max else { return nil }
                return convert(stored.pointee).map { .timestamp(microsecondsSince1970: $0) }
            }
        }
        func scaled(_ factor: Int64) -> (Int64) -> Int64? {
            { value in
                let (product, overflow) = value.multipliedReportingOverflow(by: factor)
                return overflow ? nil : product
            }
        }

        switch storage {
        case DUCKDB_TYPE_BOOLEAN: return each(Bool.self) { .boolean($0.pointee) }
        case DUCKDB_TYPE_TINYINT: return integers(Int8.self)
        case DUCKDB_TYPE_SMALLINT: return integers(Int16.self)
        case DUCKDB_TYPE_INTEGER: return integers(Int32.self)
        case DUCKDB_TYPE_BIGINT: return integers(Int64.self)
        case DUCKDB_TYPE_UTINYINT: return integers(UInt8.self)
        case DUCKDB_TYPE_USMALLINT: return integers(UInt16.self)
        case DUCKDB_TYPE_UINTEGER: return integers(UInt32.self)
        case DUCKDB_TYPE_UBIGINT: return integers(UInt64.self)
        case DUCKDB_TYPE_HUGEINT:
            return each(duckdb_hugeint.self) {
                let number = Int128(truncatingIfNeeded: $0.pointee.upper) << 64 | Int128($0.pointee.lower)
                if case .decimal(let scale) = type { return .decimal(ColumnarDecimal(unscaled: number, scale: scale)) }
                return .integer(number)
            }
        case DUCKDB_TYPE_FLOAT: return each(Float.self) { .double(Double($0.pointee)) }
        case DUCKDB_TYPE_DOUBLE: return each(Double.self) { .double($0.pointee) }
        case DUCKDB_TYPE_VARCHAR: return each(duckdb_string_t.self) { .text(String(decoding: bytes($0), as: UTF8.self)) }
        case DUCKDB_TYPE_BLOB: return each(duckdb_string_t.self) { .bytes(Array(bytes($0))) }
        case DUCKDB_TYPE_DATE:
            return each(duckdb_date.self) {
                duckdb_is_finite_date($0.pointee) ? .date(daysSince1970: $0.pointee.days) : nil
            }
        case DUCKDB_TYPE_TIMESTAMP, DUCKDB_TYPE_TIMESTAMP_TZ: return timestamps { $0 }
        case DUCKDB_TYPE_TIMESTAMP_S: return timestamps(scaled(1_000_000))
        case DUCKDB_TYPE_TIMESTAMP_MS: return timestamps(scaled(1_000))
        case DUCKDB_TYPE_TIMESTAMP_NS: return timestamps { $0 % 1_000 == 0 ? $0 / 1_000 : nil }
        default: return false
        }
    }

    private func bytes(_ string: UnsafeMutablePointer<duckdb_string_t>) -> UnsafeRawBufferPointer {
        UnsafeRawBufferPointer(start: duckdb_string_t_data(string), count: Int(duckdb_string_t_length(string.pointee)))
    }
}

extension ColumnarValue {
    /// A copy for DuckDB that the caller destroys.
    var duckDBValue: duckdb_value? {
        switch self {
        case .null: duckdb_create_null_value()
        case .boolean(let value): duckdb_create_bool(value)
        case .integer(let value): duckdb_create_hugeint(duckdb_hugeint(value))
        case .decimal(let value):
            duckdb_create_decimal(duckdb_decimal(width: 38, scale: UInt8(value.scale), value: duckdb_hugeint(value.unscaled)))
        case .double(let value): duckdb_create_double(value)
        case .text(var value): value.withUTF8 { text in
            text.withMemoryRebound(to: CChar.self) { duckdb_create_varchar_length($0.baseAddress, idx_t($0.count)) }
        }
        case .bytes(let value): value.withUnsafeBufferPointer { duckdb_create_blob($0.baseAddress, idx_t($0.count)) }
        case .date(let days): duckdb_create_date(duckdb_date(days: days))
        case .timestamp(let microseconds): duckdb_create_timestamp(duckdb_timestamp(micros: microseconds))
        }
    }
}

private extension duckdb_hugeint {
    init(_ value: Int128) {
        self.init(lower: UInt64(truncatingIfNeeded: value), upper: Int64(truncatingIfNeeded: value >> 64))
    }
}
