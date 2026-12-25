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
}
