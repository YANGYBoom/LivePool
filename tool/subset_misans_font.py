#!/usr/bin/env python3
"""Subset the bundled MiSans font for the HarmonyOS HAP.

Uses the full upstream MiSans-Regular.ttf as `--source` (it is replaced in
the working tree by the subset; the original remains in Git history) and keeps
GBK Chinese coverage plus Latin, punctuation and common symbols so UI text and
ordinary room/danmaku content still use the bundled font. Characters outside
GBK fall back to the platform font. Requires `hb-subset` in PATH.

Usage:
  python3 tool/subset_misans_font.py --source /path/to/MiSans-Regular.ttf
"""
from __future__ import annotations

import argparse
import pathlib
import shutil
import subprocess
import tempfile

REPO = pathlib.Path(__file__).resolve().parent.parent
TARGET = REPO / "assets" / "fonts" / "MiSans-Regular.ttf"


def gbk_codepoints() -> set[int]:
    chars: set[int] = set()
    for b1 in range(0x81, 0xFF):
        for b2 in range(0x40, 0xFF):
            try:
                ch = bytes([b1, b2]).decode("gbk")
            except UnicodeDecodeError:
                continue
            if len(ch) == 1:
                chars.add(ord(ch))
    return chars


def wanted_codepoints() -> set[int]:
    base = set(range(0x20, 0x7F))          # ASCII
    base |= set(range(0xA0, 0x100))        # Latin-1
    base |= set(range(0x2000, 0x2070))     # general punctuation
    base |= set(range(0x2190, 0x2200))     # arrows
    base |= set(range(0x2460, 0x2500))     # enclosed alphanumerics
    base |= set(range(0x25A0, 0x2600))     # geometric shapes
    base |= set(range(0x3000, 0x3040))     # CJK symbols / punctuation
    base |= set(range(0xFF00, 0xFFF0))     # full-width forms
    base |= {0x00B7, 0x2014, 0x2022, 0x2026, 0x00D7, 0x00F7, 0x00B0}
    return gbk_codepoints() | base


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--source", required=True, help="full MiSans-Regular.ttf")
    parser.add_argument("--output", default=str(TARGET))
    args = parser.parse_args()
    source = pathlib.Path(args.source).expanduser().resolve()
    output = pathlib.Path(args.output).expanduser().resolve()
    if not source.exists():
        raise SystemExit(f"source font not found: {source}")
    if shutil.which("hb-subset") is None:
        raise SystemExit("hb-subset not found in PATH")

    points = sorted(wanted_codepoints())
    with tempfile.TemporaryDirectory(prefix="lp-font-") as tmp:
        tmp_dir = pathlib.Path(tmp)
        unicodes = tmp_dir / "unicodes.txt"
        unicodes.write_text(",".join(f"{cp:X}" for cp in points), encoding="ascii")
        staged = tmp_dir / "MiSans-Regular.ttf"
        subprocess.run(
            ["hb-subset", str(source), f"--unicodes-file={unicodes}", "-o", str(staged)],
            check=True,
        )
        before = source.stat().st_size
        after = staged.stat().st_size
        shutil.copy2(staged, output)
        print(
            f"subset {source} -> {output}: {len(points)} codepoints, "
            f"{before/1048576:.2f} -> {after/1048576:.2f} MiB"
        )


if __name__ == "__main__":
    main()