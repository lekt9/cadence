#!/usr/bin/env bash
set -euo pipefail
python3 - <<'PY'
import json, pathlib, re, sys
msg_path = pathlib.Path('.harness/artifacts/messaging.json')
md_path = pathlib.Path('.harness/outputs/messaging.md')
if not msg_path.exists() or not md_path.exists():
    print('Missing .harness/artifacts/messaging.json or .harness/outputs/messaging.md', file=sys.stderr)
    sys.exit(1)
data = json.loads(msg_path.read_text(encoding='utf-8'))
req = ['product_name', 'one_liner', 'headline', 'benefits', 'x_launch_post', 'video_script']
missing = [k for k in req if not data.get(k)]
if missing:
    print(f'Missing messaging fields: {missing}', file=sys.stderr)
    sys.exit(1)
if not isinstance(data['benefits'], list) or len(data['benefits']) < 3:
    print('benefits must be a list of at least 3 concrete items', file=sys.stderr)
    sys.exit(1)
blob = json.dumps(data).lower()
banned = ['revolutionary', 'game-changer', 'seamless', 'supercharge', 'delve', 'empower', 'next-gen', 'cutting-edge']
hits = [w for w in banned if re.search(r'\b' + re.escape(w) + r'\b', blob)]
if hits:
    print(f'AI slop buzzwords found in messaging: {hits}', file=sys.stderr)
    sys.exit(1)
print('Stage 6 Messaging gate passed')
PY
