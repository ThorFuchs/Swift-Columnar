// SPDX-License-Identifier: Apache-2.0
import Columnar
import Foundation
import Testing

/// Runs a test with its own folder and an engine that may use it.
func withFolder(_ body: (String, ColumnarEngine) async throws -> Void) async throws {
    let folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
        .appendingPathComponent("columnar-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    try await body(folder.path, ColumnarEngine(.init(folders: [folder.path])))
}

func reason(_ body: () async throws -> Void) async -> ColumnarError.Reason? {
    do { try await body(); return nil } catch ColumnarError.statementFailed(let reason, _) { return reason } catch { return nil }
}

@Suite struct QueryTests {
    @Test func parquetRoundTripKeepsExactValues() async throws {
        try await withFolder { folder, engine in
            let path = folder + "/it's sales.parquet"
            let rows = try await engine.writeParquet("""
                SELECT * FROM (VALUES ('Süd', 0.10::DECIMAL(18,2), 9007199254740993), ('Süd', 0.20, 1), ('Nord', NULL, 2)) t(region, amount, id)
                """, to: path)
            #expect(rows == 3)
            let result = try await engine.query(
                "SELECT region, sum(amount) AS total, sum(id) AS ids FROM read_parquet(?) GROUP BY region ORDER BY region", [.text(path)])
            #expect(result.columns.map(\.name) == ["region", "total", "ids"])
            #expect(result.columns.map(\.type) == [.text, .decimal(scale: 2), .integer])
            #expect(result.row(0) == [.text("Nord"), .null, .integer(2)])
            #expect(result.row(1) == [.text("Süd"), .decimal(.init(unscaled: 30, scale: 2)), .integer(9_007_199_254_740_994)])
            #expect(result["total"]?.values.count == 2)
            #expect(result["Total"] == nil)
        }
    }

    @Test func parametersComeBackUnchanged() async throws {
        let engine = try ColumnarEngine()
        let largest = (0..<38).reduce(Int128(1)) { power, _ in power * 10 } - 1
        let values: [ColumnarValue] = [
            .null, .boolean(true), .integer(0), .integer(-1), .integer(Int128(Int64.min)), .integer(.max), .integer(.min + 1),
            .decimal(.init(unscaled: -largest, scale: 38)), .decimal(.init(unscaled: 5, scale: 3)), .double(-0.5),
            .text(""), .text("it's 👩‍👩‍👧 e\u{301}"), .text("a\0b"), .text(String(repeating: "lang ", count: 1_000)),
            .bytes([]), .bytes([0, 255, 0]), .date(daysSince1970: -1), .timestamp(microsecondsSince1970: -1)
        ]
        for value in values {
            let result = try await engine.query("SELECT ?", [value])
            #expect(result.columns[0].values == [value], "\(value)")
        }
    }

    @Test func readsEveryIntegerAndTimeType() async throws {
        let engine = try ColumnarEngine()
        let result = try await engine.query("""
            SELECT (-128)::TINYINT, (-32768)::SMALLINT, (-2147483648)::INTEGER, 255::UTINYINT, 65535::USMALLINT, 4294967295::UINTEGER,
                   18446744073709551615::UBIGINT, 1.5::FLOAT, 12.5::DECIMAL(4,1), 12.5::DECIMAL(9,1),
                   '1970-01-01 00:00:01'::TIMESTAMP_S, '1970-01-01 00:00:01'::TIMESTAMP_MS, '1970-01-01 00:00:01'::TIMESTAMP_NS, NULL
            """)
        let second = ColumnarValue.timestamp(microsecondsSince1970: 1_000_000)
        #expect(result.row(0) == [
            .integer(-128), .integer(-32_768), .integer(-2_147_483_648), .integer(255), .integer(65_535), .integer(4_294_967_295),
            .integer(18_446_744_073_709_551_615), .double(1.5), .decimal(.init(unscaled: 125, scale: 1)),
            .decimal(.init(unscaled: 125, scale: 1)), second, second, second, .null
        ])
    }

    @Test func manyRowsAndNullsAcrossChunks() async throws {
        let engine = try ColumnarEngine()
        let result = try await engine.query("SELECT CASE WHEN i % 7 = 0 THEN NULL ELSE i END AS n FROM range(10000) t(i) ORDER BY i")
        #expect(result.rowCount == 10_000)
        #expect(result["n"]?.values == (0..<10_000).map { $0 % 7 == 0 ? .null : .integer($0) })
    }

    @Test func aResultIsNeverCutOff() async throws {
        let engine = try ColumnarEngine()
        #expect(try await engine.query("SELECT * FROM range(5000)", maximumRows: 5_000).rowCount == 5_000)
        await #expect(throws: ColumnarError.tooManyRows(limit: 4_999)) {
            try await engine.query("SELECT * FROM range(5000)", maximumRows: 4_999)
        }
    }

    @Test func refusesWhatItCannotRepresent() async throws {
        let engine = try ColumnarEngine()
        await #expect(throws: ColumnarError.unsupportedType(column: "list")) { try await engine.query("SELECT [1, 2] AS list") }
        await #expect(throws: ColumnarError.unsupportedValue(column: "d")) { try await engine.query("SELECT 'infinity'::DATE AS d") }
        await #expect(throws: ColumnarError.unsupportedValue(column: "t")) {
            try await engine.query("SELECT '1970-01-01 00:00:00.000000001'::TIMESTAMP_NS AS t")
        }
    }

    @Test func reportsReasons() async throws {
        try await withFolder { folder, engine in
            #expect(await reason { try await engine.query("SELEC 1") } == .invalidStatement)
            #expect(await reason { try await engine.query("SELECT x") } == .invalidStatement)
            #expect(await reason { try await engine.query("SELECT 1; SELECT 2") } == .invalidStatement)
            #expect(await reason { try await engine.query("SELECT ?") } == .invalidStatement)
            #expect(await reason { try await engine.query("SELECT 'x'::INTEGER") } == .value)
            #expect(await reason { try await engine.query("SELECT * FROM '\(folder)/missing.parquet'") } == .file)
            try Data("no parquet".utf8).write(to: URL(fileURLWithPath: folder + "/broken.parquet"))
            #expect(await reason { try await engine.query("SELECT * FROM '\(folder)/broken.parquet'") } != nil)
            #expect(try await engine.query("SELECT 1").rowCount == 1)
        }
    }

    @Test func namesTheVendoredVersion() async throws {
        #expect(ColumnarEngine.duckDBVersion == "v2.0.1")
        #expect(try await ColumnarEngine().query("SELECT version()").row(0) == [.text("v2.0.1")])
    }

    @Test func decimalsPrintPlainly() {
        #expect(ColumnarDecimal(unscaled: -50, scale: 2).description == "-0.50")
        #expect(ColumnarDecimal(unscaled: 5, scale: 3).description == "0.005")
        #expect(ColumnarDecimal(unscaled: 1_234, scale: 1).description == "123.4")
        #expect(ColumnarDecimal(unscaled: 7, scale: 0).description == "7")
    }
}

@Suite struct IsolationTests {
    @Test func staysInsideItsFolders() async throws {
        try await withFolder { folder, engine in
            let outside = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path + "/columnar-outside-\(UUID().uuidString).csv"
            try Data("secret\n1\n".utf8).write(to: URL(fileURLWithPath: outside))
            defer { try? FileManager.default.removeItem(atPath: outside) }
            try FileManager.default.createSymbolicLink(atPath: folder + "/link.csv", withDestinationPath: outside)
            let name = (outside as NSString).lastPathComponent
            for path in [outside, folder + "/link.csv", "\(folder)/../\(name)", "\(folder)/x/../../\(name)"] {
                #expect(await reason { try await engine.query("SELECT * FROM read_csv(?)", [.text(path)]) } == .notPermitted, "\(path)")
                #expect(await reason { try await engine.writeParquet("SELECT 1", to: path) } == .notPermitted, "\(path)")
            }
            #expect(try String(contentsOfFile: outside, encoding: .utf8) == "secret\n1\n")
            #expect(await reason { try await engine.query("ATTACH '\(outside).db' AS other") } == .notPermitted)
        }
    }

    @Test func hasNoNetworkAndNoExtensions() async throws {
        // Even a folder that holds a file with the right name doesn't help, because the code to load it is missing.
        let engine = try ColumnarEngine(.init(folders: ["/"]))
        for statement in ["INSTALL httpfs", "LOAD httpfs", "LOAD '/tmp/x.duckdb_extension'",
                          "SELECT * FROM read_csv('https://example.com/a.csv')", "SELECT * FROM read_parquet('s3://bucket/a.parquet')"] {
            #expect(await reason { try await engine.query(statement) } != nil, "\(statement)")
        }
    }

    @Test func settingsAreLocked() async throws {
        let engine = try ColumnarEngine(.init(memoryLimitInBytes: 64 << 20, threads: 2))
        for statement in ["SET memory_limit = '10GB'", "SET enable_external_access = true", "SET allowed_directories = ['/']",
                          "SET lock_configuration = false", "RESET memory_limit", "PRAGMA threads = 8"] {
            #expect(await reason { try await engine.query(statement) } == .notPermitted, "\(statement)")
        }
        #expect(try await engine.query("SELECT current_setting('threads')").row(0) == [.integer(2)])
    }

    @Test func memoryLimitHoldsAndTheTemporaryFolderHelps() async throws {
        let sort = "SELECT count(*) FROM (SELECT i, hash(i) AS h, i::VARCHAR || 'padding to make rows wide' AS s FROM range(2000000) t(i) ORDER BY h, s LIMIT 1999999)"
        let small = try ColumnarEngine(.init(memoryLimitInBytes: 48 << 20, threads: 2))
        #expect(await reason { try await small.query(sort) } == .outOfMemory)
        #expect(try await small.query("SELECT 1").rowCount == 1)
        try await withFolder { folder, _ in
            let spilling = try ColumnarEngine(.init(memoryLimitInBytes: 48 << 20, threads: 2, temporaryFolder: folder + "/spill"))
            #expect(try await spilling.query(sort).row(0) == [.integer(1_999_999)])
        }
    }

    @Test func cancellationStopsAStatement() async throws {
        let engine = try ColumnarEngine()
        let task = Task { try await engine.query("SELECT sum(a.i * b.i) FROM range(10000000) a(i), range(1000000) b(i) WHERE (a.i + b.i) % 3 = 0") }
        try await Task.sleep(for: .milliseconds(200))
        let clock = ContinuousClock(), start = clock.now
        task.cancel()
        await #expect(throws: ColumnarError.cancelled) { try await task.value }
        #expect(clock.now - start < .seconds(5))
        #expect(try await engine.query("SELECT 1").rowCount == 1)
    }

    @Test func refusesBadConfigurations() {
        #expect(throws: ColumnarError.self) { try ColumnarEngine(.init(folders: ["relative"])) }
        #expect(throws: ColumnarError.self) { try ColumnarEngine(.init(memoryLimitInBytes: 0)) }
        #expect(throws: ColumnarError.self) { try ColumnarEngine(.init(threads: 0)) }
    }
}
