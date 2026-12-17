#!/usr/bin/env python3
"""Print one Keep a Changelog section for a release tag.

Usage:
  extract_changelog.py CHANGELOG.md <tag>

Tags:
  v1.0 / v1.0.0     look up ## [1.0], ## [1.0.0], then ## [Unreleased]
  cli-v0.1.0        look up ## [cli-0.1.0], ## [cli-v0.1.0], then ## [cli-unreleased]

Exit 0 when a version heading matched.
Exit 2 when the only match was the unreleased fallback.
Exit 1 when nothing matched. The section body is written to stdout.
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

HEADING = re.compile(r"^## \[([^\]]+)\](.*)$")


def sections(text: str) -> list[tuple[str, str]]:
    found: list[tuple[str, str]] = []
    current: str | None = None
    buf: list[str] = []
    for line in text.splitlines():
        match = HEADING.match(line)
        if match:
            if current is not None:
                found.append((current, "\n".join(buf).strip()))
            current = match.group(1).strip()
            suffix = match.group(2).strip()
            if suffix and not re.match(r"^[-–—]\s*\d{4}-\d{2}-\d{2}$", suffix):
                buf = [suffix]
            else:
                buf = []
        elif current is not None:
            buf.append(line)
    if current is not None:
        found.append((current, "\n".join(buf).strip()))
    return found


def candidates(tag: str) -> list[str]:
    if tag.startswith("cli-v"):
        version = tag[len("cli-v") :]
        names = [f"cli-{version}", tag]
        if version.count(".") == 1:
            names.append(f"cli-{version}.0")
        return names
    if tag.startswith("v"):
        version = tag[1:]
        names = [version, tag]
        base = version.split("-", 1)[0]
        if base != version:
            names.append(base)
        for candidate in (version, base):
            if candidate.count(".") == 1:
                names.append(f"{candidate}.0")
            elif candidate.count(".") == 2 and candidate.endswith(".0"):
                names.append(candidate.rsplit(".", 1)[0])
        return list(dict.fromkeys(names))
    return [tag]


def main(argv: list[str]) -> int:
    if len(argv) != 3:
        print(
            "usage: extract_changelog.py CHANGELOG.md <tag>",
            file=sys.stderr,
        )
        return 1
    text = Path(argv[1]).read_text(encoding="utf-8")
    found = {name: body for name, body in sections(text)}
    tag = argv[2]
    for name in candidates(tag):
        if name in found:
            print(found[name])
            return 0
    fallback = "cli-unreleased" if tag.startswith("cli-") else "Unreleased"
    if fallback in found:
        print(found[fallback])
        print(f"fallback={fallback}", file=sys.stderr)
        return 2
    print(f"no changelog section for {tag}", file=sys.stderr)
    return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
