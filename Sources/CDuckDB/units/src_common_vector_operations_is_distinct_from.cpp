#pragma clang attribute push([[clang::no_destroy]], apply_to = variable(is_global))
#include "../duckdb/src/common/vector_operations/is_distinct_from.cpp"
#pragma clang attribute pop
