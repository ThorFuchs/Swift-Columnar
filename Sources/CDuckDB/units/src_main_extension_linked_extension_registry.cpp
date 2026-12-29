#pragma clang attribute push([[clang::no_destroy]], apply_to = variable(is_global))
#include "../duckdb/src/main/extension/linked_extension_registry.cpp"
#pragma clang attribute pop
