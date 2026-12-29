#pragma clang attribute push([[clang::no_destroy]], apply_to = variable(is_global))
#include "../duckdb/src/main/http/http_client_pool.cpp"
#include "../duckdb/src/main/http/http_retry_budget.cpp"
#include "../duckdb/src/main/http/http_transport_config.cpp"
#pragma clang attribute pop
#include "../duckdb/src/main/http/http_transport_manager.cpp"
#pragma clang attribute push([[clang::no_destroy]], apply_to = variable(is_global))
#include "../duckdb/src/main/http/http_util.cpp"
#pragma clang attribute pop
