#!/usr/bin/env python3
"""
Self-contained strict behavioral test-matrix and output-media verifier for Cadence.
Preserves exact v0.1.4 product-builder-harness contract semantics under v0.2 tastemaker CLI.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import pathlib
import struct
import subprocess
import sys
from typing import Any


def sha256_path(fp: pathlib.Path) -> str:
    h = hashlib.sha256()
    with fp.open("rb") as fh:
        for chunk in iter(lambda: fh.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def inspect_image(fp: pathlib.Path) -> tuple[bool, dict[str, Any]]:
    data = fp.read_bytes()
    size = len(data)
    if size < 24:
        return False, {"error": "IMAGE_TOO_SMALL", "bytes": size}
    if data[:8] == b"\x89PNG\r\n\x1a\n" and data[12:16] == b"IHDR":
        w, h = struct.unpack(">II", data[16:24])
        if w > 0 and h > 0:
            return True, {"format": "png", "width": w, "height": h, "bytes": size}
        return False, {"error": "INVALID_PNG_DIMS", "width": w, "height": h, "bytes": size}
    if data[:2] == b"\xff\xd8":
        return True, {"format": "jpeg", "bytes": size}
    return False, {"error": "INVALID_IMAGE_HEADER", "bytes": size}


def inspect_video(fp: pathlib.Path) -> tuple[bool, dict[str, Any]]:
    data = fp.read_bytes()
    size = len(data)
    if size < 1024:
        return False, {"error": "VIDEO_TOO_SMALL", "bytes": size}
    if b"ftyp" not in data[:64]:
        return False, {"error": "INVALID_MP4_HEADER", "bytes": size}
    meta: dict[str, Any] = {"format": "mp4", "bytes": size}
    ffprobe = pathlib.Path.home() / ".local" / "bin" / "ffprobe"
    probe_bin = ffprobe.as_posix() if ffprobe.exists() else "ffprobe"
    try:
        proc = subprocess.run(
            [probe_bin, "-v", "error", "-show_entries", "format=duration:stream=width,height,codec_name", "-of", "json", fp.as_posix()],
            capture_output=True, text=True, timeout=15
        )
        if proc.returncode == 0 and proc.stdout.strip():
            info = json.loads(proc.stdout)
            dur = float((info.get("format") or {}).get("duration") or 0)
            streams = info.get("streams") or []
            vstream = next((s for s in streams if s.get("width")), {})
            meta.update({
                "duration_s": round(dur, 2),
                "width": vstream.get("width"),
                "height": vstream.get("height"),
                "codec": vstream.get("codec_name"),
            })
            if dur <= 0.5:
                return False, {**meta, "error": "VIDEO_DURATION_TOO_SHORT"}
    except Exception:
        pass
    return True, meta


def cmd_verify_test_matrix(args: argparse.Namespace) -> int:
    project = pathlib.Path(args.project).resolve()
    matrix_path = project / ".harness" / "test_matrix.json"
    if not matrix_path.exists():
        print(json.dumps({"ok": False, "error": "TEST_MATRIX_MISSING"}, indent=2))
        return 1
    matrix = json.loads(matrix_path.read_text(encoding="utf-8"))
    required_layers = ["api_core", "ui_parity", "desktop_os", "cua_installed"]
    use_cases = matrix.get("use_cases", [])
    errors: list[str] = []
    if not isinstance(use_cases, list) or len(use_cases) < 3:
        errors.append("Need at least 3 behavioral use_cases")
    layer_cases: dict[str, list[str]] = {ly: [] for ly in required_layers}
    for idx, uc in enumerate(use_cases):
        uid = uc.get("id") or f"UC-{idx+1:03d}"
        for field in ("use_case", "given", "when", "then"):
            if not uc.get(field):
                errors.append(f"{uid}: missing '{field}'")
        lmap = uc.get("layers", {})
        for ly in required_layers:
            for t in lmap.get(ly, []):
                if t:
                    layer_cases[ly].append(str(t))
    for ly in required_layers:
        if not layer_cases[ly]:
            errors.append(f"Layer '{ly}' has 0 mapped test cases")

    if args.spec_only:
        out = {
            "ok": len(errors) == 0,
            "mode": "spec_only",
            "use_case_count": len(use_cases),
            "layer_test_counts": {k: len(v) for k, v in layer_cases.items()},
            "errors": errors,
        }
        print(json.dumps(out, indent=2))
        return 0 if out["ok"] else 1

    check_layers = [args.layer] if args.layer else required_layers
    for ly in check_layers:
        expected = sorted(set(layer_cases.get(ly, [])))
        res_path = project / ".harness" / "artifacts" / f"test_results_{ly}.json"
        if not res_path.exists():
            errors.append(f"Missing {res_path.relative_to(project)}")
            continue
        res = json.loads(res_path.read_text(encoding="utf-8"))
        cases = res.get("cases", {})
        miss = [tc for tc in expected if tc not in cases]
        fail = [tc for tc in expected if cases.get(tc) != "PASS"]
        if miss:
            errors.append(f"{ly} unexecuted: {miss}")
        if fail:
            errors.append(f"{ly} non-PASS: {fail}")

    out = {"ok": len(errors) == 0, "checked_layers": check_layers, "errors": errors}
    print(json.dumps(out, indent=2))
    return 0 if out["ok"] else 1


def cmd_audit_outputs(args: argparse.Namespace) -> int:
    project = pathlib.Path(args.project).resolve()
    scan_specs = [
        ("baseline", project / ".harness" / "baseline"),
        ("screenshot", project / ".harness" / "screenshots"),
        ("output", project / ".harness" / "outputs"),
        ("artifact", project / ".harness" / "artifacts"),
    ]
    items: list[dict[str, Any]] = []
    failures: list[dict[str, Any]] = []
    screenshot_count = 0
    video_count = 0

    for category, root in scan_specs:
        if not root.exists():
            continue
        for fp in sorted(root.iterdir()):
            if fp.name in ("manifest.json", "audit_gallery.md", ".DS_Store") or not fp.is_file():
                continue
            ext = fp.suffix.lower()
            if ext in (".png", ".jpg", ".jpeg"):
                ok, meta = inspect_image(fp)
                if category == "screenshot" and ok:
                    screenshot_count += 1
                items.append({"category": category, "kind": "image", "path": fp.as_posix(), "ok": ok, "sha256": sha256_path(fp), **meta})
                if not ok:
                    failures.append({"path": fp.as_posix(), **meta})
            elif ext in (".mp4", ".mov", ".webm"):
                ok, meta = inspect_video(fp)
                if ok:
                    video_count += 1
                items.append({"category": category, "kind": "video", "path": fp.as_posix(), "ok": ok, "sha256": sha256_path(fp), **meta})
                if not ok:
                    failures.append({"path": fp.as_posix(), **meta})
            else:
                size = fp.stat().st_size
                ok = size > 0
                items.append({"category": category, "kind": "file", "path": fp.as_posix(), "ok": ok, "bytes": size})
                if not ok:
                    failures.append({"path": fp.as_posix(), "error": "EMPTY_FILE"})

    if args.require_screenshots and screenshot_count == 0:
        failures.append({"error": "NO_SCREENSHOTS_FOUND"})
    if args.require_video and video_count == 0:
        failures.append({"error": "NO_VIDEO_FOUND"})

    out_dir = project / ".harness" / "outputs"
    out_dir.mkdir(parents=True, exist_ok=True)
    manifest = {
        "ok": len(failures) == 0,
        "screenshot_count": screenshot_count,
        "video_count": video_count,
        "items": items,
        "failures": failures,
    }
    (out_dir / "manifest.json").write_text(json.dumps(manifest, indent=2), encoding="utf-8")

    lines = ["# Cadence Audited Output Gallery\n"]
    for it in items:
        if it["kind"] == "image":
            rel = pathlib.Path(it["path"]).name
            lines.append(f"## [{it['category']}] {rel} ({it.get('width', '?')}x{it.get('height', '?')}, {it.get('bytes', 0)} bytes)\n")
            lines.append(f"![{rel}]({it['path']})\n")
        elif it["kind"] == "video":
            rel = pathlib.Path(it["path"]).name
            lines.append(f"## [{it['category']}] {rel} ({it.get('width', '?')}x{it.get('height', '?')}, {it.get('duration_s', '?')}s, {it.get('bytes', 0)} bytes)\n")
    (out_dir / "audit_gallery.md").write_text("\n".join(lines), encoding="utf-8")

    print(json.dumps({"ok": manifest["ok"], "screenshot_count": screenshot_count, "video_count": video_count, "failures": failures}, indent=2))
    return 0 if manifest["ok"] else 1


def main() -> int:
    p = argparse.ArgumentParser()
    sub = p.add_subparsers(dest="cmd", required=True)
    p1 = sub.add_parser("verify-test-matrix")
    p1.add_argument("--project", default=".")
    p1.add_argument("--spec-only", action="store_true")
    p1.add_argument("--layer", default=None)
    p1.set_defaults(func=cmd_verify_test_matrix)

    p2 = sub.add_parser("audit-outputs")
    p2.add_argument("--project", default=".")
    p2.add_argument("--require-screenshots", action="store_true")
    p2.add_argument("--require-video", action="store_true")
    p2.set_defaults(func=cmd_audit_outputs)

    args = p.parse_args()
    return args.func(args)


if __name__ == "__main__":
    sys.exit(main())
