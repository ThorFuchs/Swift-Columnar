// SPDX-License-Identifier: Apache-2.0
import Columnar
import Foundation
import Testing

@Suite struct JSONTests {
    #if JSON
    @Test func readsAndWritesJSONFiles() async throws {
        try await withFolder { folder, engine in
            let path = folder + "/sales.json"
            try Data("""
                {"id": 9007199254740993, "region": "Süd", "tags": ["a", "b"]}
                {"id": 2, "region": null, "tags": []}
                """.utf8).write(to: URL(fileURLWithPath: path))
            let result = try await engine.query("SELECT id, region, tags[1] AS tag FROM read_json(?) ORDER BY id", [.text(path)])
            #expect(result.row(0) == [.integer(2), .null, .null])
            #expect(result.row(1) == [.integer(9_007_199_254_740_993), .text("Süd"), .text("a")])
            try await engine.query("COPY (SELECT 1 AS n) TO '\(folder)/out.json' (FORMAT json)")
            #expect(try String(contentsOfFile: folder + "/out.json", encoding: .utf8) == "{\"n\":1}\n")
        }
    }

    @Test func aJSONColumnIsText() async throws {
        let result = try await ColumnarEngine().query("""
            SELECT '{"a": [1, 2]}'::JSON AS document, json_extract_string('{"a": [1, "x"]}', '$.a[1]') AS value
            """)
        #expect(result.columns.map(\.type) == [.text, .text])
        #expect(result.row(0) == [.text("{\"a\": [1, 2]}"), .text("x")])
    }

    @Test func jsonStaysInsideTheFolders() async throws {
        try await withFolder { folder, engine in
            let outside = folder + "-outside.json"
            try Data("{\"secret\": 1}".utf8).write(to: URL(fileURLWithPath: outside))
            defer { try? FileManager.default.removeItem(atPath: outside) }
            try FileManager.default.createSymbolicLink(atPath: folder + "/link.json", withDestinationPath: outside)
            for path in [outside, folder + "/link.json", folder + "/../" + (outside as NSString).lastPathComponent] {
                #expect(await reason { try await engine.query("SELECT * FROM read_json(?)", [.text(path)]) } == .notPermitted, "\(path)")
                #expect(await reason { try await engine.query("COPY (SELECT 1) TO '\(path)' (FORMAT json)") } == .notPermitted, "\(path)")
            }
            #expect(await reason { try await engine.query("SELECT * FROM read_json('https://example.com/a.json')") } != nil)
            #expect(try String(contentsOfFile: outside, encoding: .utf8) == "{\"secret\": 1}")
        }
    }
    #else
    @Test func isNotPartOfTheDefaultBuild() async throws {
        #expect(await reason { try await ColumnarEngine().query("SELECT json_valid('1')") } == .invalidStatement)
    }
    #endif
}

@Suite struct ICUTests {
    #if ICU
    @Test func convertsTimeZonesWithDaylightSaving() async throws {
        let result = try await ColumnarEngine().query("""
            SELECT timezone('Europe/Berlin', '2026-07-01 12:00:00+00'::TIMESTAMPTZ)::VARCHAR AS summer,
                   timezone('Europe/Berlin', '2026-12-01 12:00:00+00'::TIMESTAMPTZ)::VARCHAR AS winter,
                   timezone('Europe/Berlin', '2026-07-01 12:00:00'::TIMESTAMP) AS instant
            """)
        #expect(result.columns[2].type == .instant)
        #expect(result.row(0) == [.text("2026-07-01 14:00:00"), .text("2026-12-01 13:00:00"),
                                  .timestamp(microsecondsSince1970: 1_782_900_000_000_000)])
    }

    @Test func sortsByLanguage() async throws {
        let result = try await ColumnarEngine().query(
            "SELECT word FROM (VALUES ('Zebra'), ('Äpfel'), ('Bär'), ('apfel')) t(word) ORDER BY word COLLATE de")
        #expect(result["word"]?.values == [.text("apfel"), .text("Äpfel"), .text("Bär"), .text("Zebra")])
    }
    #else
    @Test func isNotPartOfTheDefaultBuild() async throws {
        #expect(await reason { try await ColumnarEngine().query("SELECT 'a' COLLATE de") } == .invalidStatement)
    }
    #endif

    /// The device's time zone must not change a result, whether or not the trait is on.
    @Test func instantsPrintInUTC() async throws {
        let first = try ColumnarEngine()
        for engine in [first, try ColumnarEngine(sharing: first)] {
            let result = try await engine.query("SELECT '2026-07-01 12:00:00+00'::TIMESTAMPTZ::VARCHAR")
            #expect(result.row(0) == [.text("2026-07-01 12:00:00+00")])
            #expect(await reason { try await engine.query("SET TimeZone = 'Europe/Berlin'") } != nil)
        }
    }
}
