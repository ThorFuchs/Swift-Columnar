# Swift-Columnar

Query Parquet files and large tables from Swift, inside your app. A thin package around
[DuckDB](https://duckdb.org) 2.0.1 for macOS, iOS and Linux.

**Before 1.0.** A new minor version can change the API, see the [changelog](CHANGELOG.md).

```swift
import Columnar

let engine = try ColumnarEngine(.init(folders: [dataFolder]))
let result = try await engine.query(
    """
    SELECT region, sum(amount) AS total
    FROM read_parquet(?)
    GROUP BY region ORDER BY total DESC
    """,
    [.text(dataFolder + "/sales.parquet")])

for row in 0..<result.rowCount {
    print(result.row(row))
}

try await engine.writeParquet("SELECT * FROM read_csv(?)", [.text(dataFolder + "/raw.csv")],
                              to: dataFolder + "/raw.parquet")
```

## What it does

- **One engine, two functions.** `query` runs one SQL statement and returns typed columns. `writeParquet` writes the
  result of a query to a file. DuckDB's SQL does the rest.
- **Exact numbers.** Integers have up to 128 bits and decimals keep their scale. A value that has no Swift type fails
  with a typed error instead of being rounded.
- **No surprises in size.** A result with more rows than allowed fails instead of being cut off. DuckDB uses at most
  512 MB for data unless you choose another limit.
- **Cancellation.** Cancelling the task stops the statement.
- **Reading while something long runs.** One engine runs its statements one after another. `ColumnarEngine(sharing: engine)`
  adds a connection to the same database, with the same tables, folders and limits. Its statements don't wait for the
  first engine's.

## Datasets with revisions

A dataset is a folder of Parquet files that grows with every feed. Each change publishes a new revision, and a query
always sees exactly one of them, never a half-finished update.

```swift
let sales = dataFolder + "/sales"
let current = try await engine.revision(of: sales)   // nil for a new dataset

let next = try await engine.publish([
    .put("2026-12", sql: "SELECT * FROM read_csv(?)", parameters: [.text(feed)]),
    .remove("2023-12")
], to: sales, after: current)

let total = try await engine.query("SELECT sum(amount) FROM \(next.sql)")
```

- **Parts have names.** Publishing `2026-12` again replaces that month instead of doubling it. The other files are taken
  over and not copied.
- **All or nothing.** If a query fails, the task is cancelled or the process ends, the current revision stays. A part with
  other columns than the rest is refused.
- **No lost updates.** If someone else published after `current`, the call fails with `.conflict`. Read the newest revision
  and try again.
- **Earlier revisions stay** until you call `removeRevisions(of:keepingNewest:)`. It also deletes what an interrupted call
  left behind. A statement that still uses a removed revision fails.
- **Damage is an error.** Missing files and wrong sizes are found when a revision is opened, changed contents with
  `verify(_:)`.

The folder belongs to the dataset, so keep no other files in it. It needs a file system with hard links and file locks,
such as APFS or ext4. Network folders and synced folders such as iCloud Drive aren't supported.

## What it can't do

- **It reads and writes only in the folders you name.** A statement can't change that, the memory limit or any other
  setting. Paths and symbolic links that lead out of these folders are refused.
- **No network and no extensions.** The code that downloads and loads extensions and the HTTP client aren't part of
  the build. Parquet and CSV are built in. JSON, time zones and collations are [traits](#traits).
- **No database file.** Tables live in memory until the engine is released. For app data use a database such as
  [Swift-SQLite](https://github.com/ThorFuchs/Swift-SQLite).
- Lists, structs, intervals, times, UUIDs and enums have no Swift type yet. Cast them in SQL, for example
  `CAST(tags AS VARCHAR)`.

## Traits

They are off by default, and code for a trait that is off isn't compiled.

| Trait | Adds | Size |
|---|---|---|
| `JSON` | `read_json`, `COPY … (FORMAT json)` and DuckDB's JSON functions | about 1 MB |
| `ICU` | Time zones such as `timezone('Europe/Berlin', instant)` and sorting with `COLLATE de` | about 2 MB |
| `SQLite` | Reading SQLite databases with `ATTACH … (TYPE sqlite)` or `sqlite_scan` | about 1 MB |

```swift
.package(url: "https://github.com/ThorFuchs/Swift-Columnar.git", from: "0.1.0", traits: ["JSON", "ICU", "SQLite"])
```

JSON columns arrive as text. With `ICU` the engine's own time zone is UTC, not the device's, so that a query gives the
same result everywhere. Name another zone in the statement.

`SQLite` uses the SQLite library of the system, on Linux from `libsqlite3-dev`. It opens every database for reading only,
and only in the engine's folders. A database with a
write-ahead log gets its `-wal` and `-shm` files if they are missing. Write app data with a package such as Swift-SQLite,
which can stay open meanwhile:

```swift
try await engine.query("ATTACH '\(dataFolder)/app.db' AS app (TYPE sqlite)")
let totals = try await engine.query("SELECT region, sum(amount) FROM app.sales GROUP BY region")
```

## Install

```swift
.package(url: "https://github.com/ThorFuchs/Swift-Columnar.git", from: "0.1.0")
```

It needs Swift 6.2, macOS 15 or iOS 18. The package compiles DuckDB from source. The first build takes several
minutes, later ones don't repeat it. Expect an app to grow by up to 40 MB before compression.

Debug builds compile DuckDB without optimization, so measure in release builds.

## Update DuckDB

```sh
git clone --depth 1 --branch v2.0.1 https://github.com/duckdb/duckdb.git /tmp/duckdb
git clone https://github.com/duckdb/duckdb-sqlite.git /tmp/duckdb-sqlite
git -C /tmp/duckdb-sqlite checkout <GIT_TAG in /tmp/duckdb/.github/config/extensions/sqlite_scanner.cmake>
git -C /tmp/duckdb-sqlite submodule update --init database-connector
python3 Scripts/vendor_duckdb.py /tmp/duckdb /tmp/duckdb-sqlite
swift test -c release
swift test -c release --traits JSON,ICU,SQLite
python3 Scripts/check_symbols.py .build
```

The sources in `Sources/CDuckDB/duckdb` are copied without changes, apart from what DuckDB's own packaging script
generates. The last command checks that they can neither load code nor open a connection.

## License

Apache 2.0 for the Swift code. DuckDB is under the MIT license. Its license and those of the libraries it contains are
next to their sources in [Sources/CDuckDB/duckdb](Sources/CDuckDB/duckdb). The `ICU` trait contains data from the
Unicode Consortium under the [Unicode License](Sources/CDuckDB/UNICODE-LICENSE).
