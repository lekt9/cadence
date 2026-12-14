# Cadence — 100% Local Apple Silicon MLX Desktop Voice Input

Cadence is a native macOS desktop voice input method built with **Swift 6 (AppKit + SwiftUI)** and a warm local **Apple Silicon MLX** inference daemon (`mlx-whisper` + `mlx-lm`). Press a global keyboard shortcut in **any** macOS app, speak naturally, and Cadence transcribes, cleans/polishes your speech for written communication, and inserts it directly into the active text field—with **zero cloud calls, zero screenshots, zero keystroke logging, and zero subscription**.

Every architectural choice in Cadence directly targets validated weaknesses reported by Wispr Flow users across 10 live Reddit threads analyzed via Access (full report in [docs/WISPR_FLOW_ANALYSIS.md](docs/WISPR_FLOW_ANALYSIS.md)).

---

## Why Cadence Beats Wispr Flow

| Area | Wispr Flow Pain Point (Reddit) | Cadence (Native macOS + MLX) |
|---|---|---|
| **Reliability & Latency** | Cloud outages (2h+ downtime), *"taking longer than usual"* | 100% on-device MLX GPU inference kept warm in unified memory; works offline |
| **Privacy** | Cloud audio upload, screenshots, post-dictation keystroke & clipboard watching | Loopback-only (`127.0.0.1:18421`), zero screenshots, zero keylogging, zero sign-in |
| **Clipboard Safety** | Hangs `Cmd+C`, double-pasting, clobbered clipboard | Tier-1 direct `AXUIElement` cursor insert (zero clipboard touch); Tier-2 full-UTI pasteboard snapshot & guarded restore |
| **Quality Control** | Silent model regressions, unwanted AI rewrites, profanity censorship (`f***ing`) | 3 explicit modes (`Smart Polish`, `Verbatim Clean`, `Raw Exact`), user-selectable local MLX models, zero censorship |
| **Self-Correction** | *"Ignore that and start again"* transcribed literally | Deterministic + LLM spoken self-correction (*"scratch that"*, *"ignore that and start again"*, *"actually make that Thursday"*) |
| **Multilingual** | Forced manual language toggle; accidental translation | Automatic 99-language detection (`task="transcribe"`, `language=None`) with optional pin |
| **Native Footprint** | Heavy Electron app, startup window spam, late Dark Mode | **1.5 MB** native Swift binary (`Cadence.app`), silent menubar launch, native macOS Dark/Light Mode |
| **Audio Routing** | Resets microphone; blocked virtual audio devices | CoreAudio HAL selector supporting physical, Bluetooth & virtual devices (BlackHole, Krisp), persisted by UID |
| **Recovery** | Beloved Wispr strength: zero-loss audio recovery | Every dictation—including Esc-cancelled clips—saved in local SQLite + WAV with Audio Replay, Diff, Copy & Re-Process |

---

## Architecture

```
┌─────────────────────────────────────────────────────────────────────────┐
│  Layer 1: Cadence.app (Native Swift 6 · AppKit + SwiftUI · 1.5 MB)      │
│  ├─ HotkeyManager    CGEventTap: Hold Right ⌥ / Fn / ⌥Space,            │
│  │                   Double-Tap Hands-Free, Shift+Hotkey Edit Selection,│
│  │                   Esc Cancel (with Zero-Loss Audio Save)             │
│  ├─ AudioRecorder    CoreAudio HAL (physical + virtual mics, UID-saved) │
│  │                   + AVAudioEngine 16kHz mono WAV + 60fps RMS bars    │
│  ├─ ContextDetector  NSWorkspace frontmostApplication bundleID locally  │
│  ├─ OverlayPanel     Non-activating NSPanel floating waveform capsule   │
│  ├─ TextInserter     Tier-1 AXUIElement direct insert;                  │
│  │                   Tier-2 full-UTI clipboard snapshot -> Cmd+V ->     │
│  │                   changeCount-guarded restore                        │
│  └─ DashboardView    Overview, History/Replay/Diff, App Profiles,       │
│                      Dictionary, Snippets, & Settings                   │
└───────────────────────────────┬─────────────────────────────────────────┘
                                │ HTTP 127.0.0.1:18421 (localhost only)
┌───────────────────────────────▼─────────────────────────────────────────┐
│  Layer 2: cadence-daemon (Python 3.12 · Apple Silicon MLX)              │
│  ├─ asr.py           Warm MLX Whisper (`whisper-large-v3-turbo` /       │
│  │                   `whisper-small-mlx`) + Energy VAD + initial_prompt │
│  ├─ postprocess.py   Anti-hallucination, spoken restarts/scratch-that,  │
│  │                   filler strip, exact-casing dictionary, snippets    │
│  ├─ polish.py        Warm MLX LLM (`Qwen2.5-1.5B-Instruct-4bit`) with   │
│  │                   app-aware PowerModes & anti-chatbot guardrails     │
│  └─ storage.py       Local SQLite (`~/Library/Application Support/      │
│                      Cadence/cadence.db`) + WAV recordings              │
└─────────────────────────────────────────────────────────────────────────┘
```

---

## Measured Benchmarks (Apple M5 · 16 GB Unified Memory · macOS 26.3)

Measured live via `uv run python tests/test_pipeline.py` using `mlx-community/whisper-large-v3-turbo` + `mlx-community/Qwen2.5-1.5B-Instruct-4bit`:

| Scenario | App Profile / Mode | Audio | ASR (MLX) | Polish (MLX) | Total | Output Verified |
|---|---|---:|---:|---:|---:|---|
| Slack Casual + Semantic Self-Correction | `chat` / `smart_polish` | 6.88s | 3178ms | 814ms | 4002ms | Resolved *"Tuesday, wait no actually Thursday"* cleanly |
| Email Greeting, Paragraphs & Sign-Off | `email` / `smart_polish` | 10.77s | 1906ms | 1333ms | 3242ms | Formatted greeting, body paragraphs, and sign-off |
| Cursor / Code Technical Vocabulary | `code` / `smart_polish` | 8.29s | 1292ms | 724ms | 2019ms | Exact `FastAPI`, `MLX`, `PostgreSQL`, `SwiftUI` |
| Spoken Restart + Voice Snippet | `notes` / `smart_polish` | 6.50s | 1428ms | 741ms | 2174ms | Discarded prior clause + expanded `https://cal.com/lewis` |
| Verbatim Clean (Zero LLM Rewrite) | `notes` / `verbatim_clean` | 4.83s | 2217ms | 0ms | 2219ms | Stripped `Um`, applied `Wispr Flow` & `MLX` casing |

---

## Quickstart

```bash
# 1. Build the native macOS Swift app bundle (produces dist/Cadence.app)
./scripts/build_app.sh

# 2. Launch Cadence (starts local MLX daemon automatically + opens Dashboard)
./scripts/launch.sh

# 3. Run unit tests & live Apple Silicon MLX benchmarks
cd daemon && uv run python tests/test_pipeline.py
```

### Default Global Shortcuts
- **Hold Right Option (`⌥`)**: Hold to dictate, release to transcribe & insert at cursor.
- **Double-Tap Right Option (`⌥`)**: Lock hands-free recording; tap once more to finish & insert.
- **Shift + Hotkey**: Voice-edit currently highlighted text in the active app.
- **`Esc` while recording**: Cancel cleanly while saving the WAV to **History** for zero-loss recovery.
