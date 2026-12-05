#!/usr/bin/env python3
"""Verify that all repository directories and files use lowercase snake_case."""

from __future__ import annotations

import os
import re
import sys
from pathlib import Path

IGNORED_DIRS = {
    ".git",
    ".godot",
    "build",
    "__pycache__",
    "node_modules",
}

ALLOWED_ROOT_FILES = {
    "AGENTS.md",
    "README.md",
    "LICENSE",
    "CHANGELOG.md",
}

SNAKE_CASE_RE = re.compile(r"^[a-z0-9_]+(\.[a-z0-9_]+)*$")
DOT_SNAKE_CASE_RE = re.compile(r"^\.[a-z0-9_]+(\.[a-z0-9_]+)*$")


def is_valid_name(name: str, is_root_file: bool) -> bool:
    if is_root_file and name in ALLOWED_ROOT_FILES:
        return True
    if name.startswith("."):
        return bool(DOT_SNAKE_CASE_RE.match(name))
    return bool(SNAKE_CASE_RE.match(name))


def lint_repository(root: Path) -> list[str]:
    violations: list[str] = []
    for dirpath, dirnames, filenames in os.walk(root):
        current = Path(dirpath)
        rel_dir = current.relative_to(root)

        # Prune ignored directories in place so os.walk skips them.
        dirnames[:] = sorted(d for d in dirnames if d not in IGNORED_DIRS)

        for dirname in dirnames:
            if not is_valid_name(dirname, is_root_file=False):
                rel_path = (rel_dir / dirname).as_posix()
                violations.append(rel_path + "/")

        is_root = rel_dir == Path(".")
        for filename in sorted(filenames):
            if not is_valid_name(filename, is_root_file=is_root):
                rel_path = (rel_dir / filename).as_posix()
                violations.append(rel_path)

    return violations


def main() -> int:
    repo_root = Path(__file__).resolve().parent.parent
    violations = lint_repository(repo_root)
    if violations:
        print(
            f"[LINT] FAIL: Found {len(violations)} non-snake_case path(s):",
            file=sys.stderr,
        )
        for path in violations:
            print(f"  - {path}", file=sys.stderr)
        return 1

    print("[LINT] PASS: All repository paths conform to lowercase snake_case.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
