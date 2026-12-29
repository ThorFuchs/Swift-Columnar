#pragma clang attribute push([[clang::no_destroy]], apply_to = variable(is_global))
#include "../duckdb/extension/parquet/parquet_file_metadata_cache.cpp"
#pragma clang attribute pop
