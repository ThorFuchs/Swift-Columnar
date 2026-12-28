// SPDX-License-Identifier: Apache-2.0
import CDuckDB
import Foundation

// A dataset is a folder with Parquet files that are never changed (`parts`) and one list of files for each revision
// (`revisions`). A revision becomes visible when its list appears under its number, which happens in one step.
extension ColumnarEngine {
    /// The newest revision of a dataset, or `nil` if there is none.
    ///
    /// Checks that all files are there with the right size. ``verify(_:)`` also checks their contents.
    ///
    /// - Parameters:
    ///   - folder: The absolute path of the dataset.
    ///   - number: An earlier revision instead of the newest. The result is `nil` if it doesn't exist or was removed.
    public func revision(of folder: String, number: Int? = nil) throws(ColumnarError) -> ColumnarRevision? {
        try DatasetFolder(folder, allowed: folders).revision(number)
    }

    /// Publishes the next revision of a dataset. Readers see either all changes or none.
    ///
    /// ```swift
    /// let current = try await engine.revision(of: dataset)
    /// try await engine.publish([.put("2026-12", sql: "SELECT * FROM read_csv(?)", parameters: [.text(feed)])],
    ///                          to: dataset, after: current)
    /// ```
    ///
    /// Parts without a change are taken over and not copied. Repeating a feed under the same part name replaces its rows
    /// instead of doubling them. If anything fails, the current revision stays.
    ///
    /// - Parameters:
    ///   - changes: At most one for each part name.
    ///   - folder: The absolute path of the dataset. It's created if needed and belongs to the dataset alone.
    ///   - base: The revision that the changes build on, or `nil` for a new dataset. If it isn't the newest one any more,
    ///     the call fails with ``ColumnarError/DatasetReason/conflict``.
    @discardableResult
    public func publish(_ changes: [ColumnarChange], to folder: String,
                        after base: ColumnarRevision?) throws(ColumnarError) -> ColumnarRevision {
        var parts: [String: ColumnarRevision.Part] = [:]
        for part in base?.parts ?? [] { parts[part.name] = part }
        guard !changes.isEmpty, Set(changes.map(\.part)).count == changes.count, !changes.contains(where: { $0.part.isEmpty }) else {
            throw .datasetFailed(.invalidChange, message: "There must be a change, and each needs a part name of its own")
        }
        for case .remove(let name) in changes where parts.removeValue(forKey: name) == nil {
            throw .datasetFailed(.invalidChange, message: "There is no part \(name) to remove")
        }

        let dataset = try DatasetFolder(folder, allowed: folders)
        try dataset.create()
        // Revisions can't be removed meanwhile, which would also remove the new files. Others may still publish.
        let lock = try dataset.lock(exclusively: false)
        defer { lock.release() }
        guard try dataset.revision(nil) == base else { throw dataset.conflict }

        var staged: [String] = []
        var published = false
        defer { if !published { staged.forEach { unlink($0) } } }
        var added: [(part: String, columns: [ColumnarRevision.Column])] = []
        for case .put(let name, let sql, let parameters) in changes {
            parts[name] = nil
            let file = UUID().uuidString + ".parquet"
            let path = "\(dataset.parts)/\(file)"
            staged.append(path)
            let rows = try writeParquet(sql, parameters, to: path)
            try dataset.sync(path)
            parts[name] = ColumnarRevision.Part(name: name, rowCount: rows, sizeInBytes: try dataset.size(of: path),
                                                sha256: try dataset.digest(of: path), file: file)
            added.append((name, try columns(of: path)))
        }
        guard !parts.isEmpty else { throw .datasetFailed(.invalidChange, message: "A revision needs at least one part") }
        let keepsParts = parts.count > added.count
        let columns = keepsParts ? base?.columns ?? [] : added[0].columns
        for part in added where part.columns != columns {
            throw .datasetFailed(.differentColumns, message: "The columns of \(part.part) differ from those of the other parts")
        }
        let (number, overflow) = (base?.number ?? 0).addingReportingOverflow(1)
        guard !overflow else { throw .datasetFailed(.invalidChange, message: "There are no more revision numbers") }
        let revision = ColumnarRevision(folder: dataset.path, number: number, columns: columns,
                                        parts: parts.values.sorted { $0.name < $1.name })
        try dataset.sync(dataset.parts)
        if Task.isCancelled { throw .cancelled }
        try dataset.add(revision)
        published = true
        do throws(ColumnarError) {
            try dataset.sync(dataset.revisions)
        } catch {
            throw .datasetFailed(.file, message: "Revision \(number) is published but may be lost if the power fails now: \(error)")
        }
        return revision
    }

    /// Reads all files of a revision and compares them with the digests from when they were published.
    public func verify(_ revision: ColumnarRevision) throws(ColumnarError) {
        let dataset = try DatasetFolder(revision.folder, allowed: folders)
        for part in revision.parts {
            if Task.isCancelled { throw .cancelled }
            guard try dataset.digest(of: revision.path(of: part)) == part.sha256 else {
                throw .datasetFailed(.damaged, message: "The contents of part \(part.name) have changed")
            }
        }
    }

    /// Removes all but the newest revisions, and the files that only they or an interrupted call used.
    ///
    /// A statement that still uses a removed revision fails. It never returns a part of the rows.
    ///
    /// - Returns: The number of revisions removed.
    @discardableResult
    public func removeRevisions(of folder: String, keepingNewest count: Int) throws(ColumnarError) -> Int {
        precondition(count > 0, "at least one revision must stay")
        let dataset = try DatasetFolder(folder, allowed: folders)
        guard try !dataset.numbers().isEmpty else { return 0 }
        let lock = try dataset.lock(exclusively: true)
        defer { lock.release() }
        let numbers = try dataset.numbers()
        var used: Set<String> = []
        // A damaged list stops here, before anything is deleted.
        for number in numbers.suffix(count) {
            for part in try dataset.revision(number)?.parts ?? [] { used.insert(part.file) }
        }
        let outdated = numbers.dropLast(count)
        try dataset.remove(outdated.map { "\(dataset.revisions)/\($0).json" })
        // The lists have to be gone for good before their files go.
        try dataset.sync(dataset.revisions)
        try dataset.remove(dataset.names(in: dataset.revisions).filter { $0.hasPrefix(".") }.map { "\(dataset.revisions)/\($0)" })
        try dataset.remove(dataset.names(in: dataset.parts).filter { !used.contains($0) }.map { "\(dataset.parts)/\($0)" })
        return outdated.count
    }

    private func columns(of path: String) throws(ColumnarError) -> [ColumnarRevision.Column] {
        let result = try query("SELECT column_name, column_type FROM (DESCRIBE SELECT * FROM read_parquet(\(quoted(path)), hive_partitioning = false))")
        var columns: [ColumnarRevision.Column] = []
        for row in 0..<result.rowCount {
            guard case .text(let name) = result.row(row)[0], case .text(let type) = result.row(row)[1] else { continue }
            columns.append(.init(name: name, type: type))
        }
        return columns
    }
}
