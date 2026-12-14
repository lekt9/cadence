#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_BUNDLE="$ROOT_DIR/dist/Cadence.app"

if [[ ! -d "$APP_BUNDLE" ]]; then
  "$ROOT_DIR/scripts/build_app.sh"
fi

echo "==> Launching Cadence.app..."
open "$APP_BUNDLE" --args --open-dashboard
echo "Cadence is running in your menu bar (local MLX daemon on http://127.0.0.1:18421)."
