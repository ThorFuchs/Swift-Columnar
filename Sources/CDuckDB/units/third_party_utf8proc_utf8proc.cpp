#pragma clang attribute push([[clang::no_destroy]], apply_to = variable(is_global))
#include "../duckdb/third_party/utf8proc/utf8proc.cpp"
#pragma clang attribute pop
