#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Check this port's source boundary after the FES licence check."""
from hashlib import sha256
import json
from pathlib import Path

HERE = Path(__file__).resolve().parent
PORT = HERE.parents[2]


def check():
    excluded = {}
    paths = set()
    for line in (HERE / "excluded.sha256").read_text().splitlines():
        digest, path = line.split()
        if len(bytes.fromhex(digest)) != 32:
            raise ValueError(f"Bad digest for {path}")
        excluded[digest] = path
        paths.add(path)
    if len(excluded) != 22 or len(paths) != 22:
        raise ValueError("Incomplete S32X input inventory")
    files = json.loads((PORT / "fes/licenses.json").read_text())["files"]
    new = set()
    for row in files:
        name = row["path"]
        body = (PORT / name).read_bytes()
        normalized = body.replace(b"\r\n", b"\n").replace(b"\r", b"\n")
        digest = sha256(normalized).hexdigest()
        if digest in excluded:
            raise ValueError(f"{name} matches {excluded[digest]}")
        if name in paths:
            raise ValueError(f"Unexpected S32X path {name}")
        if name.startswith(("fes/sh2/", "fes/tower/")):
            if row["basis"] != "header" or row["license"] != "GPL-3.0-or-later":
                raise ValueError(f"Missing explicit GPL notice for {name}")
            new.add(PORT / name)
    expected = {p for directory in ("sh2", "tower")
                for p in (PORT / "fes" / directory).glob("*.sv")}
    if not new or new != expected:
        raise ValueError(f"Unexpected expansion manifest: {new ^ expected}")
    print(f"PASS {len(files)} compiled files, {len(new)} GPL expansion headers, "
          f"{len(excluded)} excluded identities absent")


if __name__ == "__main__":
    check()
