#pragma once
// The one copy of DuckDB's C interface, so that engine code and Swift see the same file.
#include "../duckdb/src/include/duckdb.h"

#ifdef __cplusplus
extern "C" {
#endif

/// Registers the extensions compiled into this package. Returns 0 on success.
int32_t duckdb_register_static_extensions(void);

/// Writes the SHA-256 of a file as 64 characters without a zero at the end. Returns 0 or an error number.
int32_t columnar_sha256_of_file(const char *path, char *hexadecimal);

#ifdef __cplusplus
}
#endif
