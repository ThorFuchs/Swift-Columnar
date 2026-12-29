#if DUCKDB_EXTENSION_ICU_LINKED
#pragma clang attribute push([[clang::no_destroy]], apply_to = variable(is_global))
#include "../duckdb/extension/icu/icu-current.cpp"
#pragma clang attribute pop
#endif
