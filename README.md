# Cadence — 100% Local Apple Silicon MLX Voice Input

**Press one key anywhere on your Mac, speak naturally, and clean written text appears right where your cursor is — 100% private and local on Apple Silicon.**

[![Download Cadence v1.0.0](https://img.shields.io/badge/Download-v1.0.0%20for%20Apple%20Silicon-111111?style=for-the-badge&logo=apple)](https://github.com/lekt9/cadence/releases/latest)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue?style=for-the-badge)](LICENSE)
[![macOS 14+ Apple Silicon](https://img.shields.io/badge/macOS-14%2B%20Apple%20Silicon-555555?style=for-the-badge)](https://github.com/lekt9/cadence/releases/latest)

<p align="center">
  <img src="docs/assets/demo.gif" alt="Cadence Launch Demo" width="840" />
</p>

<p align="center">
  <a href="https://github.com/lekt9/cadence/releases/latest/download/launch_video.mp4"><strong>Watch Full HD Launch Demo (1280×720 MP4)</strong></a> ·
  <a href="https://github.com/lekt9/cadence/releases/latest"><strong>Download Signed App (.zip)</strong></a> ·
  <a href="docs/LAUNCH_PLAYBOOK.md">Release &amp; Distribution Playbook</a>
</p>

---

## Install in 10 Seconds

### Option 1 — One-Line Installer (Recommended)

Downloads the Developer ID + Hardened Runtime signed release, verifies its SHA-256 checksum, installs into `~/Applications/Cadence.app`, registers with LaunchServices, and launches Cadence:

```bash
curl -fsSL https://raw.githubusercontent.com/lekt9/cadence/main/scripts/install.sh | bash
```

### Option 2 — Direct Download

1. Download **`Cadence-1.0.0-arm64.zip`** from the [Latest GitHub Release](https://github.com/lekt9/cadence/releases/latest).
2. Unzip and move **`Cadence.app`** to `/Applications` or `~/Applications`.
3. Open **Cadence**, grant **Microphone** and **Accessibility** permissions when prompted, and hold **Right Option (`⌥`)** in any app (Slack, Mail, Notes, Cursor, Chrome) to dictate.

### Option 3 — Homebrew Cask

```bash
brew install --cask https://raw.githubusercontent.com/lekt9/cadence/main/Casks/cadence.rb
```

### Local MLX Speech Engine Setup

Cadence runs speech recognition (`mlx-community/whisper-large-v3-turbo`) and optional text cleanup (`mlx-community/Qwen2.5-1.5B-Instruct-4bit`) completely offline on your Mac via Apple MLX:

```bash
git clone https://github.com/lekt9/cadence.git
cd cadence/daemon
uv sync
uv run python -m cadence_daemon.server
```

---

## Product Tour

### Zero-Text Floating Waveform Pill
Floats quietly at the bottom of your active display while recording without stealing focus from your cursor.

<p align="center">
  <img src="docs/assets/pill_overlay.png" alt="Cadence Floating Waveform Pill" width="780" />
</p>

### Native macOS Settings, History & Personal Dictionary

| Native Settings (4 Plain Controls) | Zero-Loss History &amp; Audio Replay |
| :---: | :---: |
| ![Cadence Settings](docs/assets/settings_window.png) | ![Cadence History](docs/assets/history_window.png) |

---

## Why Cadence Beats Cloud Voice Tools

Every architectural choice in Cadence directly targets validated weaknesses reported by Wispr Flow users across 10 live Reddit threads ([full breakdown](docs/WISPR_FLOW_ANALYSIS.md)):

| Area | Cloud Voice Tools (Reddit Pain Points) | Cadence (Native macOS + MLX) |
|---|---|---|
| **Latency & Reliability** | Cloud outages, *"taking longer than usual"* | **793 ms median warm E2E** on Apple M5 via MLX + clean-utterance fast-path; works offline |
| **Privacy** | Cloud audio upload, screenshots, account lock-in | Loopback-only (`127.0.0.1:18421`), zero cloud calls, zero screenshots, zero subscription |
| **Question Fidelity** | AI rewrites answer dictated questions like a chatbot | Deterministic anti-chatbot guard preserves `?` questions and blocks unsolicited replies |
| **Clipboard Safety** | Hangs `Cmd+C`, double-pasting, clobbered pasteboard | Tier-1 `AXUIElement` direct insert; Tier-2 full-UTI clipboard snapshot & guarded restore |
| **Self-Correction** | *"Ignore that and start again"* transcribed literally | Deterministic + MLX spoken self-correction (*"Tuesday, wait no, Thursday"*) |
| **Sleep & Audio Routes** | Stops responding after Mac sleep or AirPods switch | `NSWorkspace` sleep/wake + `AVAudioEngineConfigurationChange` + hotkey monitor recovery |
| **Native Footprint** | Heavy Electron wrapper, startup window spam | **~280 KB zipped** native Swift app (`Cadence.app`), silent menu bar launch |
| **Zero-Loss Recovery** | Lost dictation when cancelled or app focus changes | Every recording saved locally in SQLite + WAV with Audio Replay, Copy & Re-Process |

---

## Architecture

```
┌─────────────────────────────────────────────────────────────────────────┐
│  Layer 1: Cadence.app (Native Swift · AppKit + SwiftUI · Hardened)      │
│  ├─ HotkeyManager    CGEventTap + NSEvent: Hold Right ⌥ / Fn / ⌥Space,  │
│  │                   Double-Tap Hands-Free, Shift+Hotkey Edit, Esc Save │
│  ├─ AudioRecorder    CoreAudio HAL (physical + virtual mics) + 16kHz    │
│  │                   mono WAV + AVAudioEngineConfigurationChange reset  │
│  ├─ ContextDetector  NSWorkspace frontmostApplication bundleID locally  │
│  ├─ OverlayPanel     Non-activating NSPanel frosted waveform capsule    │
│  ├─ TextInserter     Tier-1 AXUIElement direct insert;                  │
│  │                   Tier-2 full-UTI clipboard snapshot -> restore      │
│  └─ CadenceWindow    History/Replay, Personal Dictionary, & Settings    │
└───────────────────────────────┬─────────────────────────────────────────┘
                                │ HTTP 127.0.0.1:18421 (localhost only)
┌───────────────────────────────▼─────────────────────────────────────────┐
│  Layer 2: cadence-daemon (Python 3.12 · Apple Silicon MLX)              │
│  ├─ asr.py           Warm MLX Whisper (`whisper-large-v3-turbo`) + VAD  │
│  ├─ postprocess.py   Filler strip, spoken restarts, exact dictionary    │
│  ├─ polish.py        Warm MLX LLM (`Qwen2.5-1.5B-Instruct-4bit`) +      │
│  │                   anti-chatbot sanitizer + clean-input fast-path     │
│  └─ storage.py       Local SQLite + WAV recordings                      │
└─────────────────────────────────────────────────────────────────────────┘
```

---

## Default Global Shortcuts

- **Hold Right Option (`⌥`):** Hold to dictate, release to transcribe & insert at cursor.
- **Double-Tap Right Option (`⌥`):** Lock hands-free recording; tap once more to finish & insert.
- **Shift + Hotkey:** Voice-edit currently highlighted text in the active app.
- **`Esc` while recording:** Cancel cleanly while saving the WAV to **History** for zero-loss recovery.

---

## Build & Verify from Source

Requires macOS 14+ on Apple Silicon with Xcode Command Line Tools (`swiftc`) and `uv`:

```bash
# 1. Build & Developer ID sign .build/dist/Cadence.app
bash scripts/build_app.sh

# 2. Run native Swift core invariant + Python MLX post-processing tests
bash scripts/run_core_tests.sh
```

---

## Release & Commercial Distribution Pipeline

Every tagged release passes automated unit tests, `100/100` UI complexity audit, Developer ID + Hardened Runtime `codesign --verify --deep --strict`, live CoreAudio capture, and macOS sleep/wake regression contracts before cutting a signed GitHub Release with SHA-256 checksums. See [`docs/LAUNCH_PLAYBOOK.md`](docs/LAUNCH_PLAYBOOK.md) for cutting releases, Homebrew tap packaging, and direct Pro/Sponsor monetization.

## License

[MIT License](LICENSE) — Copyright (c) 2026 Lewis Tham.
