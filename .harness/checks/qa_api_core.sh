#!/usr/bin/env bash
set -euo pipefail
if [ ! -f Package.swift ]; then echo 'Package.swift missing' >&2; exit 1; fi
bash scripts/run_core_tests.sh
python3 .harness/checks/verify_helpers.py verify-test-matrix --project . --layer api_core
