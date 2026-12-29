#pragma clang attribute push([[clang::no_destroy]], apply_to = variable(is_global))
#include "../duckdb/extension/core_functions/aggregate/variant/variant_group_object.cpp"
#pragma clang attribute pop
