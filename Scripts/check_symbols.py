#!/usr/bin/env python3
"""Checks that the compiled DuckDB sources can neither load code nor open a network connection,
and that exit() destroys none of their objects while other threads still use them.

    python3 Scripts/check_symbols.py <build folder>
"""
import pathlib
import subprocess
import sys

FORBIDDEN = {"dlopen", "dlsym", "socket", "connect", "getaddrinfo", "gethostbyname", "fork", "execve", "execvp",
             "posix_spawn", "system", "popen", "atexit", "__cxa_atexit"}

objects = [p for p in pathlib.Path(sys.argv[1]).rglob("*.o") if any(part.startswith("CDuckDB") for part in p.parts)]
if len(objects) < 300:
    sys.exit(f"Only {len(objects)} object files found, so nothing was checked.")
found = set()
for path in objects:
    listing = subprocess.run(["nm", "-u", str(path)], capture_output=True, text=True, check=True).stdout
    for line in listing.splitlines():
        words = line.split()
        name = words[-1].split("@")[0] if words else ""
        # Mach-O puts an underscore in front of C names.
        if name in FORBIDDEN or name.removeprefix("_") in FORBIDDEN:
            found.add(f"{name} in {path.name}")
if found:
    sys.exit("Forbidden symbols:\n" + "\n".join(sorted(found)))
print(f"{len(objects)} object files, none of {len(FORBIDDEN)} forbidden symbols")
