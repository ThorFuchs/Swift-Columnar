#if DUCKDB_EXTENSION_JSON_LINKED
#pragma clang attribute push([[clang::no_destroy]], apply_to = variable(is_global))
#include "../duckdb/ub_extension_json_json_functions.cpp"
#pragma clang attribute pop
#endif
