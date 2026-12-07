#!/usr/bin/env python3
"""Prepare an exported Godot Web build directory for GitHub Pages hosting."""

from __future__ import annotations

import shutil
import sys
from pathlib import Path

SW_PUBLIC_NAME = "coi-serviceworker.js"
SW_SCRIPT_TAG = f'<script src="{SW_PUBLIC_NAME}"></script>'


def prepare_github_pages(web_dir: Path, sw_source: Path) -> None:
    if not web_dir.is_dir():
        raise FileNotFoundError(f"Web export directory does not exist: {web_dir}")
    if not sw_source.is_file():
        raise FileNotFoundError(f"Service worker source file not found: {sw_source}")

    index_path = web_dir / "index.html"
    if not index_path.is_file():
        raise FileNotFoundError(f"Missing exported index.html in {web_dir}")

    wasm_files = sorted(web_dir.glob("*.wasm"))
    pck_files = sorted(web_dir.glob("*.pck"))
    if not wasm_files:
        raise FileNotFoundError(f"Missing exported .wasm artifact in {web_dir}")
    if not pck_files:
        raise FileNotFoundError(f"Missing exported .pck artifact in {web_dir}")

    sw_dest = web_dir / SW_PUBLIC_NAME
    shutil.copyfile(sw_source, sw_dest)

    html = index_path.read_text(encoding="utf-8")
    if SW_SCRIPT_TAG not in html:
        lower_html = html.lower()
        head_idx = lower_html.find("<head>")
        if head_idx < 0:
            raise ValueError("Exported index.html does not contain a <head> tag.")
        insert_at = head_idx + len("<head>")
        html = html[:insert_at] + "\n\t\t" + SW_SCRIPT_TAG + html[insert_at:]
        index_path.write_text(html, encoding="utf-8", newline="\n")

    nojekyll_path = web_dir / ".nojekyll"
    nojekyll_path.write_text("", encoding="utf-8", newline="\n")


def main() -> int:
    repo_root = Path(__file__).resolve().parent.parent.parent
    web_dir = Path(sys.argv[1]) if len(sys.argv) > 1 else (repo_root / "build" / "web")
    sw_source = Path(__file__).resolve().parent / "coi_serviceworker.js"

    try:
        prepare_github_pages(web_dir.resolve(), sw_source)
    except Exception as exc:
        print(f"[PAGES] FAIL: {exc}", file=sys.stderr)
        return 1

    print(
        f"[PAGES] PASS: Prepared {web_dir} with {SW_PUBLIC_NAME}, <head> script injection, and .nojekyll."
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
