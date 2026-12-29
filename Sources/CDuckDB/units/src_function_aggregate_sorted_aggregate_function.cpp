#pragma clang attribute push([[clang::no_destroy]], apply_to = variable(is_global))
#include "../duckdb/src/function/aggregate/sorted_aggregate_function.cpp"
#pragma clang attribute pop
