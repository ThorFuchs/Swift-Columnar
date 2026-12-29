#pragma clang attribute push([[clang::no_destroy]], apply_to = variable(is_global))
#include "../duckdb/src/function/cast/union/from_struct.cpp"
#pragma clang attribute pop
