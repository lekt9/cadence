#!/usr/bin/env bash
set -euo pipefail
python3 "/Users/lewistham/.manus/skills/product-builder-harness/scripts/complexity_audit.py" --path Sources --threshold 85
python3 .harness/checks/verify_helpers.py audit-outputs --project . --require-screenshots
python3 .harness/checks/verify_helpers.py verify-test-matrix --project . --layer ui_parity
