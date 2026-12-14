#!/usr/bin/env bash
set -euo pipefail
python3 .harness/checks/verify_helpers.py audit-outputs --project . --require-screenshots
python3 .harness/checks/verify_helpers.py verify-test-matrix --project . --layer cua_installed
python3 -c "import json, pathlib, sys; r = json.loads(pathlib.Path('.harness/artifacts/cua_qa_report.json').read_text()); score = float(r.get('score', 0)); print(f'DRIVE_CONTRACT_SCORE={score}'); sys.exit(0 if r.get('installed_verified') and r.get('passed') and score >= 85 else 1)"
