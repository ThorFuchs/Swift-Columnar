#pragma clang attribute push([[clang::no_destroy]], apply_to = variable(is_global))
#include "../duckdb/src/main/extension/extension_install.cpp"
#pragma clang attribute pop
