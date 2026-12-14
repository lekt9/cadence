#!/usr/bin/env bash
# Cadence one-line installer for Apple Silicon Macs (macOS 14+)
# Usage: curl -fsSL https://raw.githubusercontent.com/lekt9/cadence/main/scripts/install.sh | bash
set -euo pipefail

REPO="${CADENCE_REPO:-lekt9/cadence}"
VERSION="${CADENCE_VERSION:-v1.0.0}"
ASSET="Cadence-1.0.0-arm64.zip"
INSTALL_DIR="${CADENCE_INSTALL_DIR:-$HOME/Applications}"
APP_DEST="${INSTALL_DIR}/Cadence.app"

if [ "$(uname -s)" != "Darwin" ] || [ "$(uname -m)" != "arm64" ]; then
  echo "Cadence requires macOS on Apple Silicon (arm64)." >&2
  exit 1
fi

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

BASE_URL="https://github.com/${REPO}/releases/download/${VERSION}"
echo "[Cadence] Downloading ${ASSET} (${VERSION})..."
curl -fL --progress-bar "${BASE_URL}/${ASSET}" -o "${TMP_DIR}/${ASSET}"

if curl -fsSL "${BASE_URL}/${ASSET}.sha256" -o "${TMP_DIR}/${ASSET}.sha256"; then
  echo "[Cadence] Verifying SHA-256 checksum..."
  (cd "${TMP_DIR}" && shasum -a 256 -c "${ASSET}.sha256")
fi

echo "[Cadence] Installing to ${APP_DEST}..."
mkdir -p "${INSTALL_DIR}"
ditto -xk "${TMP_DIR}/${ASSET}" "${TMP_DIR}/extracted"
rm -rf "${APP_DEST}"
cp -R "${TMP_DIR}/extracted/Cadence.app" "${APP_DEST}"

/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "${APP_DEST}" || true
codesign --verify --deep --strict "${APP_DEST}"

echo "[Cadence] Launching Cadence via LaunchServices..."
open -a "${APP_DEST}"

echo ""
echo "Installed Cadence to ${APP_DEST}."
echo "Hold Right Option in any app to dictate. Grant Microphone & Accessibility access when prompted."
echo "Local MLX daemon setup (optional if running daemon from source): cd daemon && uv sync && uv run python -m cadence_daemon.server"
