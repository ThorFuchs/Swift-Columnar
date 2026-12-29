#pragma clang attribute push([[clang::no_destroy]], apply_to = variable(is_global))
#include "../duckdb/src/main/capi/v1/profiling_info-c.cpp"
#pragma clang attribute pop
