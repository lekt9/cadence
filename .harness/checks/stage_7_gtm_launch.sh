#!/usr/bin/env bash
set -euo pipefail
python3 .harness/checks/verify_helpers.py audit-outputs --project . --require-screenshots --require-video
python3 - <<'PY'
import json, pathlib, sys
p = pathlib.Path('.harness/artifacts/gtm_package.json')
if not p.exists():
    print('Missing .harness/artifacts/gtm_package.json', file=sys.stderr)
    sys.exit(1)
g = json.loads(p.read_text(encoding='utf-8'))
vid = pathlib.Path(g.get('launch_video', ''))
if not vid.exists() or vid.stat().st_size == 0:
    print(f'Launch video missing or empty: {vid}', file=sys.stderr)
    sys.exit(1)
if not g.get('access_url') or not g.get('x_post_draft'):
    print('gtm_package.json must include access_url and x_post_draft', file=sys.stderr)
    sys.exit(1)
if g.get('publish_status') not in ('READY_FOR_USER_APPROVAL', 'PUBLISHED'):
    print('publish_status must be READY_FOR_USER_APPROVAL or PUBLISHED', file=sys.stderr)
    sys.exit(1)
print('Stage 7 GTM Launch gate passed')
PY
