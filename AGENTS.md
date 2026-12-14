# AGENTS.md — Bound to `product-builder-harness`

This repository is governed by the `product-builder-harness` Manus Skill (`SKILL.md`). Read the skill first before planning, editing, or reviewing code.

## Non-stop CI, QA, Messaging & GTM Goal Contract (Manus `/goal` Equivalent)

1. Read `.harness/goal.json` and run `harness_cli.py pipeline --project .` on session start. It shows the active **Inner Goal**, **Outer Goal**, full CI -> Messaging -> GTM contract DAG, and `execution_host` (`cloud` vs `local`) routing.
2. **Write & enforce BDD use cases across every layer (`MP-010`):** In Stage 1, author `.harness/test_matrix.json` mapping >= 3 `given`/`when`/`then` user use cases to concrete test case IDs across every layer (`api_core`, `ui_parity`, `desktop_os`, `cua_installed`). Every Stage 5 QA layer must record explicit `PASS` results for all its mapped test cases (`verify-test-matrix`).
3. **Cloud-Heavy / Local-Light Compute Offload (`MP-008`):** Run every `execution_host: "cloud"` stage in Manus Cloud Sandbox / cloud APIs (research, baseline mockups, proofs, VLM audits, messaging, launch video rendering, fleet audits) so the user's computer never lags. Keep only thin native OS compile/CUA steps local (`nice -n 10`).
4. **Never declare done early** until the Contract Graph stop-gate exits `0` on a verified fresh `build_sha`:
   ```bash
   python3 "$HARNESS_SKILL_DIR/scripts/harness_cli.py" gate --project . --require-fresh
   ```
5. **Never edit pinned verifiers** (`verifier_inputs` in `.contracts/gates/*.json`) to force a pass (`VERIFIER_TAMPERED`).
6. **Always hot-swap fresh builds** before testing, screenshotting, or handing off:
   ```bash
   python3 "$HARNESS_SKILL_DIR/scripts/harness_cli.py" build --project . --swap --cmd "<build-cmd>" --launch-cmd "<run-cmd>"
   ```
7. **Separate generator and evaluator + universal output audit (`MP-007`):** Spawn a fresh subagent for Stage 5 QA and run `harness_cli.py audit-outputs --project . --require-screenshots --extra-dir <download-or-install-dir>` so every screenshot, running app bundle, video, and downloaded artifact is verified and collected in `.harness/outputs/audit_gallery.md`.
8. **CI -> Messaging -> GTM Launch (`MP-009`):** Once `stage-5-qa-cua-installed` passes, automatically execute `stage-6-messaging` (`openai/gpt-6.3-astra` plain-English positioning/X copy/video script) and `stage-7-gtm-launch` (`alibaba/happywan` + FFmpeg banger video audited with `--require-video`, real user access link/package, and X launch pack). Always obtain explicit user confirmation showing exact X copy, access URL, and audited video before publishing publicly.
9. **Fixed LLM roster & credentials:** Use `OPENROUTER_API_KEY` from Manus connector `Harness OpenRouter API` (or `~/.harness/secrets.env` locally; never commit raw keys) bound exclusively to `openai/gpt-6.3-astra`, `typesafe/jev-router`, and `alibaba/happywan`.
10. **Compound learning & fleet propagation (Outer Goal, `MP-006`):** After user feedback, log observations (`harness_cli.py observe`), run Stage 8 reflection, validate and hot-swap `product-builder-harness`, and run `harness_cli.py fleet audit` so all previously built projects inherit new metapatterns.
