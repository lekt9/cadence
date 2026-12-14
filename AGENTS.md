# AGENTS.md — Bound to `product-builder-harness`

This repository is governed by the `product-builder-harness` Manus Skill (`SKILL.md`). Read `SKILL.md` before planning, editing, or reviewing code.

## Workspace Binding

1. **Inspect goal & routing on session start:** Read `.harness/goal.json` and run `python3 "$HARNESS_SKILL_DIR/scripts/harness_cli.py" pipeline --project .` (follow `references/ci-gtm-pipeline.md` for cloud vs local `--nice 10` offload).
2. **Do not stop early:** Continue through all stages until the fail-closed stop-gate exits `0` on a fresh live build:
   ```bash
   python3 "$HARNESS_SKILL_DIR/scripts/harness_cli.py" gate --project . --require-fresh
   ```
3. **Always rebuild & verify live swap before QA:**
   ```bash
   python3 "$HARNESS_SKILL_DIR/scripts/harness_cli.py" build --project . --swap --nice 10 --cmd "<build-cmd>" --launch-cmd "<run-cmd>"
   ```
4. **Never edit pinned verifiers** (`verifier_inputs`) or commit credentials (use `OPENROUTER_API_KEY` from `Harness OpenRouter API` / `~/.harness/secrets.env` with fixed roster `openai/gpt-6.3-astra`, `typesafe/jev-router`, `alibaba/happywan`).
5. **Fresh evaluator + full output audit:** Spawn a fresh subagent for Stage 5 QA and verify every artifact with `harness_cli.py audit-outputs --project . --require-screenshots`.
6. **Public-write confirmation gate:** Never publish publicly to X without presenting the exact `x_post_draft`, `access_url`, and audited `launch_video.mp4` for explicit user approval.
