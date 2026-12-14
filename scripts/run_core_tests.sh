#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$ROOT_DIR/.build"
mkdir -p "$BUILD_DIR/module-cache" "$BUILD_DIR/tmp"

echo "[Cadence Core Tests] Compiling & running native Swift core invariant tests..."
TMPDIR="$BUILD_DIR/tmp" nice -n 10 swiftc -O \
  -swift-version 5 \
  -parse-as-library \
  -target arm64-apple-macosx14.0 \
  -module-cache-path "$ROOT_DIR/macos/.build/module-cache" \
  -framework AppKit \
  -framework CoreAudio \
  -framework ApplicationServices \
  -framework Carbon \
  "$ROOT_DIR/Sources/Cadence/Models.swift" \
  "$ROOT_DIR/Sources/Cadence/TextInserter.swift" \
  "$ROOT_DIR/Tests/CadenceTests/CadenceCoreTests.swift" \
  -o "$BUILD_DIR/CadenceCoreTests"

"$BUILD_DIR/CadenceCoreTests"

echo "[Cadence Core Tests] Running Python MLX daemon deterministic unit tests..."
cd "$ROOT_DIR/daemon"
HF_HOME="$HOME/Library/Application Support/Cadence/hf-cache" \
  .venv/bin/python -c "from tests.test_pipeline import run_unit_tests; run_unit_tests()"
echo "[Cadence Core Tests] ALL CORE TESTS PASSED."
