#pragma clang attribute push([[clang::no_destroy]], apply_to = variable(is_global))
#include "../duckdb/ub_src_optimizer_compressed_materialization.cpp"
#pragma clang attribute pop
