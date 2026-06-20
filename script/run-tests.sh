#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT_DIR/script/version.env"
BUILD_DIR="$ROOT_DIR/.build/test-bin"
TEST_BUNDLE="$BUILD_DIR/arm64-apple-macosx/debug/TranslationPackageTests.xctest"
TEST_BINARY="$TEST_BUNDLE/Contents/MacOS/TranslationPackageTests"

assert_macos_minos() {
  local binary="$1"
  local minos

  minos="$(xcrun vtool -show-build "$binary" | awk '/minos/ { print $2; exit }')"
  if [[ "$minos" != "$MIN_SYSTEM_VERSION" ]]; then
    echo "error: $binary has Mach-O minos $minos; expected $MIN_SYSTEM_VERSION" >&2
    exit 1
  fi
}

mkdir -p "$BUILD_DIR"

swift test --build-path "$BUILD_DIR"

if [[ -x "$TEST_BINARY" ]]; then
  assert_macos_minos "$TEST_BINARY"
fi
