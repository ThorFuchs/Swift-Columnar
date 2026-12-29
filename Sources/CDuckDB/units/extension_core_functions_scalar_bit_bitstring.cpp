#pragma clang attribute push([[clang::no_destroy]], apply_to = variable(is_global))
#include "../duckdb/extension/core_functions/scalar/bit/bitstring.cpp"
#pragma clang attribute pop
