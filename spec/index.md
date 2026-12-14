# Cadence — Product Specification & Formal Invariants

> **One-sentence user promise:** Press one key anywhere on your Mac, speak naturally, and clean written text appears right where your cursor is — 100% private and local on Apple Silicon.

## 1. Problem Grounding (Wispr Flow Reddit Audit via Access)

Empirical audit of 10 live Reddit threads (`r/WisprFlow`, `r/macapps`, `r/raycastapp`, `r/ProductivityApps`, `r/SideProject`, archived in `docs/WISPR_FLOW_ANALYSIS.md`) identified ten recurring failure modes in cloud dictation tools:

1. **Silent dictation loss** when networks hiccup or sessions time out.
2. **Cloud privacy & subscription friction** ($15/month, mandatory cloud audio upload, login resets).
3. **Electron / background resource bloat** (high idle RAM, sluggish wake).
4. **Destructive clipboard overwrite** (clobbering images, rich text, or copied code on paste).
5. **Virtual & Bluetooth microphone failures** (AirPods, BlackHole, Loopback, USB interfaces ignored or garbled).
6. **Aggressive AI over-rewriting** (hallucinated phrasing, broken developer identifiers, accidental assistant replies).
7. **Missing per-app tone & structure** (same rigid output in Slack, Mail, Notes, and code editors).
8. **Weak custom vocabulary & shorthand** (proper nouns and technical terms mangled).
9. **Focus stealing on overlay appearance** (dismissing popovers or breaking active text cursors).
10. **Settings clutter & engineering jargon** (model names, thresholds, and debug switches exposed to everyday users).

## 2. Primary Surface Scope Cap (`<= 3` Surfaces — Taste Principle T-002)

Cadence strictly limits its user-facing macOS UI to **three native SwiftUI / AppKit surfaces**:

1. **Menu Bar Extra (`MenuBarExtra`)**
   - Quiet native SF Symbol waveform icon (`waveform` / `waveform.circle.fill`).
   - Minimal actions: Dictate / Stop, Copy Last Dictation, Open Cadence, Quit.
2. **Floating Recording Pill (`OverlayPanel`, non-activating `NSPanel`)**
   - Appears gently near the bottom-center of the active screen without stealing focus (`nonactivatingPanel`, `canBecomeKey = false`).
   - **Normal listening state:** Zero buttons and zero text — only a frosted Apple vibrancy capsule with live reactive waveform bars and a subtle recording pulse.
   - **Processing state:** Smooth animated dots inside the same minimal capsule (no technical status text).
   - **Recovery state (only on failure):** Brief calm pill note ("Saved — press ⌘V to paste") that fades automatically.
3. **Compact Native Window (`CadenceWindow`)**
   - Native macOS tabbed window with three calm views:
     - **History:** Recent dictations with one-click Copy and Re-try (guarantees zero lost speech).
     - **Dictionary:** Personal names, terms, and spoken shortcuts (e.g. "my calendar" -> booking link).
     - **Settings:** Strictly `<= 5` plain-English controls:
       1. Dictation Shortcut (Hold or Double-Tap)
       2. Microphone (Physical, Bluetooth, and Virtual devices)
       3. Writing Style (Auto by App, Casual, Clean, Email, Code)
       4. Spoken Language
       5. Subtle Sound Cues (On / Off)
   - **Strict anti-jargon rule:** Zero visible model identifiers, token rates, VAD thresholds, inference latency numbers, localhost ports, or technical plumbing terms.

## 3. Formal State Machine & Safety Invariants (Quint-Style)

### States
```
State ::= Idle | Recording | Processing | Inserting | SavedFallback
```

### Valid Transitions
- `Idle -> Recording` on global hotkey press (hold mode) or double-tap (hands-free mode), only when Microphone permission is granted.
- `Recording -> Processing` on hotkey release (hold mode) or second tap (hands-free mode) when captured duration >= 0.25s.
- `Recording -> Idle` on `Escape` key cancel or duration < 0.25s (discarded cleanly; clipboard untouched).
- `Processing -> Inserting` when local ASR + cleanup returns non-empty polished text.
- `Processing -> SavedFallback` if local engine fails (raw audio WAV is persisted locally for one-click retry).
- `Inserting -> Idle` after Tier-1 Accessibility insertion or Tier-2 full-UTI clipboard paste + restore completes.
- `Inserting -> SavedFallback` if target app rejects insertion (polished text persisted to local History and copied safely).
- `SavedFallback -> Idle` after user dismisses or 4s auto-fade.

### Safety Invariants
1. **Inv-1 (`ZeroDataLoss`):** For every `Recording -> Processing` event, raw 16 kHz mono WAV audio is written locally before inference starts; no utterance is ever dropped silently.
2. **Inv-2 (`ClipboardPreservation`):** Before Tier-2 paste insertion, every `NSPasteboardItem` and all its UTIs (`public.utf8-plain-text`, `public.png`, `public.rtf`, `public.html`, file URLs) are snapshotted in memory and restored intact after paste delivery, and never modified on `Escape` cancel or error.
3. **Inv-3 (`NonFocusStealing`):** Showing, animating, or hiding `OverlayPanel` MUST NEVER change `NSWorkspace.shared.frontmostApplication` or the active text field's `AXFocusedUIElement`.
4. **Inv-4 (`LocalOnlyPrivacy`):** Zero audio bytes or transcripts leave `127.0.0.1`; the local MLX daemon binds exclusively to loopback `127.0.0.1:18421`.
5. **Inv-5 (`MeaningPreservation`):** Text cleanup removes fillers and resolves spoken self-corrections ("Tuesday — actually Thursday" -> "Thursday") without inventing facts or answering spoken questions as a chatbot.
6. **Inv-6 (`FreshBuildTraceability`):** Every launched `Cadence.app` binary emits `BOOT build_sha=<sha> pid=<pid>` on startup to stdout and `.harness/logs/app.log`.

## 4. Stage 1 Causal Taste Predictions

| Entry | Prediction for Cadence | Verification Gate |
| --- | --- | --- |
| **T-001** | Every stage is verified mechanically via `.contracts/gates/` and `BOOT build_sha` hot-swap | `harness_cli.py gate --require-fresh` |
| **T-002** | Floating pill has 0 buttons/0 text during normal dictation; Settings has <= 5 plain controls; `complexity_audit.py` scores >= 95 | `stage-5-qa-ui-parity` |
| **T-003** | 100% native Swift 6 / AppKit / SwiftUI frontend + Apple Silicon MLX backend (`<1.0s` end-to-end median warm insert on M5) | `stage-2-research-bakeoff`, `stage-5-qa-api-core` |
| **T-004** | Frozen Stage 3 visual baselines govern pill proportions, vibrancy, and window restraint before UI refactoring | `stage-3-visual-baseline`, `stage-5-qa-ui-parity` |
| **H-001** | Subtle 108x34 pt frosted capsule with 7 reactive waveform bars and soft macOS sound cues feels calm and invisible | Stage 5 CUA + user review |
| **H-002** | Audio resampling, per-app tone detection, clipboard restore, and local caching stay invisible smart defaults | `complexity_audit.py` + Stage 5 CUA |
| **H-003** | Fast local `whisper-large-v3-turbo` (~300ms warm) + 4-bit `Qwen2.5-1.5B` (~250ms warm) hits `<0.9s` end-to-end without sacrificing accuracy | `.harness/logs/benchmarks.json` |
| **H-004** | Native macOS HIG chrome (`Form`, `TabView`, SF Symbols, `NSVisualEffectView`) beats bespoke dark-mode AI dashboards | Stage 5 visual parity |
