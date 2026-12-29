#pragma clang attribute push([[clang::no_destroy]], apply_to = variable(is_global))
#include "../duckdb/extension/core_functions/lambda_functions.cpp"
#pragma clang attribute pop
