#!/usr/bin/env python3
"""Verify that all repository directories and files use lowercase snake_case."""

from __future__ import annotations

import os
import re
import subprocess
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


def _get_gitignored_untracked_paths(root: Path) -> set[str]:
    try:
        proc = subprocess.run(
            ["git", "status", "--porcelain", "--ignored", "-uall"],
            cwd=str(root),
            capture_output=True,
            text=True,
            check=False,
        )
    except OSError:
        return set()
    if proc.returncode != 0:
        return set()
    ignored: set[str] = set()
    for line in proc.stdout.splitlines():
        if not line.startswith("!! "):
            continue
        raw = line[3:].strip()
        if raw.startswith('"') and raw.endswith('"'):
            raw = raw[1:-1]
        ignored.add(raw.rstrip("/"))
    return ignored


def lint_repository(root: Path) -> list[str]:
    violations: list[str] = []
    ignored_untracked = _get_gitignored_untracked_paths(root)
    for dirpath, dirnames, filenames in os.walk(root):
        current = Path(dirpath)
        rel_dir = current.relative_to(root)

        # Prune ignored directories in place so os.walk skips them.
        pruned: list[str] = []
        for d in sorted(dirnames):
            if d in IGNORED_DIRS:
                continue
            rel_d = (rel_dir / d).as_posix()
            if rel_d in ignored_untracked:
                continue
            pruned.append(d)
        dirnames[:] = pruned

        for dirname in dirnames:
            if not is_valid_name(dirname, is_root_file=False):
                rel_path = (rel_dir / dirname).as_posix()
                violations.append(rel_path + "/")

        is_root = rel_dir == Path(".")
        for filename in sorted(filenames):
            rel_f = filename if is_root else (rel_dir / filename).as_posix()
            if rel_f in ignored_untracked:
                continue
            if not is_valid_name(filename, is_root_file=is_root):
                violations.append(rel_f)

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
