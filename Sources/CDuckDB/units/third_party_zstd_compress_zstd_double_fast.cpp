#pragma clang attribute push([[clang::no_destroy]], apply_to = variable(is_global))
#include "../duckdb/third_party/zstd/compress/zstd_double_fast.cpp"
#pragma clang attribute pop
