#pragma clang attribute push([[clang::no_destroy]], apply_to = variable(is_global))
#include "../duckdb/src/common/crypto/md5.cpp"
#pragma clang attribute pop
