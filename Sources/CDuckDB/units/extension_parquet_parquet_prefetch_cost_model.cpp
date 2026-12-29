#pragma clang attribute push([[clang::no_destroy]], apply_to = variable(is_global))
#include "../duckdb/extension/parquet/parquet_prefetch_cost_model.cpp"
#pragma clang attribute pop
