# Changelog

## Unreleased

- `ColumnarEngine` runs SQL over Parquet and CSV files with DuckDB 2.0.1 and writes Parquet files.
- Traits `JSON` and `ICU` build in DuckDB's extensions for JSON files, time zones and collations. They are off by
  default.
- Trait `SQLite` reads SQLite databases. They are opened for reading only, and SQLite's own `ATTACH` is refused.
- The build contains neither DuckDB's extension loading nor its HTTP client.
