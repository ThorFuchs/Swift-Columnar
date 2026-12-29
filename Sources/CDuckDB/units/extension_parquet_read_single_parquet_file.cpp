#pragma clang attribute push([[clang::no_destroy]], apply_to = variable(is_global))
#include "../duckdb/extension/parquet/read_single_parquet_file.cpp"
#pragma clang attribute pop
