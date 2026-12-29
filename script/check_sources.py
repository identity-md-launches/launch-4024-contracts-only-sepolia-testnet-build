#!/usr/bin/env python3
"""Offline integrity check for the pinned ABI and the vendored dependency files.

What is checked, and what each check can and cannot show:

1. docs/spec/NEIN-BIN-ABI-20261229.sol.txt is byte-for-byte the file the brief pins by SHA-256.
   It carries a .txt suffix so that no Solidity formatter ever rewrites it.
2. src/interfaces/IEin.sol declares exactly that ABI: with comments and whitespace removed, and the
   SPDX/pragma header this repository adds set aside, the two files are identical.
3. Every vendored file under lib/ is the upstream file at the tag named in docs/dependencies.json,
   compared with whitespace removed ("content" hash). The vendored .sol files are stored in forge fmt
   layout, so their bytes differ from upstream's in whitespace only; the content hash is the same
   before and after any formatter run and changes with any other edit. Each record also keeps the
   upstream byte hash ("upstream") for anyone re-downloading the tag.

Whitespace inside a string literal is the one thing the content hash does not see. Run with
--bytes to also list, per file, whether the committed bytes equal upstream's.
"""
import hashlib
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
ABI_SHA256 = "ff2ef31b2572e5fa8efafea6d9b4b6eae54372312ebf1bd596b9f9d1e648835f"
ABI_COPY = ROOT / "docs/spec/NEIN-BIN-ABI-20261229.sol.txt"
ABI_SOURCE = ROOT / "src/interfaces/IEin.sol"
ADDED_HEADER = ("//SPDX-License-Identifier:MIT", "pragmasolidity0.8.26;")


def sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def content_hash(data: bytes) -> str:
    """SHA-256 of the file with every ASCII whitespace byte removed."""
    return sha256(b"".join(data.split()))


def code_only(text: str) -> str:
    """Solidity with comments and whitespace removed (the ABI has no string literals)."""
    text = re.sub(r"/\*.*?\*/", "", text, flags=re.S)
    text = re.sub(r"//[^\n]*", "", text)
    return "".join(text.split())


def fail(message: str) -> None:
    raise SystemExit(f"FAILED: {message}")


def main() -> None:
    show_bytes = "--bytes" in sys.argv[1:]
    if sha256(ABI_COPY.read_bytes()) != ABI_SHA256:
        fail(f"{ABI_COPY.relative_to(ROOT)} is not the pinned ABI")
    print(f"{ABI_COPY.relative_to(ROOT)}: sha256 {ABI_SHA256} (byte-exact)")

    source = ABI_SOURCE.read_text()
    for line in ADDED_HEADER:
        if "".join(source.split()).count(line) != 1:
            fail(f"{ABI_SOURCE.relative_to(ROOT)} header changed")
    if code_only(source).replace(ADDED_HEADER[1], "", 1) != code_only(ABI_COPY.read_text()):
        fail(f"{ABI_SOURCE.relative_to(ROOT)} does not declare the pinned ABI")
    print(f"{ABI_SOURCE.relative_to(ROOT)}: same declarations as the pinned ABI")

    count = 0
    for record in json.loads((ROOT / "docs/dependencies.json").read_text()):
        exact = 0
        for relative, hashes in record["files"].items():
            path = ROOT / "lib" / record["name"] / relative
            data = path.read_bytes()
            if content_hash(data) != hashes["content"]:
                fail(f"{path.relative_to(ROOT)} differs from {record['name']} {record['version']}")
            same_bytes = sha256(data) == hashes["upstream"]
            exact += same_bytes
            if show_bytes:
                print(f"  {'bytes equal upstream' if same_bytes else 'whitespace differs  '}  {relative}")
            count += 1
        total = len(record["files"])
        print(f"{record['name']} {record['version']}: {total} files, content equal to upstream")
        if show_bytes:
            print(f"  {exact} of {total} byte-identical to upstream; the rest differ in whitespace only")
    print(f"Pinned ABI and {count} vendored files verified; no network used.")


if __name__ == "__main__":
    main()
