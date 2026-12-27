// SPDX-License-Identifier: Apache-2.0
import Columnar
import Foundation
import Testing

@Suite struct SQLiteTests {
    #if SQLite
    /// Writes a database with the table `sales(id, region, amount, photo)` and three rows.
    private func writeDatabase(to path: String, writeAheadLog: Bool = false) throws {
        var data = try #require(Data(base64Encoded: database, options: .ignoreUnknownCharacters))
        // These two bytes of the header say which journal the database uses.
        if writeAheadLog { data[18] = 2; data[19] = 2 }
        try data.write(to: URL(fileURLWithPath: path))
    }

    @Test(arguments: [false, true]) func readsADatabase(writeAheadLog: Bool) async throws {
        try await withFolder { folder, engine in
            let path = folder + "/app.db"
            try writeDatabase(to: path, writeAheadLog: writeAheadLog)
            try await engine.query("ATTACH '\(path)' AS app (TYPE sqlite)")
            let rows = try await engine.query("SELECT * FROM app.sales ORDER BY id")
            #expect(rows.columns.map(\.type) == [.integer, .text, .double, .bytes])
            #expect(rows.row(0) == [.integer(1), .text("Süd"), .double(1.5), .bytes([0, 255])])
            #expect(rows.row(2) == [.integer(9_007_199_254_740_993), .text("Nord"), .null, .null])
            let sums = try await engine.query(
                "SELECT region, sum(amount) FROM sqlite_scan('\(path)', 'sales') GROUP BY region ORDER BY region")
            #expect(sums.row(1) == [.text("Süd"), .double(3.75)])
        }
    }

    @Test func neverChangesADatabase() async throws {
        try await withFolder { folder, engine in
            let path = folder + "/app.db"
            try writeDatabase(to: path)
            let before = try Data(contentsOf: URL(fileURLWithPath: path))
            // Without READ_ONLY, DuckDB asks SQLite for write access.
            try await engine.query("ATTACH '\(path)' AS app (TYPE sqlite)")
            for statement in ["INSERT INTO app.sales VALUES (4, 'West', 1, NULL)", "DELETE FROM app.sales",
                              "CREATE TABLE app.other(a INTEGER)", "DROP TABLE app.sales",
                              "SELECT * FROM sqlite_query('app', 'DELETE FROM sales')"] {
                #expect(await reason { try await engine.query(statement) } == .notPermitted, "\(statement)")
            }
            #expect(try Data(contentsOf: URL(fileURLWithPath: path)) == before)
            _ = await reason {
                try await engine.query("ATTACH '\(folder)/new.db' AS other (TYPE sqlite)")
                try await engine.query("CREATE TABLE other.t(a INTEGER)")
            }
            #expect(!FileManager.default.fileExists(atPath: folder + "/new.db"))
        }
    }

    @Test func staysInsideItsFolders() async throws {
        try await withFolder { folder, engine in
            let outside = folder + "-outside.db", created = folder + "-created.db"
            try writeDatabase(to: outside)
            try writeDatabase(to: folder + "/app.db")
            defer { for path in [outside, created] { try? FileManager.default.removeItem(atPath: path) } }
            try FileManager.default.createSymbolicLink(atPath: folder + "/link.db", withDestinationPath: outside)
            let detour = folder + "/../" + (outside as NSString).lastPathComponent
            for path in [outside, folder + "/link.db", detour, "file:" + outside] {
                #expect(await reason { try await engine.query("ATTACH '\(path)' AS other (TYPE sqlite)") } == .notPermitted, "\(path)")
                #expect(await reason { try await engine.query("SELECT * FROM sqlite_scan('\(path)', 'sales')") } == .notPermitted, "\(path)")
            }
            // SQLite's own ATTACH knows nothing of DuckDB's folders.
            for options in ["TYPE sqlite", "TYPE sqlite, READ_ONLY"] {
                try await engine.query("ATTACH '\(folder)/app.db' AS app (\(options))")
                for path in [outside, created] {
                    for statement in ["ATTACH ''\(path)'' AS other", "VACUUM INTO ''\(path)''"] {
                        #expect(await reason { try await engine.query("SELECT * FROM sqlite_query('app', '\(statement)')") } != nil, "\(statement)")
                    }
                }
                #expect(await reason { try await engine.query("SELECT * FROM sqlite_query('app', 'SELECT * FROM other.sales')") } != nil)
                #expect(try await engine.query("SELECT count(*) FROM app.sales").row(0) == [.integer(3)])
                try await engine.query("DETACH app")
            }
            #expect(!FileManager.default.fileExists(atPath: created))
        }
    }

    private let database = """
        U1FMaXRlIGZvcm1hdCAzAAIAAQEAQCAgAAAAAgAAAAIAAAAAAAAAAAAAAAEAAAAEAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
        AAAAAAACAC6dmA0AAAABAZcAAZcAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
        AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
        AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
        AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABnAQcXFxcBgS10YWJsZXNhbGVzc2FsZXMCQ1JFQVRFIFRBQkxFIHNhbGVz
        KGlkIGludGVnZXIgcHJpbWFyeSBrZXksIHJlZ2lvbiB0ZXh0LCBhbW91bnQgcmVhbCwgcGhvdG8gYmxvYikNAAAAAwHGAAHrAcYB2QAAAAAAAAAAAAAAAAAA
        AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
        AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
        AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
        AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
        AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAEQMFABUHAFPDvGRAAgAAAAAAAAmQgICA
        gICAAQUAFQAATm9yZBMBBQAVBxBTw7xkP/gAAAAAAAAA/w==
        """
    #else
    @Test func isNotPartOfTheDefaultBuild() async throws {
        #expect(await reason { try await ColumnarEngine().query("SELECT * FROM sqlite_scan('/x', 'y')") } == .invalidStatement)
    }
    #endif
}
