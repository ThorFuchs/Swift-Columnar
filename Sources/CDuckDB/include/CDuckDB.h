#pragma once
// The one copy of DuckDB's C interface, so that engine code and Swift see the same file.
#include "../duckdb/src/include/duckdb.h"

#ifdef __cplusplus
extern "C" {
#endif

/// Registers the extensions compiled into this package. Returns 0 on success.
int32_t duckdb_register_static_extensions(void);

#ifdef __cplusplus
}
#endif
