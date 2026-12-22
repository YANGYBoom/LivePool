#!/usr/bin/env python3
"""Audit and optimize bundled danmaku emoji assets.

The Flutter UI decodes every built-in emoji to 24x24, so shipping 300px-wide
PNG banners wastes several megabytes per platform. This script keeps only files
referenced by the four bundled platform JSON files, converts static raster
images (PNG or already-WebP files regardless of extension) to lossy WebP with
the longest edge capped at 64px, keeps genuine GIFs untouched, rewrites
`local_file` references, and removes unreferenced files from those directories.

Usage:
  python3 tool/optimize_emoji_assets.py            # dry-run stats
  python3 tool/optimize_emoji_assets.py --apply    # write changes
  python3 tool/optimize_emoji_assets.py --check    # validate current assets
"""
from __future__ import annotations

import argparse
import json
import pathlib
import shutil
import subprocess
import tempfile
from collections import Counter

REPO = pathlib.Path(__file__).resolve().parent.parent
EMO_ROOT = REPO / "assets" / "emo"
JSON_DIR = EMO_ROOT / "json"
IMG_DIR = EMO_ROOT / "images"
PLATFORMS = ("bilibili", "douyin", "douyu", "huya")
MAX_EDGE = 64
WEBP_QUALITY = 75


def sniff_kind(path: pathlib.Path) -> str:
    head = path.open("rb").read(16)
    if head[:8] == b"\x89PNG\r\n\x1a\n":
        return "png"
    if head[:4] == b"RIFF" and head[8:12] == b"WEBP":
        return "webp"
    if head[:3] == b"GIF":
        return "gif"
    return "other"


def raster_dimensions(path: pathlib.Path, kind: str) -> tuple[int, int] | None:
    if kind == "png":
        head = path.open("rb").read(24)
        if len(head) < 24:
            return None
        return int.from_bytes(head[16:20], "big"), int.from_bytes(head[20:24], "big")
    if kind == "webp":
        # Only still WebP is converted. `webpmux -info` reports the canvas.
        out = subprocess.run(
            ["webpmux", "-info", str(path)], capture_output=True, text=True, check=False
        ).stdout
        if "animation" in out:
            return None
        for line in out.splitlines():
            if "Canvas size:" in line:
                parts = line.split("Canvas size:", 1)[1].strip().replace("x", " ").split()
                if len(parts) >= 2:
                    return int(parts[0]), int(parts[1])
    return None


def load_entries(json_path: pathlib.Path):
    data = json.loads(json_path.read_text(encoding="utf-8"))
    if isinstance(data, dict):
        return data, list(data.items())
    return data, [(None, item) for item in data]


def save_entries(json_path: pathlib.Path, root, entries) -> None:
    if isinstance(root, dict):
        data = {key: value for key, (_, value) in zip(root.keys(), entries)}
        json_path.write_text(
            json.dumps(data, ensure_ascii=False, indent=2) + "\n", encoding="utf-8"
        )
    else:
        json_path.write_text(
            json.dumps([value for _, value in entries], ensure_ascii=False, indent=2) + "\n",
            encoding="utf-8",
        )


def plan_platform(platform: str):
    json_path = JSON_DIR / f"{platform}.json"
    root, entries = load_entries(json_path)
    refs = []
    for _, value in entries:
        if isinstance(value, dict) and value.get("local_file"):
            refs.append(str(value["local_file"]))
    unique_refs = sorted(set(refs))

    mapping: dict[str, str] = {}
    used: set[str] = set()
    kinds: dict[str, str] = {}
    for name in unique_refs:
        src = IMG_DIR / platform / name
        if not src.exists():
            raise SystemExit(f"missing referenced asset: {src}")
        kind = sniff_kind(src)
        kinds[name] = kind
        if kind == "gif":
            target = name
        else:
            target = f"{pathlib.Path(name).stem}.webp"
            if target in used:
                target = f"{pathlib.Path(name).stem}_{src.suffix.lstrip('.')}.webp"
            counter = 2
            while target in used:
                target = f"{pathlib.Path(name).stem}_{counter}.webp"
                counter += 1
        mapping[name] = target
        used.add(target)

    dir_path = IMG_DIR / platform
    existing = {p.name for p in dir_path.iterdir() if p.is_file()}
    stale = sorted(existing - set(mapping.keys()) - used)
    return json_path, root, entries, mapping, kinds, stale


def check(platforms=PLATFORMS) -> int:
    problems = 0
    for platform in platforms:
        json_path, _root, entries, mapping, kinds, stale = plan_platform(platform)
        refs = [v.get("local_file") for _, v in entries if isinstance(v, dict) and v.get("local_file")]
        if len(refs) != len(set(refs)):
            print(f"[{platform}] duplicate local_file references: {len(refs) - len(set(refs))}")
            problems += 1
        if stale:
            print(f"[{platform}] unreferenced files: {len(stale)} ({', '.join(stale[:3])}...)")
            problems += 1
        for name in sorted(set(refs)):
            target = mapping[name]
            if name != target:
                print(f"[{platform}] local_file {name} should be {target}")
                problems += 1
                continue
            actual = sniff_kind(IMG_DIR / platform / name)
            if name.endswith(".gif") and actual != "gif":
                print(f"[{platform}] {name} is not a real GIF")
                problems += 1
            elif name.endswith(".webp") and actual != "webp":
                print(f"[{platform}] {name} is not a real WebP")
                problems += 1
    return problems


def apply(platforms=PLATFORMS) -> None:
    if not shutil.which("cwebp"):
        raise SystemExit("cwebp not found in PATH")
    for platform in platforms:
        json_path, root, entries, mapping, kinds, stale = plan_platform(platform)
        dir_path = IMG_DIR / platform
        before = sum(p.stat().st_size for p in dir_path.iterdir() if p.is_file())
        converted = 0
        kept_gif = 0
        with tempfile.TemporaryDirectory(prefix=f"lp-emo-{platform}-") as tmp:
            tmp_dir = pathlib.Path(tmp)
            staged: dict[str, pathlib.Path] = {}
            for name, target in mapping.items():
                src = dir_path / name
                if kinds[name] == "gif":
                    kept_gif += 1
                    out = tmp_dir / f"gif-{len(staged)}.gif"
                    shutil.copy2(src, out)
                    staged[target] = out
                    continue
                dims = raster_dimensions(src, kinds[name])
                if dims is None:
                    raise SystemExit(f"unexpected animated WebP in bundled platform: {src}")
                w, h = dims
                scale = min(1.0, MAX_EDGE / max(w, h))
                nw = max(1, round(w * scale))
                nh = max(1, round(h * scale))
                out = tmp_dir / f"webp-{len(staged)}.webp"
                subprocess.run(
                    [
                        "cwebp", "-quiet", "-q", str(WEBP_QUALITY), "-m", "6",
                        "-resize", str(nw), str(nh), str(src), "-o", str(out),
                    ],
                    check=True,
                )
                staged[target] = out
                converted += 1

            # Update JSON references before swapping files.
            for _, value in entries:
                if isinstance(value, dict) and value.get("local_file"):
                    value["local_file"] = mapping[str(value["local_file"])]
            save_entries(json_path, root, entries)

            for p in list(dir_path.iterdir()):
                if p.is_file():
                    p.unlink()
            for target, staged_file in staged.items():
                shutil.copy2(staged_file, dir_path / target)
            after = sum(p.stat().st_size for p in dir_path.iterdir() if p.is_file())
        print(
            f"[{platform}] converted={converted} gif={kept_gif} removed_stale={len(stale)} "
            f"{before/1048576:.2f} -> {after/1048576:.2f} MiB"
        )

def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--apply", action="store_true")
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    if args.check:
        problems = check()
        print("emoji assets OK" if problems == 0 else f"{problems} emoji asset problem(s)")
        raise SystemExit(0 if problems == 0 else 1)
    if args.apply:
        apply()
        raise SystemExit(0)
    total_before = total_after = 0
    for platform in PLATFORMS:
        _jp, _root, _entries, mapping, kinds, stale = plan_platform(platform)
        dir_path = IMG_DIR / platform
        before = sum(p.stat().st_size for p in dir_path.iterdir() if p.is_file())
        refs_before = sum(
            p.stat().st_size for p in dir_path.iterdir() if p.is_file() and p.name in mapping
        )
        print(
            f"{platform:9} refs={len(mapping):4} stale={len(stale):2} "
            f"gif={sum(1 for k in kinds.values() if k == 'gif'):2} "
            f"dir={before/1048576:.2f} MiB referenced={refs_before/1048576:.2f} MiB"
        )
        total_before += before
        total_after += refs_before
    print(f"total dir={total_before/1048576:.2f} MiB referenced={total_after/1048576:.2f} MiB")


if __name__ == "__main__":
    main()