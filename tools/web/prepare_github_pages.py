#!/usr/bin/env python3
"""Prepare an exported Godot Web build directory for GitHub Pages hosting (root or subpath)."""

from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import sys
from pathlib import Path

SW_PUBLIC_NAME = "coi-serviceworker.js"
SW_SCRIPT_TAG = f'<script src="./{SW_PUBLIC_NAME}"></script>'
RUNTIME_CONFIG_NAME = "runtime_config.js"
RUNTIME_CONFIG_TAG = f'<script src="./{RUNTIME_CONFIG_NAME}"></script>'
EXPORT_HTML_TITLE = "Autopilot.script"
TITLE_TAG_RE = re.compile(r"<title>.*?</title>", re.IGNORECASE | re.DOTALL)


def _normalize_html_title(html: str) -> str:
    replacement = f"<title>{EXPORT_HTML_TITLE}</title>"
    if TITLE_TAG_RE.search(html):
        return TITLE_TAG_RE.sub(replacement, html, count=1)
    return _inject_head_tags(html, [replacement])


def _inject_head_tags(html: str, tags: list[str]) -> str:
    lower_html = html.lower()
    head_idx = lower_html.find("<head>")
    if head_idx < 0:
        raise ValueError("Exported index.html does not contain a <head> tag.")
    missing = [tag for tag in tags if tag not in html]
    if not missing:
        return html
    insert_at = head_idx + len("<head>")
    block = "".join(f"\n\t\t{tag}" for tag in missing)
    return html[:insert_at] + block + html[insert_at:]


def prepare_github_pages(
    web_dir: Path,
    sw_source: Path,
    site_root: Path | None = None,
    supabase_url: str = "",
    supabase_anon_key: str = "",
) -> None:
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

    tags_to_inject = [SW_SCRIPT_TAG]
    clean_url = supabase_url.strip()
    clean_anon = supabase_anon_key.strip()
    if clean_url or clean_anon:
        cfg_payload: dict[str, str] = {}
        if clean_url:
            cfg_payload["SUPABASE_URL"] = clean_url
        if clean_anon:
            cfg_payload["SUPABASE_ANON_KEY"] = clean_anon
        cfg_js = (
            "/* Public runtime configuration generated at Web export time. */\n"
            f"window.__DEAD_RECKONING_CONFIG__ = {json.dumps(cfg_payload)};\n"
        )
        (web_dir / RUNTIME_CONFIG_NAME).write_text(cfg_js, encoding="utf-8", newline="\n")
        tags_to_inject.append(RUNTIME_CONFIG_TAG)

    html = index_path.read_text(encoding="utf-8")
    # Upgrade legacy non-dot-relative script tag if present so subpath hosting stays relative.
    html = html.replace(f'<script src="{SW_PUBLIC_NAME}"></script>', SW_SCRIPT_TAG)
    html = _normalize_html_title(html)
    html = _inject_head_tags(html, tags_to_inject)
    index_path.write_text(html, encoding="utf-8", newline="\n")

    (web_dir / ".nojekyll").write_text("", encoding="utf-8", newline="\n")
    if site_root is not None:
        site_root.mkdir(parents=True, exist_ok=True)
        (site_root / ".nojekyll").write_text("", encoding="utf-8", newline="\n")


def main(argv: list[str] | None = None) -> int:
    repo_root = Path(__file__).resolve().parent.parent.parent
    parser = argparse.ArgumentParser(
        description="Prepare an exported Godot Web build for GitHub Pages (root or subpath)."
    )
    parser.add_argument(
        "web_dir",
        nargs="?",
        default=str(repo_root / "build" / "web"),
        help="Target exported Godot Web directory (default: build/web).",
    )
    parser.add_argument(
        "--site-root",
        default="",
        help="Optional GitHub Pages root directory where .nojekyll should also be written.",
    )
    parser.add_argument(
        "--supabase-url",
        default=os.environ.get("SUPABASE_URL", ""),
        help="Optional public Supabase project URL for Web runtime_config.js.",
    )
    parser.add_argument(
        "--supabase-anon-key",
        default=os.environ.get("SUPABASE_ANON_KEY", "") or os.environ.get("SUPABASE_PUBLISHABLE_KEY", ""),
        help="Optional public Supabase anon/publishable key for Web runtime_config.js.",
    )
    args = parser.parse_args(argv)

    web_dir = Path(args.web_dir).resolve()
    site_root = Path(args.site_root).resolve() if args.site_root else None
    sw_source = Path(__file__).resolve().parent / "coi_serviceworker.js"

    try:
        prepare_github_pages(
            web_dir,
            sw_source,
            site_root=site_root,
            supabase_url=args.supabase_url,
            supabase_anon_key=args.supabase_anon_key,
        )
    except Exception as exc:
        print(f"[PAGES] FAIL: {exc}", file=sys.stderr)
        return 1

    print(
        f"[PAGES] PASS: Prepared {web_dir} with ./{SW_PUBLIC_NAME}, <head> script injection, and .nojekyll."
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
