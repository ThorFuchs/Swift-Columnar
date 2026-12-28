// SPDX-License-Identifier: Apache-2.0

/// One published state of a dataset. It never changes, and later revisions don't affect it.
///
/// ```swift
/// if let sales = try await engine.revision(of: folder + "/sales") {
///     let total = try await engine.query("SELECT sum(amount) FROM \(sales.sql)")
/// }
/// ```
public struct ColumnarRevision: Hashable, Sendable {
    /// One Parquet file of a revision.
    public struct Part: Hashable, Sendable {
        /// The name it was published under, such as `2026-12`.
        public let name: String
        public let rowCount: Int
        public let sizeInBytes: Int
        /// The digest of the file in hexadecimal digits.
        public let sha256: String
        let file: String
    }

    /// A column that all parts have.
    public struct Column: Hashable, Sendable {
        public let name: String
        /// DuckDB's name of the type, such as `DECIMAL(18,2)`.
        public let type: String
    }

    /// The folder of the dataset.
    public let folder: String
    /// Counts up from 1.
    public let number: Int
    public let columns: [Column]
    /// In the order of their names.
    public let parts: [Part]

    /// The rows of all parts.
    public var rowCount: Int { parts.reduce(0) { $0 + $1.rowCount } }

    /// Stands for the revision in a statement, after `FROM` or `JOIN`. It names exactly the files of this revision.
    public var sql: String {
        // Without the option a folder such as `region=eu` in the path would add a column.
        "read_parquet([\(parts.map { quoted(path(of: $0)) }.joined(separator: ", "))], hive_partitioning = false)"
    }

    func path(of part: Part) -> String { "\(folder)/parts/\(part.file)" }
}

/// One step from a revision to the next.
public enum ColumnarChange: Hashable, Sendable {
    /// Adds a part with the result of a query, or replaces the part that has this name.
    case put(String, sql: String, parameters: [ColumnarValue] = [])
    /// Leaves out the part with this name.
    case remove(String)

    var part: String {
        switch self {
        case .put(let name, _, _), .remove(let name): name
        }
    }
}
