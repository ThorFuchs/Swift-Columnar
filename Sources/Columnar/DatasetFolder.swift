// SPDX-License-Identifier: Apache-2.0
import CDuckDB
import Foundation

/// The files of a dataset, apart from what DuckDB reads and writes.
struct DatasetFolder {
    let path: String
    var parts: String { path + "/parts" }
    var revisions: String { path + "/revisions" }

    /// Applies the rule that DuckDB applies to paths in statements: nothing outside the engine's folders.
    init(_ path: String, allowed: [String]) throws(ColumnarError) {
        var path = path
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        self.path = path
        let inside = [path, path + "/parts", path + "/revisions"].allSatisfy { candidate in
            guard let resolved = Self.resolve(candidate) else { return false }
            return allowed.compactMap(Self.resolve).contains { resolved == $0 || resolved.hasPrefix($0 == "/" ? $0 : $0 + "/") }
        }
        guard inside else {
            throw .datasetFailed(.notPermitted, message: "\(path) isn't in one of the engine's folders")
        }
    }

    /// The path without symbolic links. Its last components don't have to exist yet.
    private static func resolve(_ path: String) -> String? {
        guard path.hasPrefix("/"), !path.utf8.contains(0), !path.split(separator: "/").contains("..") else { return nil }
        if let resolved = realpath(path, nil) {
            defer { free(resolved) }
            return String(cString: resolved)
        }
        var status = stat()
        // Something is there, such as a link to nowhere, but can't be resolved.
        guard errno == ENOENT, lstat(path, &status) != 0 else { return nil }
        let name = (path as NSString).lastPathComponent
        return resolve((path as NSString).deletingLastPathComponent).map { ($0 == "/" ? "" : $0) + "/" + name }
    }

    // MARK: Revisions

    var conflict: ColumnarError {
        .datasetFailed(.conflict, message: "The change isn't based on the newest revision of \(path)")
    }

    /// The numbers of all revisions in ascending order.
    func numbers() throws(ColumnarError) -> [Int] {
        try names(in: revisions).compactMap { name in
            guard name.hasSuffix(".json"), let number = Int(name.dropLast(5)), number > 0, "\(number).json" == name else { return nil }
            return number
        }.sorted()
    }

    func revision(_ number: Int?) throws(ColumnarError) -> ColumnarRevision? {
        // Between two steps here the revision can be removed. A newer one exists then.
        for _ in 0..<100 {
            let numbers = try numbers()
            guard let wanted = number ?? numbers.last, numbers.contains(wanted) else { return nil }
            do throws(ColumnarError) {
                return try read(wanted)
            } catch {
                if access("\(revisions)/\(wanted).json", F_OK) == 0 { throw error }
            }
        }
        throw .datasetFailed(.busy, message: "The revisions of \(path) change too fast to read one")
    }

    private func read(_ number: Int) throws(ColumnarError) -> ColumnarRevision {
        let file = "\(revisions)/\(number).json"
        let list: List
        do {
            list = try JSONDecoder().decode(List.self, from: Data(contentsOf: URL(fileURLWithPath: file)))
        } catch {
            throw .datasetFailed(.damaged, message: "The list of revision \(number) can't be read: \(error)")
        }
        guard list.format == 1, list.revision == number, !list.parts.isEmpty, !list.columns.isEmpty,
              Set(list.parts.map(\.name)).count == list.parts.count,
              list.parts.allSatisfy({ $0.rows >= 0 && $0.file.hasSuffix(".parquet") && UUID(uuidString: String($0.file.dropLast(8))) != nil }) else {
            throw .datasetFailed(.damaged, message: "The list of revision \(number) isn't valid")
        }
        let revision = ColumnarRevision(
            folder: path, number: number, columns: list.columns.map { .init(name: $0.name, type: $0.type) },
            parts: list.parts.map { .init(name: $0.name, rowCount: $0.rows, sizeInBytes: $0.bytes, sha256: $0.sha256, file: $0.file) }
                .sorted { $0.name < $1.name })
        for part in revision.parts where try size(of: revision.path(of: part)) != part.sizeInBytes {
            throw .datasetFailed(.damaged, message: "The file of part \(part.name) has another size than when it was published")
        }
        return revision
    }

    /// Makes a revision visible in one step, unless its number is taken.
    func add(_ revision: ColumnarRevision) throws(ColumnarError) {
        let list = List(
            format: 1, revision: revision.number, columns: revision.columns.map { .init(name: $0.name, type: $0.type) },
            parts: revision.parts.map { .init(name: $0.name, file: $0.file, rows: $0.rowCount, bytes: $0.sizeInBytes, sha256: $0.sha256) })
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let draft = "\(revisions)/.\(UUID().uuidString)"
        defer { unlink(draft) }
        do {
            try encoder.encode(list).write(to: URL(fileURLWithPath: draft))
        } catch {
            throw .datasetFailed(.file, message: "The list of the revision can't be written: \(error)")
        }
        try sync(draft)
        // Unlike renaming, a link never replaces a file, so only one of two publishers gets the number.
        guard link(draft, "\(revisions)/\(revision.number).json") == 0 else {
            throw errno == EEXIST ? conflict : failure("publish in", path)
        }
    }

    /// What a file in `revisions` contains.
    private struct List: Codable {
        struct Column: Codable { let name, type: String }
        struct Part: Codable {
            let name, file: String
            let rows, bytes: Int
            let sha256: String
        }
        let format, revision: Int
        let columns: [Column]
        let parts: [Part]
    }

    // MARK: Files

    func create() throws(ColumnarError) {
        for folder in [parts, revisions] where access(folder, F_OK) != 0 {
            do {
                try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            } catch {
                throw .datasetFailed(.file, message: "\(folder) can't be created: \(error)")
            }
            try sync(path)
            try sync((path as NSString).deletingLastPathComponent)
        }
    }

    /// Held until it's released or the process ends.
    struct Lock {
        fileprivate let descriptor: Int32
        func release() { close(descriptor) }
    }

    /// Fails at once if someone else is in the way, because waiting would block the engine.
    func lock(exclusively: Bool) throws(ColumnarError) -> Lock {
        let descriptor = open(path + "/lock", O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0o644)
        guard descriptor >= 0 else { throw failure("open the lock of", path) }
        guard flock(descriptor, (exclusively ? LOCK_EX : LOCK_SH) | LOCK_NB) == 0 else {
            let error: ColumnarError = errno == EWOULDBLOCK
                ? .datasetFailed(.busy, message: "Someone else is changing \(path)") : failure("lock", path)
            close(descriptor)
            throw error
        }
        return Lock(descriptor: descriptor)
    }

    /// The names in a folder, or none if it doesn't exist.
    func names(in folder: String) throws(ColumnarError) -> [String] {
        guard access(folder, F_OK) == 0 else {
            if errno == ENOENT { return [] }
            throw failure("read", folder)
        }
        do {
            return try FileManager.default.contentsOfDirectory(atPath: folder)
        } catch {
            throw .datasetFailed(.file, message: "\(folder) can't be read: \(error)")
        }
    }

    func remove(_ files: [String]) throws(ColumnarError) {
        for file in files where unlink(file) != 0 && errno != ENOENT { throw failure("remove", file) }
    }

    func size(of file: String) throws(ColumnarError) -> Int {
        var status = stat()
        guard stat(file, &status) == 0 else { throw failure("read", file) }
        return Int(status.st_size)
    }

    func digest(of file: String) throws(ColumnarError) -> String {
        var digits = [CChar](repeating: 0, count: 64)
        errno = columnar_sha256_of_file(file, &digits)
        guard errno == 0 else { throw failure("read", file) }
        return String(decoding: digits.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    /// Returns once a file or a folder's list of files is on the disk.
    func sync(_ file: String) throws(ColumnarError) {
        let descriptor = open(file, O_RDONLY | O_CLOEXEC)
        guard descriptor >= 0 else { throw failure("open", file) }
        defer { close(descriptor) }
        #if canImport(Darwin)
        // On Apple platforms fsync leaves the data in the drive's own cache. Not every volume offers more.
        if fcntl(descriptor, F_FULLFSYNC) == 0 { return }
        #endif
        guard fsync(descriptor) == 0 else { throw failure("save", file) }
    }

    /// Uses the error number of the last call. A file that a revision names but that is missing is damage.
    private func failure(_ action: String, _ file: String) -> ColumnarError {
        let code = errno
        return .datasetFailed(code == ENOENT ? .damaged : .file, message: "Couldn't \(action) \(file): \(String(cString: strerror(code)))")
    }
}
