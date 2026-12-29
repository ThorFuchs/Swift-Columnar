#pragma clang attribute push([[clang::no_destroy]], apply_to = variable(is_global))
#include "../duckdb/ub_extension_core_functions_scalar_array.cpp"
#pragma clang attribute pop
