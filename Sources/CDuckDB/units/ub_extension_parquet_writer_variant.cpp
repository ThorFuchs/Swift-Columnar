#pragma clang attribute push([[clang::no_destroy]], apply_to = variable(is_global))
#include "../duckdb/ub_extension_parquet_writer_variant.cpp"
#pragma clang attribute pop
