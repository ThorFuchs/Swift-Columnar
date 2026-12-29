#pragma clang attribute push([[clang::no_destroy]], apply_to = variable(is_global))
#include "../duckdb/src/optimizer/matcher/expression_matcher.cpp"
#pragma clang attribute pop
