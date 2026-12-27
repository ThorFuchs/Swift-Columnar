#!/usr/bin/env python3
"""Copies the DuckDB sources this package builds into Sources/CDuckDB.

    git clone --depth 1 --branch v2.0.1 https://github.com/duckdb/duckdb.git /tmp/duckdb
    python3 Scripts/vendor_duckdb.py /tmp/duckdb

DuckDB's own packaging script picks the files. Two of its options matter here: the package contains
neither the code that installs and loads extensions nor the HTTP client. The sources aren't patched.
"""
import os
import pathlib
import shutil
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parents[1]
TARGET = ROOT / "Sources/CDuckDB"
BUILT_IN = ["core_functions", "parquet"]
# Each of these belongs to a package trait. Its units are empty unless the trait is on.
OPTIONAL = ["json", "icu"]
# The loader is called by the Swift code. The static initializer would be lost when the package is archived.
OMITTED = "static_extension_autoregister.cpp"


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    checkout = pathlib.Path(sys.argv[1]).resolve()
    git = ["git", "-C", str(checkout)]
    version = subprocess.check_output([*git, "describe", "--tags", "--exact-match"], text=True).strip()
    commit = subprocess.check_output([*git, "rev-parse", "HEAD"], text=True).strip()
    if subprocess.check_output([*git, "status", "--porcelain", "--untracked-files=no"], text=True).strip():
        sys.exit("The DuckDB checkout has local changes.")

    for name in ("duckdb", "units"):
        shutil.rmtree(TARGET / name, ignore_errors=True)
    (TARGET / "units").mkdir(parents=True)

    # Without these the packaging script stamps a development version.
    os.environ.update(DUCKDB_VERSION=version, DUCKDB_COMMIT=commit)
    sys.path.insert(0, str(checkout / "scripts"))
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
        text = f'#include "../{relative.as_posix()}"\n'
        # DuckDB combines some files into one named ub_extension_<name>_<folder>.cpp.
        for name in OPTIONAL:
            if unit.removeprefix("ub_").startswith(f"extension_{name}_"):
                text = f"#if DUCKDB_EXTENSION_{name.upper()}_LINKED\n{text}#endif\n"
        (TARGET / "units" / unit).write_text(text)
        count += 1

    shutil.rmtree(TARGET / "duckdb/third_party/jemalloc", ignore_errors=True)
    shutil.copy(checkout / "LICENSE", TARGET / "duckdb/LICENSE")
    for folder in (TARGET / "duckdb/third_party").iterdir():
        for license in (checkout / "third_party" / folder.name).rglob("LICENSE*"):
            destination = TARGET / "duckdb" / license.relative_to(checkout)
            destination.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy(license, destination)
    (TARGET / "VERSION").write_text(f"{version}\n{commit}\n")
    print(f"DuckDB {version} ({commit[:10]}): {count} units")
    print("Header search paths for Package.swift:")
    for include in dict.fromkeys(includes):
        if "jemalloc" not in include:
            print(f"    {include}")


if __name__ == "__main__":
    main()
