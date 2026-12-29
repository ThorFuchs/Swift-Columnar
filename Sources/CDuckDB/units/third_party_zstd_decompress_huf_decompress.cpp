#pragma clang attribute push([[clang::no_destroy]], apply_to = variable(is_global))
#include "../duckdb/third_party/zstd/decompress/huf_decompress.cpp"
#pragma clang attribute pop
