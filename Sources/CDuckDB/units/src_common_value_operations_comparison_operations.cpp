#pragma clang attribute push([[clang::no_destroy]], apply_to = variable(is_global))
#include "../duckdb/src/common/value_operations/comparison_operations.cpp"
#pragma clang attribute pop
