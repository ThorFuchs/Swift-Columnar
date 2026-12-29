// SPDX-License-Identifier: Apache-2.0
import Columnar
import Foundation
import Testing

@Suite struct SharingTests {
    @Test func aSecondEngineAnswersWhileTheFirstIsBusy() async throws {
        let engine = try ColumnarEngine()
        try await engine.query("CREATE TABLE sales AS SELECT i AS id FROM range(100000) t(i)")
        let pages = try ColumnarEngine(sharing: engine)
        // Would take far longer than this test.
        let long = Task { try await engine.query("SELECT sum(a.i * b.i) FROM range(10000000) a(i), range(1000000) b(i) WHERE (a.i + b.i) % 3 = 0") }
        try await Task.sleep(for: .milliseconds(200))
        for start in [0, 50_000, 99_990] {
            let page = try await pages.query("SELECT id FROM sales WHERE id >= ? ORDER BY id LIMIT 10", [.integer(Int128(start))])
            #expect(page["id"]?.values == (start..<start + 10).map { .integer(Int128($0)) })
        }
        long.cancel()
        // `.cancelled` proves that the statement was still running after the pages had arrived.
        await #expect(throws: ColumnarError.cancelled) { try await long.value }
        #expect(try await engine.query("SELECT count(*) FROM sales").row(0) == [.integer(100_000)])
    }

    @Test func cancellingOneEngineLeavesTheOtherAlone() async throws {
        let engine = try ColumnarEngine(), other = try ColumnarEngine(sharing: engine)
        let long = Task { try await engine.query("SELECT sum(a.i * b.i) FROM range(10000000) a(i), range(1000000) b(i) WHERE (a.i + b.i) % 3 = 0") }
        async let count = other.query("SELECT count(*) FROM range(200000000) t(i) WHERE i % 7 = 0")
        try await Task.sleep(for: .milliseconds(50))
        long.cancel()
        await #expect(throws: ColumnarError.cancelled) { try await long.value }
        #expect(try await count.row(0) == [.integer(28_571_429)])
    }

    @Test func bothSeeTheSameTablesUntilTheLastEngineIsReleased() async throws {
        var first: ColumnarEngine? = try ColumnarEngine()
        let second = try ColumnarEngine(sharing: #require(first))
        try await second.query("CREATE TABLE t AS SELECT 42 AS n")
        #expect(try await first?.query("SELECT n FROM t").row(0) == [.integer(42)])
        try await first?.query("CREATE TEMP TABLE mine AS SELECT 1 AS n")
        #expect(await reason { try await second.query("SELECT n FROM mine") } == .invalidStatement)
        first = nil
        #expect(try await second.query("SELECT n FROM t").row(0) == [.integer(42)])
    }

    #if os(macOS) || os(Linux)
    // exit() used to destroy DuckDB's global objects while the statements were using them. The crash was a matter of
    // timing, so this often passed without the fix. Scripts/check_symbols.py proves that no such object is left.
    @Test(arguments: [1, 5, 20, 60]) func theProcessCanEndWhileStatementsRun(milliseconds: Int) async {
        await #expect(processExitsWith: .success) { [milliseconds] in
            let engine = try ColumnarEngine()
            for _ in 0..<8 {
                let other = try ColumnarEngine(sharing: engine)
                Task.detached {
                    while true { try await other.query("SELECT i AS \"order\" FROM range(1000) t(i) ORDER BY \"order\" DESC LIMIT 1") }
                }
            }
            try await Task.sleep(for: .milliseconds(milliseconds))
            exit(EXIT_SUCCESS)
        }
    }
    #endif

    @Test func theLimitsHoldForBoth() async throws {
        try await withFolder { folder, _ in
            let first = try ColumnarEngine(.init(folders: [folder], memoryLimitInBytes: 48 << 20, threads: 2))
            let engine = try ColumnarEngine(sharing: first)
            let path = folder + "/a.parquet"
            try await engine.writeParquet("SELECT 1 AS n", to: path)
            #expect(try await first.query("SELECT n FROM read_parquet(?)", [.text(path)]).row(0) == [.integer(1)])
            #expect(await reason { try await engine.query("SELECT * FROM read_csv('/etc/hosts')") } == .notPermitted)
            for statement in ["SET memory_limit = '10GB'", "SET allowed_directories = ['/']", "SET lock_configuration = false"] {
                #expect(await reason { try await engine.query(statement) } == .notPermitted, "\(statement)")
            }
            #expect(try await engine.query("SELECT current_setting('threads')").row(0) == [.integer(2)])
            // Tables of one engine count towards the limit of both.
            #expect(await reason {
                for index in 0..<8 {
                    try await (index % 2 == 0 ? first : engine).query("CREATE TABLE t\(index) AS SELECT hash(i) AS h, hash(i + 1) AS g FROM range(1000000) t(i)")
                }
            } == .outOfMemory)
        }
    }

    @Test func revisionsWorkOnASharedEngine() async throws {
        try await withFolder { folder, engine in
            let other = try ColumnarEngine(sharing: engine)
            let sales = folder + "/sales"
            let revision = try await engine.publish([.put("a", sql: "SELECT 7 AS n")], to: sales, after: nil)
            #expect(try await other.query("SELECT n FROM \(revision.sql)").row(0) == [.integer(7)])
            #expect(try await other.revision(of: sales) == revision)
        }
    }
}
