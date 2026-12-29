#if DUCKDB_EXTENSION_ICU_LINKED
#pragma clang attribute push([[clang::no_destroy]], apply_to = variable(is_global))
#include "../duckdb/extension/icu/collation/generated/collation_data.cpp"
#pragma clang attribute pop
#endif
