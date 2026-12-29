# Changelog

Until 1.0, a new minor version (0.2.0) can change the API. Patch versions (0.1.1) don't.

## 0.1.1

- A process that ends while a statement still runs no longer crashes. `exit()`, which quitting an app calls too, destroyed
  DuckDB's global objects while other threads were using them. They now stay until the process is gone.

## 0.1.0

The first tagged version.

- `ColumnarEngine` runs SQL over Parquet and CSV files with DuckDB 2.0.1 and writes Parquet files.
- `ColumnarEngine(sharing:)` makes a second connection to an engine's database, so a long statement doesn't hold up others.
- Traits `JSON` and `ICU` build in DuckDB's extensions for JSON files, time zones and collations. They are off by
  default.
- Trait `SQLite` reads SQLite databases. They are opened for reading only, and SQLite's own `ATTACH` is refused.
- Datasets with revisions: `publish(_:to:after:)` adds, replaces and removes named Parquet files in one step,
  `revision(of:number:)` opens a published state, `verify(_:)` checks its files and `removeRevisions(of:keepingNewest:)`
  deletes old ones.
- The build contains neither DuckDB's extension loading nor its HTTP client.
