#pragma clang attribute push([[clang::no_destroy]], apply_to = variable(is_global))
#include "../duckdb/src/execution/operator/csv_scanner/encode/csv_encoder.cpp"
#pragma clang attribute pop
