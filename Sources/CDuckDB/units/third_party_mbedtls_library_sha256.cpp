#pragma clang attribute push([[clang::no_destroy]], apply_to = variable(is_global))
#include "../duckdb/third_party/mbedtls/library/sha256.cpp"
#pragma clang attribute pop
