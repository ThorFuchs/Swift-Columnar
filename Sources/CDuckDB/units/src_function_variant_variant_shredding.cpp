#pragma clang attribute push([[clang::no_destroy]], apply_to = variable(is_global))
#include "../duckdb/src/function/variant/variant_shredding.cpp"
#pragma clang attribute pop
