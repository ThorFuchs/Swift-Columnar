#pragma clang attribute push([[clang::no_destroy]], apply_to = variable(is_global))
#include "../duckdb/extension/parquet/zstd_file_system.cpp"
#pragma clang attribute pop
