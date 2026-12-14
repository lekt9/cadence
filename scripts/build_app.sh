#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
SRC_DIR="$ROOT_DIR/Sources/Cadence"
BUILD_DIR="$ROOT_DIR/.build"
DIST_DIR="$ROOT_DIR/.build/dist"
APP_BUNDLE="$DIST_DIR/Cadence.app"
BUILD_SHA="${HARNESS_BUILD_SHA:-dev-local}"

mkdir -p "$BUILD_DIR/release" "$BUILD_DIR/module-cache" "$BUILD_DIR/tmp"
export TMPDIR="$BUILD_DIR/tmp"
BIN_PATH="$BUILD_DIR/release/Cadence"

echo "==> Building Cadence native Swift binary (build_sha=$BUILD_SHA)..."
nice -n 10 swiftc -O -swift-version 5 -parse-as-library \
  -module-cache-path "$ROOT_DIR/macos/.build/module-cache" \
  -target arm64-apple-macosx14.0 \
  -framework AppKit \
  -framework SwiftUI \
  -framework AVFoundation \
  -framework CoreAudio \
  -framework AudioToolbox \
  -framework ApplicationServices \
  -framework Carbon \
  -framework Combine \
  "$SRC_DIR"/*.swift \
  -o "$BIN_PATH"

rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"
cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/Cadence"

cat > "$APP_BUNDLE/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>Cadence</string>
    <key>CFBundleExecutable</key>
    <string>Cadence</string>
    <key>CFBundleIdentifier</key>
    <string>ai.cadence.desktop</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Cadence</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>HarnessBuildSHA</key>
    <string>${BUILD_SHA}</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSMicrophoneUsageDescription</key>
    <string>Cadence listens locally on your Mac to turn your speech into written text.</string>
</dict>
</plist>
EOF

ENTITLEMENTS="$SRC_DIR/Cadence.entitlements"
SIGN_ID="${CADENCE_SIGN_IDENTITY:-}"
if [ -z "$SIGN_ID" ]; then
  SIGN_ID="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Developer ID Application|Apple Development/ {print $2; exit}')"
fi

if [ -n "$SIGN_ID" ]; then
  echo "==> Signing with identity: $SIGN_ID (Hardened Runtime + audio-input entitlement)"
  if ! codesign --force --deep --options runtime --timestamp=none --entitlements "$ENTITLEMENTS" --sign "$SIGN_ID" "$APP_BUNDLE"; then
    echo "==> Warning: Developer identity signing failed; falling back to ad-hoc with entitlements"
    codesign --force --deep --entitlements "$ENTITLEMENTS" --sign - "$APP_BUNDLE"
  fi
else
  echo "==> Signing ad-hoc with audio-input entitlement"
  codesign --force --deep --entitlements "$ENTITLEMENTS" --sign - "$APP_BUNDLE"
fi

echo "==> Built native app bundle: $APP_BUNDLE (build_sha=$BUILD_SHA)"
ls -lh "$APP_BUNDLE/Contents/MacOS/Cadence"
