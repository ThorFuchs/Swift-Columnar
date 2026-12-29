#pragma clang attribute push([[clang::no_destroy]], apply_to = variable(is_global))
#include "../duckdb/src/function/table/version/pragma_version.cpp"
#pragma clang attribute pop
