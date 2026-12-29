#if DUCKDB_EXTENSION_SQLITE_SCANNER_LINKED
#define sqlite3_open_v2 columnar_sqlite3_open_v2
#pragma clang attribute push([[clang::no_destroy]], apply_to = variable(is_global))
#include "../duckdb/extension/sqlite_scanner/database-connector/src/table_scan/filter_pushdown.cpp"
#pragma clang attribute pop
#endif
