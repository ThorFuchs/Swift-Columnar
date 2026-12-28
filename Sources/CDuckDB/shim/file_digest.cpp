// SPDX-License-Identifier: Apache-2.0
#include "../include/CDuckDB.h"
#include "mbedtls_wrapper.hpp"
#include <cerrno>
#include <cstdio>
#include <vector>

// DuckDB brings SHA-256 along. Reading in steps keeps the memory small for a file of any size.
extern "C" int32_t columnar_sha256_of_file(const char *path, char *hexadecimal) {
	std::FILE *file = std::fopen(path, "rb");
	if (!file) {
		return errno ? errno : EIO;
	}
	int32_t status = 0;
	try {
		duckdb_mbedtls::MbedTlsWrapper::SHA256State state;
		std::vector<unsigned char> buffer(1 << 20);
		errno = 0;
		while (size_t count = std::fread(buffer.data(), 1, buffer.size(), file)) {
			state.AddBytes(static_cast<duckdb::const_data_ptr_t>(buffer.data()), count);
		}
		if (std::ferror(file)) {
			status = errno ? errno : EIO;
		} else {
			state.FinishHex(hexadecimal);
		}
	} catch (...) {
		status = ENOMEM;
	}
	std::fclose(file);
	return status;
}
