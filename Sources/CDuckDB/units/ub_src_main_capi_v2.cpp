#pragma clang attribute push([[clang::no_destroy]], apply_to = variable(is_global))
#include "../duckdb/ub_src_main_capi_v2.cpp"
#pragma clang attribute pop
