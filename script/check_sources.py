#!/usr/bin/env python3
"""Offline integrity check for the authoritative ABI and unmodified vendored source files."""
import hashlib
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
ABI_SHA256 = "ff2ef31b2572e5fa8efafea6d9b4b6eae54372312ebf1bd596b9f9d1e648835f"


def check(path: Path, expected: str) -> None:
    actual = hashlib.sha256(path.read_bytes()).hexdigest()
    if actual != expected:
        raise SystemExit(f"SHA-256 mismatch: {path.relative_to(ROOT)}")


def main() -> None:
    check(ROOT / "docs/spec/NEIN-BIN-ABI-20261229.sol", ABI_SHA256)
    records = json.loads((ROOT / "docs/dependencies.json").read_text())
    count = 0
    for record in records:
        base = ROOT / "lib" / record["name"]
        for relative, expected in record["files"].items():
            check(base / relative, expected)
            count += 1
        print(f'{record["name"]} {record["version"]}: verified')
    print(f"Pinned ABI and {count} vendored files verified; no network used.")


if __name__ == "__main__":
    main()

