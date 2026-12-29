#if DUCKDB_EXTENSION_JSON_LINKED
#pragma clang attribute push([[clang::no_destroy]], apply_to = variable(is_global))
#include "../duckdb/extension/json/serialize_json.cpp"
#pragma clang attribute pop
#endif
