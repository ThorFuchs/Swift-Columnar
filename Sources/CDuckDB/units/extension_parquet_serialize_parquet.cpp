#pragma clang attribute push([[clang::no_destroy]], apply_to = variable(is_global))
#include "../duckdb/extension/parquet/serialize_parquet.cpp"
#pragma clang attribute pop
