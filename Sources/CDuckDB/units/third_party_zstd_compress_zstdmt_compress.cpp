#pragma clang attribute push([[clang::no_destroy]], apply_to = variable(is_global))
#include "../duckdb/third_party/zstd/compress/zstdmt_compress.cpp"
#pragma clang attribute pop
