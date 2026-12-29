#pragma clang attribute push([[clang::no_destroy]], apply_to = variable(is_global))
#include "../duckdb/src/execution/operator/filter/physical_filter.cpp"
#pragma clang attribute pop
