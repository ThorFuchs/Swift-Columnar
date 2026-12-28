// SPDX-License-Identifier: Apache-2.0
import CDuckDB
import Dispatch
import Foundation

/// Runs SQL over Parquet and CSV files with DuckDB, inside the app.
///
/// The engine keeps no database file. Tables created in it live in memory until it's released. It reads and writes
/// files only in the folders it was given, never uses the network and can't load extensions.
///
/// Statements of one engine run one after another, on its own queue. DuckDB uses several threads for each. To read while
/// a long statement runs, make a second engine with ``init(sharing:)``.
public actor ColumnarEngine {
    /// What an engine may use. A statement can't change these limits.
    public struct Configuration: Hashable, Sendable {
        /// Absolute paths of folders whose files, including subfolders, may be read and written.
        public var folders: [String]
        /// The most memory DuckDB takes for data. Its own default would be 80 percent of the device's memory.
        public var memoryLimitInBytes: Int
        /// The number of threads, or `nil` for one per processor core.
        public var threads: Int?
        /// A folder for data that exceeds the memory limit. Without one, such a statement fails.
        public var temporaryFolder: String?

        public init(folders: [String] = [], memoryLimitInBytes: Int = 512 << 20, threads: Int? = nil,
                    temporaryFolder: String? = nil) {
            self.folders = folders
            self.memoryLimitInBytes = memoryLimitInBytes
            self.threads = threads
            self.temporaryFolder = temporaryFolder
        }
    }

    /// The version of the DuckDB sources in this package, such as `v2.0.1`.
    public static var duckDBVersion: String { String(cString: duckdb_library_version()) }

    private let queue = EngineQueue()
    private let database: Database
    private let session: Session
    let folders: [String]

    public nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    public init(_ configuration: Configuration = Configuration()) throws(ColumnarError) {
        database = try Database()
        session = try Session(database)
        try session.apply(configuration)
        folders = configuration.folders
    }

    /// Makes an engine with a connection of its own to the database of another engine. Their statements run at the same
    /// time.
    ///
    /// ```swift
    /// let pages = try ColumnarEngine(sharing: engine)
    /// async let total = engine.query("SELECT region, sum(amount) FROM sales GROUP BY region")
    /// let page = try await pages.query("SELECT * FROM sales LIMIT 200")   // doesn't wait for the total
    /// ```
    ///
    /// Both have the same tables, folders and limits, and share the memory limit and the threads. Temporary tables and
    /// open transactions belong to one engine. The database lives until the last engine is released.
    public init(sharing engine: ColumnarEngine) throws(ColumnarError) {
        database = engine.database
        session = try Session(database)
        folders = engine.folders
    }

    /// Runs one statement and returns its complete result.
    ///
    /// ```swift
    /// let result = try await engine.query(
    ///     "SELECT region, sum(amount) AS total FROM read_parquet(?) GROUP BY region ORDER BY region",
    ///     [.text(path)])
    /// ```
    ///
    /// - Parameters:
    ///   - sql: One SQL statement.
    ///   - parameters: One value for each `?` in order.
    ///   - maximumRows: The most rows to return. A larger result fails instead of being cut off.
    @discardableResult
    public func query(_ sql: String, _ parameters: [ColumnarValue] = [],
                      maximumRows: Int = 100_000) throws(ColumnarError) -> ColumnarResult {
        try session.run(sql, parameters, maximumRows: maximumRows)
    }

    /// Writes the result of a query to a Parquet file and returns the number of rows.
    ///
    /// The file has to be in one of the engine's folders. An existing file is replaced.
    @discardableResult
    public func writeParquet(_ sql: String, _ parameters: [ColumnarValue] = [],
                             to path: String) throws(ColumnarError) -> Int {
        let statement = "COPY (\(sql)\n) TO \(quoted(path)) (FORMAT parquet, COMPRESSION zstd)"
        let result = try session.run(statement, parameters, maximumRows: 1)
        guard case .integer(let count)? = result.columns.first?.values.first else {
            throw .statementFailed(.other, message: "DuckDB didn't report the number of rows")
        }
        return Int(count)
    }
}

/// Keeps statements, which block their thread, off the threads that Swift tasks share.
private final class EngineQueue: SerialExecutor {
    private let queue = DispatchQueue(label: "Columnar.engine")

    func enqueue(_ job: consuming ExecutorJob) {
        let job = UnownedJob(job)
        queue.async { job.runSynchronously(on: self.asUnownedSerialExecutor()) }
    }
}

func quoted(_ text: String) -> String {
    "'" + text.replacingOccurrences(of: "'", with: "''") + "'"
}

/// One in-memory database, which closes with its last session.
///
/// The handle never changes, and DuckDB lets several threads connect with it.
private final class Database: @unchecked Sendable {
    let handle: duckdb_database?

    /// Registering is process-wide, so it happens once.
    private static let extensionsRegistered = duckdb_register_static_extensions() == 0

    init() throws(ColumnarError) {
        guard Self.extensionsRegistered else { throw .startFailed(message: "The Parquet reader couldn't be registered") }
        var opened: duckdb_database?
        guard duckdb_open(nil, &opened) == DuckDBSuccess else { throw .startFailed(message: "DuckDB didn't open") }
        handle = opened
    }

    deinit {
        var closing = handle
        duckdb_close(&closing)
    }
}

/// One connection. Only the engine's queue uses it.
private final class Session {
    private let database: Database
    private var connection: duckdb_connection?

    init(_ database: Database) throws(ColumnarError) {
        self.database = database
        guard duckdb_connect(database.handle, &connection) == DuckDBSuccess else {
            throw .startFailed(message: "DuckDB didn't connect")
        }
    }

    /// Sets and locks the limits, which hold for every session of the database.
    func apply(_ configuration: ColumnarEngine.Configuration) throws(ColumnarError) {
        let paths = configuration.folders + (configuration.temporaryFolder.map { [$0] } ?? [])
        guard paths.allSatisfy({ $0.hasPrefix("/") }) else { throw .startFailed(message: "A folder isn't an absolute path") }
        guard configuration.memoryLimitInBytes > 0, configuration.threads.map({ $0 > 0 }) ?? true else {
            throw .startFailed(message: "The memory limit and the number of threads must be positive")
        }
        var settings = [
            "SET memory_limit = '\(configuration.memoryLimitInBytes)B'",
            "SET temp_directory = \(quoted(configuration.temporaryFolder ?? ""))",
            "SET allowed_directories = [\(configuration.folders.map(quoted).joined(separator: ", "))]"
        ]
        #if ICU
        // Otherwise the device's time zone would decide how an instant is cast to a day or a text.
        // GLOBAL, because this setting would otherwise hold for this session only.
        settings.append("SET GLOBAL TimeZone = 'UTC'")
        #endif
        if let threads = configuration.threads { settings.append("SET threads = \(threads)") }
        // These come last: the first forbids changing the folders, the second forbids changing anything.
        settings += ["SET enable_external_access = false", "SET lock_configuration = true"]
        for setting in settings {
            do throws(ColumnarError) {
                _ = try run(setting, [], maximumRows: 1)
            } catch {
                throw .startFailed(message: "\(setting): \(error)")
            }
        }
    }

    deinit {
        duckdb_disconnect(&connection)
    }

    func run(_ sql: String, _ parameters: [ColumnarValue], maximumRows: Int) throws(ColumnarError) -> ColumnarResult {
        precondition(maximumRows >= 0, "maximumRows must not be negative")
        guard !sql.utf8.contains(0) else {
            throw .statementFailed(.invalidStatement, message: "The statement contains a zero byte")
        }
        var statement: duckdb_prepared_statement?
        defer { duckdb_destroy_prepare(&statement) }
        guard duckdb_prepare(connection, sql, &statement) == DuckDBSuccess else {
            throw failure(duckdb_prepare_error(statement))
        }
        let expected = Int(duckdb_nparams(statement))
        guard expected == parameters.count else {
            throw .statementFailed(.invalidStatement, message: "The statement has \(expected) parameters, not \(parameters.count)")
        }
        for (index, parameter) in parameters.enumerated() {
            var value = parameter.duckDBValue
            defer { duckdb_destroy_value(&value) }
            guard duckdb_bind_value(statement, idx_t(index + 1), value) == DuckDBSuccess else {
                throw failure(duckdb_prepare_error(statement))
            }
        }

        var pending: duckdb_pending_result?
        defer { duckdb_destroy_pending(&pending) }
        guard duckdb_pending_prepared(statement, &pending) == DuckDBSuccess else {
            throw failure(duckdb_pending_error(pending))
        }
        // Running task by task lets a cancelled Swift task stop the statement between two of them.
        execution: while true {
            if Task.isCancelled {
                // Stops the tasks on DuckDB's own threads, which destroying the pending result waits for.
                duckdb_interrupt(connection)
                throw .cancelled
            }
            switch duckdb_pending_execute_task(pending) {
            case DUCKDB_PENDING_RESULT_READY: break execution
            case DUCKDB_PENDING_ERROR: throw failure(duckdb_pending_error(pending))
            case DUCKDB_PENDING_NO_TASKS_AVAILABLE: usleep(50) // Other threads have the remaining tasks.
            default: continue
            }
        }
        var result = duckdb_result()
        defer { duckdb_destroy_result(&result) }
        guard duckdb_execute_pending(pending, &result) == DuckDBSuccess else {
            throw failure(duckdb_result_error(&result))
        }
        return try read(&result, maximumRows: maximumRows)
    }

    private func read(_ result: inout duckdb_result, maximumRows: Int) throws(ColumnarError) -> ColumnarResult {
        var columns: [ColumnarColumn] = []
        var readers: [ColumnReader] = []
        for index in 0..<duckdb_column_count(&result) {
            let name = duckdb_column_name(&result, index).map { String(cString: $0) } ?? ""
            var type = duckdb_column_logical_type(&result, index)
            defer { duckdb_destroy_logical_type(&type) }
            guard let reader = ColumnReader(type) else { throw .unsupportedType(column: name) }
            readers.append(reader)
            columns.append(ColumnarColumn(name: name, type: reader.type, values: []))
        }
        var rows = 0
        while let chunk = duckdb_fetch_chunk(result) {
            defer {
                var finished: duckdb_data_chunk? = chunk
                duckdb_destroy_data_chunk(&finished)
            }
            if Task.isCancelled { throw .cancelled }
            let count = Int(duckdb_data_chunk_get_size(chunk))
            if count == 0 { break }
            rows += count
            guard rows <= maximumRows else { throw .tooManyRows(limit: maximumRows) }
            for index in readers.indices {
                let vector = duckdb_data_chunk_get_vector(chunk, idx_t(index))
                guard readers[index].append(vector, count: count, to: &columns[index].values) else {
                    throw .unsupportedValue(column: columns[index].name)
                }
            }
        }
        return ColumnarResult(columns: columns, rowCount: rows)
    }

    /// DuckDB starts each message with the kind of error, which is the one form that every call reports.
    private func failure(_ text: UnsafePointer<CChar>?) -> ColumnarError {
        let message = text.map { String(cString: $0) } ?? "DuckDB gave no reason"
        let reason: ColumnarError.Reason = switch message.prefix(while: { $0 != ":" }) {
        case "Parser Error", "Syntax Error", "Binder Error", "Catalog Error", "Parameter Not Resolved Error":
            .invalidStatement
        case "Permission Error": .notPermitted
        // The SQLite reader passes on SQLite's own words when a statement would write or attach a file.
        case "Invalid Error" where message.contains("attempt to write a readonly database") || message.contains("not authorized"):
            .notPermitted
        case "Out of Memory Error": .outOfMemory
        case "IO Error": .file
        case "Conversion Error", "Out of Range Error": .value
        case "Invalid Input Error" where message.contains("configuration has been locked"): .notPermitted
        case "Invalid Input Error" where message.contains("multiple statements"): .invalidStatement
        default: .other
        }
        return .statementFailed(reason, message: message)
    }
}
