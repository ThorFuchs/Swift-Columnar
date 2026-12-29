#if DUCKDB_EXTENSION_JSON_LINKED
#pragma clang attribute push([[clang::no_destroy]], apply_to = variable(is_global))
#include "../duckdb/extension/json/json_schema_inference.cpp"
#pragma clang attribute pop
#endif
