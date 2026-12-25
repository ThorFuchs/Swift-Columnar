// SPDX-License-Identifier: Apache-2.0

/// One value in a result, or one bound to a `?` in a statement.
public enum ColumnarValue: Hashable, Sendable {
    case null
    case boolean(Bool)
    /// Every integer type of DuckDB, up to 128 bits. `sum` over integers returns 128 bits.
    case integer(Int128)
    case decimal(ColumnarDecimal)
    case double(Double)
    case text(String)
    case bytes([UInt8])
    case date(daysSince1970: Int32)
    /// A point in time, or a local time if the column has no time zone. See ``ColumnarType``.
    case timestamp(microsecondsSince1970: Int64)
}

/// An exact decimal number: `unscaled` divided by ten to the power of `scale`.
///
/// Two decimals are equal if both parts are, so 1.0 and 1.00 differ. All values of a column share one scale.
public struct ColumnarDecimal: Hashable, Sendable, CustomStringConvertible {
    public let unscaled: Int128
    public let scale: Int

    /// - Precondition: `scale` is between 0 and 38, and `unscaled` has at most 38 digits.
    public init(unscaled: Int128, scale: Int) {
        precondition((0...38).contains(scale), "scale out of range")
        precondition(unscaled.magnitude < Self.bound, "more than 38 digits")
        self.unscaled = unscaled
        self.scale = scale
    }

    private static let bound: UInt128 = (0..<38).reduce(1) { power, _ in power * 10 }

    /// Plain notation with exactly `scale` decimal places, such as `-0.50`.
    public var description: String {
        let digits = String(unscaled.magnitude)
        let sign = unscaled < 0 ? "-" : ""
        guard scale > 0 else { return sign + digits }
        let padded = String(repeating: "0", count: max(0, scale + 1 - digits.count)) + digits
        return sign + padded.dropLast(scale) + "." + padded.suffix(scale)
    }
}

/// The type of a result column.
public enum ColumnarType: Hashable, Sendable {
    case boolean, integer, double, text, bytes, date
    case decimal(scale: Int)
    /// A date and time without a time zone.
    case localTimestamp
    /// A point in time, counted in UTC.
    case instant
    /// A column that only holds SQL `NULL` without a type.
    case null
}

/// One column of a result with all its values.
public struct ColumnarColumn: Hashable, Sendable {
    public let name: String
    public let type: ColumnarType
    public internal(set) var values: [ColumnarValue]
}

/// The complete result of a statement, column by column.
public struct ColumnarResult: Hashable, Sendable {
    public let columns: [ColumnarColumn]
    public let rowCount: Int

    /// The first column with this exact name.
    public subscript(name: String) -> ColumnarColumn? { columns.first { $0.name == name } }

    /// The values of one row in column order.
    public func row(_ index: Int) -> [ColumnarValue] {
        precondition((0..<rowCount).contains(index), "row out of range")
        return columns.map { $0.values[index] }
    }
}
