#!/usr/bin/env python3
"""Copies the DuckDB sources this package builds into Sources/CDuckDB.

    git clone --depth 1 --branch v2.0.1 https://github.com/duckdb/duckdb.git /tmp/duckdb
    git clone https://github.com/duckdb/duckdb-sqlite.git /tmp/duckdb-sqlite
    git -C /tmp/duckdb-sqlite checkout <GIT_TAG in /tmp/duckdb/.github/config/extensions/sqlite_scanner.cmake>
    git -C /tmp/duckdb-sqlite submodule update --init database-connector
    python3 Scripts/vendor_duckdb.py /tmp/duckdb /tmp/duckdb-sqlite

DuckDB's own packaging script picks the files. Two of its options matter here: the package contains
neither the code that installs and loads extensions nor the HTTP client. The sources aren't patched.
The SQLite reader has its own repository, and DuckDB names the commit that fits a release.
"""
import itertools
import os
import pathlib
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parents[1]
TARGET = ROOT / "Sources/CDuckDB"
BUILT_IN = ["core_functions", "parquet"]
# Each of these belongs to a package trait. Its units are empty unless the trait is on.
OPTIONAL = ["json", "icu", "sqlite_scanner"]
# DuckDB's packaging script needs such a file, and the SQLite reader has none. Its copy of SQLite itself is left out.
SQLITE_CONFIG = """
import glob
root = "extension/sqlite_scanner/"
include_directories = [root + "include", root + "sqlite", root + "database-connector/src/include"]
# Like the reader's own build, without the connector's optimizer.
source_files = sorted(glob.glob(root + "*.cpp") + glob.glob(root + "storage/*.cpp")
                      + glob.glob(root + "database-connector/src/[!o]*/*.cpp"))
"""
# The loader is called by the Swift code. The static initializer would be lost when the package is archived.
OMITTED = "static_extension_autoregister.cpp"
# exit() destroys global C++ objects while other threads may still run a statement, which crashes the process.
# DuckDB's are never destroyed instead. Objects of a thread have to be, or a thread that ends would leak memory.
KEPT = ("#pragma clang attribute push([[clang::no_destroy]], apply_to = variable(is_global))\n",
        "#pragma clang attribute pop\n")


def add_sqlite_reader(duckdb, reader, destination):
    """Copies DuckDB with the reader in place of an extension from its own repository."""
    git = ["git", "-C", str(reader)]
    pinned = re.search(r"GIT_TAG (\w+)", (duckdb / ".github/config/extensions/sqlite_scanner.cmake").read_text())[1]
    commit = subprocess.check_output([*git, "rev-parse", "HEAD"], text=True).strip()
    if commit != pinned:
        sys.exit(f"The SQLite reader has to be at {pinned}, not {commit}.")
    submodules = subprocess.check_output([*git, "submodule", "status", "database-connector"], text=True)
    if not submodules.startswith(" ") or subprocess.check_output([*git, "status", "--porcelain", "--untracked-files=no"]):
        sys.exit("The checkout of the SQLite reader is incomplete or has local changes.")
    shutil.copytree(duckdb, destination, ignore=shutil.ignore_patterns(".git", "test", "data", "benchmark"))
    target = destination / "extension/sqlite_scanner"
    shutil.copytree(reader / "src", target, ignore=shutil.ignore_patterns("sqlite3.c"))
    shutil.copytree(reader / "database-connector/src", target / "database-connector/src")
    (target / "sqlite_scanner_config.py").write_text(SQLITE_CONFIG)
    return commit


def unit_text(relative):
    """The unit for a source file. Files with thread_local objects are left out of KEPT, which can't tell them apart."""
    parts = [relative]
    if relative.name.startswith("ub_"):
        parts = [pathlib.Path("duckdb") / name
                 for name in re.findall(r'^#include "(.+)"', (TARGET / relative).read_text(), re.MULTILINE)]
    def has_thread_objects(part):
        return re.search(r"^[^/\n]*\bthread_local\b", (TARGET / part).read_text(), re.MULTILINE) is not None

    if not any(map(has_thread_objects, parts)):
        parts = [relative]
    text = ""
    for own, group in itertools.groupby(parts, has_thread_objects):
        includes = "".join(f'#include "../{part.as_posix()}"\n' for part in group)
        text += includes if own else KEPT[0] + includes + KEPT[1]
    return text


def main():
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    with tempfile.TemporaryDirectory() as folder:
        vendor(pathlib.Path(sys.argv[1]).resolve(), pathlib.Path(sys.argv[2]).resolve(), pathlib.Path(folder) / "duckdb")


def vendor(checkout, reader, combined):
    git = ["git", "-C", str(checkout)]
    version = subprocess.check_output([*git, "describe", "--tags", "--exact-match"], text=True).strip()
    commit = subprocess.check_output([*git, "rev-parse", "HEAD"], text=True).strip()
    if subprocess.check_output([*git, "status", "--porcelain", "--untracked-files=no"], text=True).strip():
        sys.exit("The DuckDB checkout has local changes.")

    reader_commit = add_sqlite_reader(checkout, reader, combined)
    for name in ("duckdb", "units"):
        shutil.rmtree(TARGET / name, ignore_errors=True)
    (TARGET / "units").mkdir(parents=True)

    # Without these the packaging script stamps a development version.
    os.environ.update(DUCKDB_VERSION=version, DUCKDB_COMMIT=commit)
    sys.path.insert(0, str(combined / "scripts"))
    import package_build
    sources, includes, _ = package_build.build_package(
        str(TARGET / "duckdb"), BUILT_IN + OPTIONAL, folder_name="duckdb", default_linked_extensions=BUILT_IN,
        builtin_httplib=False, extension_load=False)

    # Each unit includes one source file, so that the manifest names a folder instead of 400 files.
    count = 0
    for source in sources:
        path = pathlib.Path(source)
        relative = path.relative_to(TARGET) if path.is_absolute() else path
        if "jemalloc" in relative.parts or relative.name == OMITTED:
            continue
        if not (TARGET / relative).is_file():
            sys.exit(f"missing source: {relative}")
        unit = "_".join(relative.parts[1:]).replace(".cpp", "").replace(".cc", "") + ".cpp"
        if (TARGET / "units" / unit).exists():
            sys.exit(f"two units named {unit}")
        text = unit_text(relative)
        # DuckDB combines some files into one named ub_extension_<name>_<folder>.cpp.
        for name in OPTIONAL:
            if unit.removeprefix("ub_").startswith(f"extension_{name}_"):
                if name == "sqlite_scanner":
                    # Sources/CDuckDB/shim opens the files instead.
                    text = f"#define sqlite3_open_v2 columnar_sqlite3_open_v2\n{text}"
                text = f"#if DUCKDB_EXTENSION_{name.upper()}_LINKED\n{text}#endif\n"
        (TARGET / "units" / unit).write_text(text)
        count += 1

    shutil.rmtree(TARGET / "duckdb/third_party/jemalloc", ignore_errors=True)
    shutil.copy(checkout / "LICENSE", TARGET / "duckdb/LICENSE")
    shutil.copy(reader / "LICENSE", TARGET / "duckdb/extension/sqlite_scanner/LICENSE")
    for folder in (TARGET / "duckdb/third_party").iterdir():
        for license in (checkout / "third_party" / folder.name).rglob("LICENSE*"):
            destination = TARGET / "duckdb" / license.relative_to(checkout)
            destination.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy(license, destination)
    (TARGET / "VERSION").write_text(f"{version}\n{commit}\nduckdb-sqlite {reader_commit}\n")
    print(f"DuckDB {version} ({commit[:10]}): {count} units")
    print("Header search paths for Package.swift:")
    for include in dict.fromkeys(includes):
        if "jemalloc" not in include:
            print(f"    {include}")


if __name__ == "__main__":
    main()
