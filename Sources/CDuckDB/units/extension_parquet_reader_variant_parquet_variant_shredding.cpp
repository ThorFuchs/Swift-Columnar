#pragma clang attribute push([[clang::no_destroy]], apply_to = variable(is_global))
#include "../duckdb/extension/parquet/reader/variant/parquet_variant_shredding.cpp"
#pragma clang attribute pop
