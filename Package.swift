// swift-tools-version: 6.2
// SPDX-License-Identifier: Apache-2.0
import PackageDescription

// Written by Scripts/vendor_duckdb.py as the search paths of the vendored sources.
let duckDBHeaders = [
    "src/include", "extension/core_functions/include", "extension/parquet/include",
    "extension/json/include", "extension/icu/include", "extension/icu/collation/include", "extension/icu/datetime/include",
    "extension/sqlite_scanner/include", "extension/sqlite_scanner/sqlite",
    "extension/sqlite_scanner/database-connector/src/include",
    "third_party/concurrentqueue", "third_party/fast_float", "third_party/fastpforlib",
    "third_party/fmt/include", "third_party/fsst", "third_party/httplib", "third_party/hyperloglog",
    "third_party/jaro_winkler", "third_party/jaro_winkler/details", "third_party/lz4",
    "third_party/brotli/include", "third_party/brotli/common", "third_party/brotli/dec",
    "third_party/brotli/enc", "third_party/mbedtls", "third_party/mbedtls/include",
    "third_party/mbedtls/library", "third_party/miniz", "third_party/parquet", "third_party/pcg",
    "third_party/pdqsort", "third_party/re2", "third_party/ska_sort", "third_party/skiplist",
    "third_party/snappy", "third_party/tdigest", "third_party/thrift", "third_party/utf8proc",
    "third_party/utf8proc/include", "third_party/vergesort", "third_party/yyjson/include",
    "third_party/zstd/include"
]

let package = Package(
    name: "Swift-Columnar",
    platforms: [.macOS(.v15), .iOS(.v18)],
    products: [.library(name: "Columnar", targets: ["Columnar"])],
    traits: [
        .trait(name: "JSON", description: "Reads and writes JSON files and adds DuckDB's JSON functions."),
        .trait(name: "ICU", description: "Adds time zones and collations for sorting by language."),
        .trait(name: "SQLite", description: "Reads SQLite databases with the system's SQLite library.")
    ],
    targets: [
        .target(name: "Columnar", dependencies: ["CDuckDB"], resources: [.copy("PrivacyInfo.xcprivacy")]),
        .target(
            name: "CDuckDB",
            exclude: ["VERSION", "UNICODE-LICENSE", "duckdb"],
            sources: ["units", "shim"],
            cxxSettings: duckDBHeaders.map { .headerSearchPath("duckdb/\($0)") } + [
                // DuckDB's debug checks don't compile in every configuration, and they are slow.
                .define("NDEBUG"),
                .define("DUCKDB_BUILD_LIBRARY"),
                // DuckDB hides the function that registers its extensions. Xcode links each target into one object
                // first, and Swift wouldn't find a hidden function there.
                .define("DUCKDB_STATIC_EXTENSION_LOADER_API", to: ""),
                .define("DUCKDB_EXTENSION_CORE_FUNCTIONS_LINKED", to: "1"),
                .define("DUCKDB_EXTENSION_PARQUET_LINKED", to: "1"),
                .define("DUCKDB_EXTENSION_JSON_LINKED", to: "1", .when(traits: ["JSON"])),
                .define("DUCKDB_EXTENSION_ICU_LINKED", to: "1", .when(traits: ["ICU"])),
                .define("DUCKDB_EXTENSION_SQLITE_SCANNER_LINKED", to: "1", .when(traits: ["SQLite"]))
            ],
            linkerSettings: [.linkedLibrary("sqlite3", .when(traits: ["SQLite"]))]
        ),
        .testTarget(name: "ColumnarTests", dependencies: ["Columnar"])
    ],
    swiftLanguageModes: [.v6],
    cxxLanguageStandard: .cxx17
)
