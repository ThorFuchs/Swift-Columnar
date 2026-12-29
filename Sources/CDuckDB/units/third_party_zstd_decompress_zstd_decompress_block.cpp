#pragma clang attribute push([[clang::no_destroy]], apply_to = variable(is_global))
#include "../duckdb/third_party/zstd/decompress/zstd_decompress_block.cpp"
#pragma clang attribute pop
