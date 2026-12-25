# Working on Swift-Columnar

- Keep it thin. DuckDB's SQL is the interface. Don't add a query builder, a data frame or a database file.
- Never edit `Sources/CDuckDB/duckdb` or `units`. Run `Scripts/vendor_duckdb.py` with a stable DuckDB release.
- No extension loading and no network. `Scripts/check_symbols.py` has to pass after every update.
- Never round, cut off or guess. A value or result that can't be returned completely is a typed error.
- A new setting goes into `Configuration` and is locked before the first statement runs.
- Run `swift test -c release` before pushing. Don't infer Apple results from Linux.
- No tag or release without the owner.
