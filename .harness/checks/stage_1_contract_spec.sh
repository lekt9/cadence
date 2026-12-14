#!/usr/bin/env bash
set -euo pipefail
python3 -c "import pathlib, sys; p = pathlib.Path('spec/index.md'); sys.exit(0 if p.exists() and len(p.read_text().strip()) > 100 else 1)"
python3 .harness/checks/verify_helpers.py verify-test-matrix --project . --spec-only
