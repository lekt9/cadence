# Cadence Release & Commercial Distribution Playbook

This playbook defines the end-to-end pipeline from verified build to public download, easy installation, and commercial distribution.

## 1. Automated Pre-Release Gate Checklist
Before cutting any public release tag (`vX.Y.Z`), all Contract-Graph gates must pass on a fresh `build_sha`:
- **Layer 1 (`api_core`):** `bash scripts/run_core_tests.sh` (Swift state machine + clipboard invariants + Python MLX post-processing & anti-chatbot tests).
- **Layer 2 (`ui_parity`):** `complexity_audit.py --path Sources --threshold 85` (`100/100`), fresh live UI screenshots copied to `docs/assets/`.
- **Layer 3 (`desktop_os`):** Signed Developer ID + Hardened Runtime `.app` (`codesign --verify --deep --strict`), `NSMicrophoneUsageDescription` + `com.apple.security.device.audio-input`, LaunchServices install (`lsregister -f` + `open -a`), and live CoreAudio `--test-microphone` pass.
- **Layer 4 (`cua_installed`) + Lifecycle Regression:** Real installed app walkthrough + `--test-lifecycle` (`NSWorkspace` sleep/wake + `AVAudioEngineConfigurationChange` + zombie-free `HotkeyManager.restart()`).

## 2. Cutting a Proper Signed GitHub Release
Use the built-in harness release command (which generates `.sha256` checksums, refreshes `docs/assets/demo.gif`, creates/updates the GitHub Release, and updates `.harness/artifacts/gtm_package.json`):

```bash
python3 "<harness-dir>/scripts/harness_cli.py" cut-release \
  --project . \
  --tag v1.0.0 \
  --title "Cadence v1.0.0 — 100% Local Apple Silicon Voice Input" \
  --asset .harness/outputs/Cadence-1.0.0-arm64.zip \
  --asset .harness/outputs/launch_video.mp4 \
  --generate-readme-gif
```

Update `Casks/cadence.rb` `version` and `sha256` from `.harness/outputs/Cadence-1.0.0-arm64.zip.sha256` whenever a new version ships.

## 3. Frictionless Install Channels
1. **One-line `curl | bash` installer:** `curl -fsSL https://raw.githubusercontent.com/lekt9/cadence/main/scripts/install.sh | bash` (auto-verifies SHA-256, registers LaunchServices, launches app).
2. **Direct GitHub Release `.zip`:** Signed Developer ID binary attached to `https://github.com/lekt9/cadence/releases/latest`.
3. **Homebrew Cask:** `brew install --cask https://raw.githubusercontent.com/lekt9/cadence/main/Casks/cadence.rb` (or publish to a dedicated `homebrew-tap` repo for `brew install --cask lekt9/tap/cadence`).

## 4. Commercial / Monetization Pipeline (Open-Core & Direct Sales)
- **Top-of-funnel (Free / MIT Open Source):** GitHub README with autoplaying `demo.gif`, 10-second install, and X/Product Hunt launch demo (`launch_video.mp4`).
- **Paid / Convenience Tier (Zero-Setup Signed `.dmg` + Bundled MLX Runtime / Team License):**
  - Package a notarized `.dmg` bundling the standalone MLX runtime (zero Python/`uv` setup) and sell direct one-time lifetime licenses ($29–$49) via Stripe Payment Link / Lemon Squeezy / Polar / GitHub Sponsors.
  - Place the checkout CTA button right next to the free Download badge in `README.md` and on the landing page (`Get Zero-Setup Pro .dmg`).
- **Launch Distribution Assets (Ready in `.harness/outputs/`):**
  - `.harness/outputs/launch_video.mp4` (`15.8s`, 1280×720 H.264) for X, Product Hunt, and Hacker News Show HN.
  - `.harness/outputs/messaging.md` & `.harness/artifacts/gtm_package.json` (`x_post_draft`, 3 concrete benefits, benchmark proof).
