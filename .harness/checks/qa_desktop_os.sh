#!/usr/bin/env bash
set -euo pipefail
grep -q 'BOOT build_sha=' .harness/logs/app.log || { echo 'Missing BOOT build_sha in .harness/logs/app.log' >&2; exit 1; }
if grep -qiE 'FATAL|EXC_BAD_ACCESS|unhandled exception' .harness/logs/app.log; then echo 'Crash markers found in app.log' >&2; exit 1; fi
python3 .harness/checks/verify_helpers.py verify-test-matrix --project . --layer desktop_os
echo 'Desktop OS runtime log check passed'
