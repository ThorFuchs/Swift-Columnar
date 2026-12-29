#pragma clang attribute push([[clang::no_destroy]], apply_to = variable(is_global))
#include "../duckdb/ub_src_execution.cpp"
#pragma clang attribute pop
