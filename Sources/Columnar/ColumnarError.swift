// SPDX-License-Identifier: Apache-2.0

/// Why a call to ``ColumnarEngine`` failed.
public enum ColumnarError: Error, Hashable, Sendable {
    /// The engine couldn't start or didn't accept its configuration.
    case startFailed(message: String)
    /// DuckDB rejected or couldn't finish the statement.
    case statementFailed(Reason, message: String)
    /// The result has more rows than the caller allowed. No partial result is returned.
    case tooManyRows(limit: Int)
    /// A result column has a type without a ``ColumnarValue``. Cast it in the statement, for example to `VARCHAR`.
    case unsupportedType(column: String)
    /// A date or timestamp is infinite, or a timestamp doesn't fit into microseconds.
    case unsupportedValue(column: String)
    /// A call for a dataset, a folder of Parquet files with revisions, failed. No revision was published or removed,
    /// unless the message says so.
    case datasetFailed(DatasetReason, message: String)
    /// The task was cancelled. The statement had no effect.
    case cancelled

    /// The part of a failure that a caller can react to.
    public enum Reason: Hashable, Sendable {
        /// The statement is malformed or names something that doesn't exist.
        case invalidStatement
        /// The statement touches a file outside the allowed folders, or a locked setting.
        case notPermitted
        /// The memory limit is reached.
        case outOfMemory
        /// A file is missing, damaged or can't be written.
        case file
        /// A value can't be converted or is out of range.
        case value
        /// Anything else. The message has the details.
        case other
    }

    /// Why a dataset couldn't be read or changed.
    public enum DatasetReason: Hashable, Sendable {
        /// Someone else published since the revision that the change is based on. Read the current one and try again.
        case conflict
        /// Another engine or process is publishing or removing revisions. Try again later.
        case busy
        /// A new part has other columns than the parts that stay.
        case differentColumns
        /// A change makes no sense, such as removing a part that doesn't exist.
        case invalidChange
        /// The folder is outside the engine's folders.
        case notPermitted
        /// A file of a revision is missing or isn't what was published.
        case damaged
        /// The file system refused an operation.
        case file
    }
}
