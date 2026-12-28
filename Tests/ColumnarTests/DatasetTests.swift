// SPDX-License-Identifier: Apache-2.0
import Columnar
import Foundation
import Testing

private func datasetReason(_ body: () async throws -> Void) async -> ColumnarError.DatasetReason? {
    do { try await body(); return nil } catch ColumnarError.datasetFailed(let reason, _) { return reason } catch { return nil }
}

private func files(_ folder: String) throws -> [String] {
    try FileManager.default.contentsOfDirectory(atPath: folder).sorted()
}

/// A part with the numbers of a range.
private func put(_ name: String, _ from: Int, _ to: Int) -> ColumnarChange {
    .put(name, sql: "SELECT i AS n FROM range(?::BIGINT, ?::BIGINT) t(i)", parameters: [.integer(Int128(from)), .integer(Int128(to))])
}

private func sum(_ revision: ColumnarRevision, _ engine: ColumnarEngine) async throws -> ColumnarValue {
    try await engine.query("SELECT sum(n) FROM \(revision.sql)").row(0)[0]
}

@Suite struct DatasetTests {
    @Test func revisionsAddReplaceAndRemoveParts() async throws {
        try await withFolder { folder, engine in
            // DuckDB would read the brackets as a pattern and the last folder as a column.
            let dataset = folder + "/it's [1]*/region=eu"
            #expect(try await engine.revision(of: dataset) == nil)
            let first = try await engine.publish([put("b", 0, 10), put("a", 10, 20)], to: dataset + "/", after: nil)
            #expect(first.number == 1 && first.folder == dataset && first.rowCount == 20)
            #expect(first.parts.map(\.name) == ["a", "b"])
            #expect(first.columns.map { "\($0.name) \($0.type)" } == ["n BIGINT"])
            #expect(try await engine.revision(of: dataset) == first)

            // The same feed again replaces its rows, and a query may use the revision it builds on.
            let second = try await engine.publish([
                put("b", 0, 10), .put("doubled", sql: "SELECT n * 2 AS n FROM \(first.sql)"), .remove("a")
            ], to: dataset, after: first)
            #expect(second.number == 2 && second.parts.map(\.name) == ["b", "doubled"])
            #expect(try await sum(second, engine) == .integer(45 + 380))
            #expect(try await engine.query("SELECT * FROM \(second.sql)").columns.map(\.name) == ["n"])

            // The earlier revision still answers as before, for another engine too.
            let other = try ColumnarEngine(.init(folders: [folder]))
            #expect(try await other.revision(of: dataset) == second)
            #expect(try await other.revision(of: dataset, number: 1) == first)
            #expect(try await other.revision(of: dataset, number: 3) == nil)
            #expect(try await sum(first, other) == .integer(190))

            // A part without a change keeps its file.
            let third = try await engine.publish([.remove("doubled")], to: dataset, after: second)
            #expect(third.parts == second.parts.filter { $0.name == "b" })
            try await engine.verify(third)
        }
    }

    @Test func aFailedChangeLeavesNothingBehind() async throws {
        try await withFolder { folder, engine in
            let dataset = folder + "/data"
            let first = try await engine.publish([put("a", 0, 10)], to: dataset, after: nil)
            let before = try files(dataset + "/parts")
            #expect(await reason {
                try await engine.publish([put("b", 0, 10), .put("c", sql: "SELECT 'x'::BIGINT AS n")], to: dataset, after: first)
            } == .value)
            for changes: [ColumnarChange] in [[], [.remove("x")], [.remove("a")], [put("b", 0, 1), put("b", 1, 2)], [put("", 0, 1)]] {
                #expect(await datasetReason { try await engine.publish(changes, to: dataset, after: first) } == .invalidChange, "\(changes)")
            }
            // Read together, the first file would decide the type or the name of all.
            for sql in ["SELECT 1::INTEGER AS n", "SELECT 1::BIGINT AS m", "SELECT 1::BIGINT AS n, 2 AS o"] {
                #expect(await datasetReason { try await engine.publish([.put("b", sql: sql)], to: dataset, after: first) } == .differentColumns)
            }
            #expect(await datasetReason {
                try await engine.publish([put("a", 0, 1), .put("b", sql: "SELECT 'x' AS n")], to: dataset, after: first)
            } == .differentColumns)
            #expect(try files(dataset + "/parts") == before)
            #expect(try files(dataset + "/revisions") == ["1.json"])
            #expect(try await engine.revision(of: dataset) == first)
            // Replacing all parts may change the columns.
            let text = try await engine.publish([.put("a", sql: "SELECT 'x' AS t")], to: dataset, after: first)
            #expect(text.columns.map { "\($0.name) \($0.type)" } == ["t VARCHAR"])
        }
    }

    @Test func aCancelledChangeLeavesNothingBehind() async throws {
        try await withFolder { folder, engine in
            let dataset = folder + "/data"
            let first = try await engine.publish([put("a", 0, 10)], to: dataset, after: nil)
            let task = Task { try await engine.publish([put("b", 0, 10), put("c", 0, 5_000_000_000)], to: dataset, after: first) }
            while try files(dataset + "/parts").count < 3 { try await Task.sleep(for: .milliseconds(10)) }
            // Nobody may remove files while they are being written.
            let other = try ColumnarEngine(.init(folders: [folder]))
            #expect(await datasetReason { try await other.removeRevisions(of: dataset, keepingNewest: 1) } == .busy)
            #expect(try await other.revision(of: dataset) == first)
            task.cancel()
            await #expect(throws: ColumnarError.cancelled) { try await task.value }
            #expect(try files(dataset + "/parts").count == 1)
            #expect(try await engine.revision(of: dataset) == first)
        }
    }

    @Test func onlyOneOfSeveralPublishersWins() async throws {
        try await withFolder { folder, engine in
            let dataset = folder + "/data"
            var current = try await engine.publish([put("a", 0, 10)], to: dataset, after: nil)
            #expect(await datasetReason { try await engine.publish([put("a", 0, 10)], to: dataset, after: nil) } == .conflict)
            for round in 1...10 {
                let base = current
                let winners: [ColumnarRevision] = try await withThrowingTaskGroup(of: ColumnarRevision?.self) { group in
                    for writer in 0..<4 {
                        group.addTask {
                            let engine = try ColumnarEngine(.init(folders: [folder], threads: 1))
                            do {
                                return try await engine.publish([put("\(round)-\(writer)", 0, 10)], to: dataset, after: base)
                            } catch ColumnarError.datasetFailed(.conflict, _) { return nil }
                        }
                    }
                    return try await group.reduce(into: []) { if let revision = $1 { $0.append(revision) } }
                }
                try #require(winners.count == 1)
                #expect(try await engine.revision(of: dataset) == winners[0])
                current = winners[0]
            }
            #expect(current.number == 11 && current.parts.count == 11)
            #expect(try files(dataset + "/parts").count == 11)
        }
    }

    /// Every revision has the same sum in two parts, so a mixture of two revisions would show.
    @Test func readersNeverSeeAMixture() async throws {
        try await withFolder { folder, engine in
            let dataset = folder + "/data"
            func changes(_ value: Int) -> [ColumnarChange] {
                [.put("plus", sql: "SELECT \(value)::BIGINT AS n FROM range(1000)"), .put("minus", sql: "SELECT -\(value)::BIGINT AS n FROM range(1000)")]
            }
            var current = try await engine.publish(changes(0), to: dataset, after: nil)
            let readers = (0..<2).map { _ in
                Task {
                    let engine = try ColumnarEngine(.init(folders: [folder], threads: 1))
                    var answers = 0, last = 0
                    while !Task.isCancelled {
                        guard let revision = try await engine.revision(of: dataset) else { return -1 }
                        guard revision.number >= last else { return -1 }
                        last = revision.number
                        do {
                            guard try await sum(revision, engine) == .integer(0) else { return -1 }
                            answers += 1
                        } catch ColumnarError.statementFailed(.file, _) {
                            // The revision was removed before the statement opened its files.
                        } catch ColumnarError.cancelled {}
                    }
                    return answers
                }
            }
            for value in 1...40 {
                current = try await engine.publish(changes(value), to: dataset, after: current)
                try await engine.removeRevisions(of: dataset, keepingNewest: 1)
            }
            for reader in readers {
                reader.cancel()
                #expect(try await reader.value > 0)
            }
            #expect(try files(dataset + "/parts").count == 2)
        }
    }

    @Test func removingKeepsWhatIsStillUsed() async throws {
        try await withFolder { folder, engine in
            let dataset = folder + "/data"
            #expect(try await engine.removeRevisions(of: dataset, keepingNewest: 1) == 0)
            #expect(!FileManager.default.fileExists(atPath: dataset))
            var revisions = [try await engine.publish([put("a", 0, 10), put("b", 0, 10)], to: dataset, after: nil)]
            for step in 1...3 { revisions.append(try await engine.publish([put("b", 0, 10 + step)], to: dataset, after: revisions.last)) }
            // What a process leaves that ends in the middle of publishing.
            try Data("half".utf8).write(to: URL(fileURLWithPath: dataset + "/parts/\(UUID().uuidString).parquet"))
            try Data("half".utf8).write(to: URL(fileURLWithPath: dataset + "/revisions/.\(UUID().uuidString)"))
            #expect(try await engine.revision(of: dataset) == revisions[3])

            #expect(try await engine.removeRevisions(of: dataset, keepingNewest: 2) == 2)
            #expect(try files(dataset + "/revisions") == ["3.json", "4.json"])
            #expect(try files(dataset + "/parts").count == 3)
            for revision in revisions[2...] { try await engine.verify(revision) }
            #expect(try await engine.revision(of: dataset, number: 1) == nil)
            #expect(await reason { _ = try await sum(revisions[0], engine) } == .file)
            #expect(try await engine.removeRevisions(of: dataset, keepingNewest: 5) == 0)
            #expect(try await engine.publish([put("c", 0, 1)], to: dataset, after: revisions[3]).number == 5)
        }
    }

    @Test func damageIsReported() async throws {
        try await withFolder { folder, engine in
            let dataset = folder + "/data"
            let first = try await engine.publish([put("a", 0, 1_000)], to: dataset, after: nil)
            let part = try dataset + "/parts/" + files(dataset + "/parts")[0]
            let original = try Data(contentsOf: URL(fileURLWithPath: part))
            // The digest is that of the file, computed independently by DuckDB's SQL function.
            #expect(try await engine.query("SELECT sha256(content) FROM read_blob(?)", [.text(part)]).row(0) == [.text(first.parts[0].sha256)])

            var changed = original
            changed[changed.count / 2] ^= 1
            try changed.write(to: URL(fileURLWithPath: part))
            #expect(try await engine.revision(of: dataset) == first)
            #expect(await datasetReason { try await engine.verify(first) } == .damaged)
            try original.dropLast().write(to: URL(fileURLWithPath: part))
            #expect(await datasetReason { _ = try await engine.revision(of: dataset) } == .damaged)
            try FileManager.default.removeItem(atPath: part)
            #expect(await datasetReason { _ = try await engine.revision(of: dataset) } == .damaged)
            try original.write(to: URL(fileURLWithPath: part))

            // A damaged newest revision is an error and never the one before, and nothing is removed then.
            try await engine.publish([put("a", 0, 5)], to: dataset, after: first)
            let list = URL(fileURLWithPath: dataset + "/revisions/2.json")
            let text = try String(contentsOf: list, encoding: .utf8)
            for broken in ["", "{}", text.replacingOccurrences(of: "\"format\" : 1", with: "\"format\" : 2"),
                           text.replacingOccurrences(of: ".parquet", with: "/../x.parquet"),
                           text.replacingOccurrences(of: "\"revision\" : 2", with: "\"revision\" : 3")] {
                #expect(broken != text)
                try Data(broken.utf8).write(to: list)
                #expect(await datasetReason { _ = try await engine.revision(of: dataset) } == .damaged)
                #expect(await datasetReason { try await engine.removeRevisions(of: dataset, keepingNewest: 1) } == .damaged)
            }
            #expect(try await engine.revision(of: dataset, number: 1) == first)
        }
    }

    @Test func staysInsideTheFolders() async throws {
        try await withFolder { outside, other in
            try await withFolder { folder, engine in
                let foreign = try await other.publish([put("a", 0, 1)], to: outside + "/data", after: nil)
                try FileManager.default.createSymbolicLink(atPath: folder + "/link", withDestinationPath: outside)
                try FileManager.default.createSymbolicLink(atPath: folder + "/nowhere", withDestinationPath: outside + "/new")
                try FileManager.default.createDirectory(atPath: folder + "/inner", withIntermediateDirectories: true)
                try FileManager.default.createSymbolicLink(atPath: folder + "/inner/revisions", withDestinationPath: outside + "/data/revisions")
                let name = (outside as NSString).lastPathComponent
                for path in [outside + "/data", folder + "/link/data", folder + "/nowhere", folder + "/inner", "\(folder)/../\(name)/data",
                             folder + "x", "relative", ""] {
                    #expect(await datasetReason { _ = try await engine.revision(of: path) } == .notPermitted, "\(path)")
                    #expect(await datasetReason { try await engine.publish([put("a", 0, 1)], to: path, after: nil) } == .notPermitted, "\(path)")
                    #expect(await datasetReason { try await engine.removeRevisions(of: path, keepingNewest: 1) } == .notPermitted, "\(path)")
                }
                #expect(await datasetReason { try await engine.verify(foreign) } == .notPermitted)
                #expect(try files(outside) == ["data"])
            }
        }
    }
}
