#!/usr/bin/env python3
"""Stamps a deterministic SHA-256 digest of `pkgs/*/lib/**/*.dart` into
`lib/main.dart` so DartNative 1.16.0 CodePush (whose `source_manifest.json`
only hashes files under root `lib/`) detects changes inside workspace
packages such as `pkgs/dngo_ui` and compiles them into `dn patch ios`.
"""

import hashlib
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
MAIN_DART = ROOT / "lib" / "main.dart"
PATTERN = re.compile(r"(\[main\] workspace packages digest: )[0-9a-f]+")


def compute_digest() -> str:
    h = hashlib.sha256()
    for p in sorted((ROOT / "pkgs").glob("*/lib/**/*.dart")):
        rel = p.relative_to(ROOT).as_posix()
        h.update(rel.encode("utf-8"))
        h.update(b"\0")
        h.update(p.read_bytes())
        h.update(b"\0")
    return h.hexdigest()[:16]


def main() -> int:
    digest = compute_digest()
    text = MAIN_DART.read_text(encoding="utf-8")
    updated, count = PATTERN.subn(rf"\g<1>{digest}", text, count=1)
    if count != 1:
        print(
            "ERROR: workspace packages digest marker not found in lib/main.dart",
            file=sys.stderr,
        )
        return 1
    if updated != text:
        MAIN_DART.write_text(updated, encoding="utf-8")
        print(f"Updated lib/main.dart workspace packages digest -> {digest}")
    else:
        print(f"lib/main.dart workspace packages digest already up to date ({digest})")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
