// SPDX-License-Identifier: Apache-2.0
#if DUCKDB_EXTENSION_SQLITE_SCANNER_LINKED
#include "sqlite3.h"
#include <cstring>

// DuckDB checks a path before the SQLite reader opens it, but `sqlite_query` passes SQL on to SQLite, whose own
// ATTACH would open any other file. DETACH has nothing to do then.
static int refuse_attach(void *, int action, const char *, const char *, const char *, const char *) {
	return action == SQLITE_ATTACH || action == SQLITE_DETACH ? SQLITE_DENY : SQLITE_OK;
}

// Reads the schema, which opens the write-ahead log if the database has one.
static int read_schema(sqlite3 *database) {
	return sqlite3_exec(database, "SELECT 1 FROM sqlite_master LIMIT 1", nullptr, nullptr, nullptr);
}

// Apple's SQLite doesn't create a missing write-ahead log for a connection that only reads, so a database without its
// -wal and -shm files can't be read. A second connection creates them. It writes nothing else, and closing it changes
// nothing either, because the reading connection has the log open by then.
static void open_write_ahead_log(const char *path, sqlite3 *reader) {
	if (read_schema(reader) != SQLITE_CANTOPEN) {
		return; // The SQLite reader meets any other error itself.
	}
	sqlite3 *creator = nullptr;
	if (sqlite3_open_v2(path, &creator, SQLITE_OPEN_READWRITE, nullptr) == SQLITE_OK) {
		read_schema(creator);
		read_schema(reader);
	}
	sqlite3_close(creator);
}

// The units of the SQLite reader call this instead of sqlite3_open_v2. Every database is opened for reading only.
extern "C" int columnar_sqlite3_open_v2(const char *path, sqlite3 **database, int flags, const char *vfs) {
	*database = nullptr;
	// A URI could name a file that DuckDB's check read differently. The other file systems are for the network.
	if (vfs || !path || std::strncmp(path, "file:", 5) == 0) {
		return SQLITE_CANTOPEN;
	}
	flags &= ~(SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_URI);
	int status = sqlite3_open_v2(path, database, flags | SQLITE_OPEN_READONLY, nullptr);
	if (status == SQLITE_OK) {
		status = sqlite3_set_authorizer(*database, refuse_attach, nullptr);
	}
	if (status == SQLITE_OK) {
		open_write_ahead_log(path, *database);
	}
	return status;
}
#endif
