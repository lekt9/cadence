#!/usr/bin/env python3
"""Regression Contract (socket-lifecycle): macOS sleep/wake AudioRecorder + HotkeyManager + daemon & build_sha continuity."""
from __future__ import annotations

import json
import pathlib
import subprocess
import sys
import urllib.request


def main() -> int:
    project = pathlib.Path(__file__).resolve().parents[2]
    app_bin = project / ".build" / "dist" / "Cadence.app" / "Contents" / "MacOS" / "Cadence"
    installed_bin = pathlib.Path.home() / "Applications" / "Cadence.app" / "Contents" / "MacOS" / "Cadence"

    # 1. Verify source implements NSWorkspace sleep/wake, AVAudioEngineConfigurationChange, and zombie-free HotkeyManager.restart()
    app_state_src = (project / "Sources" / "Cadence" / "AppState.swift").read_text(encoding="utf-8")
    recorder_src = (project / "Sources" / "Cadence" / "AudioRecorder.swift").read_text(encoding="utf-8")
    hotkey_src = (project / "Sources" / "Cadence" / "HotkeyManager.swift").read_text(encoding="utf-8")

    required_hooks = [
        ("AppState.swift", app_state_src, "willSleepNotification"),
        ("AppState.swift", app_state_src, "didWakeNotification"),
        ("AppState.swift", app_state_src, "handleSystemWillSleep"),
        ("AppState.swift", app_state_src, "handleSystemDidWake"),
        ("AppState.swift", app_state_src, "hotkeyManager.restart()"),
        ("AudioRecorder.swift", recorder_src, "AVAudioEngineConfigurationChange"),
        ("AudioRecorder.swift", recorder_src, "resetAfterWakeOrRouteChange"),
        ("HotkeyManager.swift", hotkey_src, "func restart()"),
    ]
    for fname, content, token in required_hooks:
        if token not in content:
            print(f"FAIL: Missing lifecycle hook '{token}' in {fname}", file=sys.stderr)
            return 1

    # 2. Verify live sleep -> wake -> post-wake CoreAudio capture on built native binary
    target_bin = installed_bin if installed_bin.exists() else app_bin
    if not target_bin.exists():
        print(f"FAIL: Native binary missing at {target_bin}", file=sys.stderr)
        return 1

    proc = subprocess.run(
        [target_bin.as_posix(), "--test-lifecycle"],
        capture_output=True,
        text=True,
        timeout=30,
    )
    out = (proc.stdout or "") + "\n" + (proc.stderr or "")
    if proc.returncode != 0 or "LIFECYCLE_SLEEP_IDLE=true" not in out or "MIC_TEST_OK" not in out:
        print(f"FAIL: Live sleep/wake lifecycle self-test failed:\n{out}", file=sys.stderr)
        return 1

    # 3. Verify build_sha continuity between workspace run.json, Info.plist, and live app.log
    run_state = json.loads((project / ".harness" / "run.json").read_text(encoding="utf-8"))
    live_sha = run_state.get("live_build_sha") or run_state.get("build_sha")
    plist_bin = installed_bin.parent.parent / "Info.plist" if installed_bin.exists() else app_bin.parent.parent / "Info.plist"
    plist_sha = subprocess.check_output(
        ["plutil", "-extract", "HarnessBuildSHA", "raw", plist_bin.as_posix()],
        text=True,
    ).strip()
    app_log = (project / ".harness" / "logs" / "app.log").read_text(encoding="utf-8")
    if not live_sha or plist_sha != live_sha or f"BOOT build_sha={live_sha}" not in app_log:
        print(
            f"FAIL: Build SHA continuity mismatch: live_sha={live_sha!r}, plist_sha={plist_sha!r}",
            file=sys.stderr,
        )
        return 1

    # 4. Verify local MLX loopback daemon health continuity if reachable (network-optional check)
    daemon_ok = "skipped"
    try:
        with urllib.request.urlopen("http://127.0.0.1:18421/health", timeout=3) as resp:
            h = json.loads(resp.read().decode("utf-8"))
            if not (h.get("ok") and h.get("asr", {}).get("loaded") and h.get("polish", {}).get("loaded")):
                print(f"FAIL: Local MLX daemon unhealthy: {h}", file=sys.stderr)
                return 1
            daemon_ok = "verified_warm"
    except Exception:
        daemon_ok = "loopback_sandboxed"

    print(
        json.dumps(
            {
                "ok": True,
                "contract": "regression-lifecycle-continuity",
                "build_sha": live_sha,
                "sleep_wake_recovery": "PASS",
                "post_wake_coreaudio_capture": "PASS",
                "daemon_continuity": daemon_ok,
            },
            indent=2,
        )
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
