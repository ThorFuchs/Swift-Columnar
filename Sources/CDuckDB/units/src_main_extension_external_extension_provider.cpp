#pragma clang attribute push([[clang::no_destroy]], apply_to = variable(is_global))
#include "../duckdb/src/main/extension/external_extension_provider.cpp"
#pragma clang attribute pop
