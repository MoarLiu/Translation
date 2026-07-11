#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-run}"
APP_NAME="Translation"
BUNDLE_ID="com.crazyjal.translation"

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT_DIR/script/version.env"
source "$ROOT_DIR/script/common.sh"

case "$MODE" in
  run|--debug|debug|--logs|logs|--telemetry|telemetry|--verify|verify)
    ;;
  *)
    echo "usage: $0 [run|--debug|--logs|--telemetry|--verify]" >&2
    exit 2
    ;;
esac

require_bundle_tools

DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"
APP_BINARY="$APP_BUNDLE/Contents/MacOS/$APP_NAME"
STAGED_APP="$DIST_DIR/.$APP_NAME.app.stage.$$"
SCRATCH_PATH="$ROOT_DIR/.build/development/$SWIFTC_TARGET"
TARGET_ARCH="${SWIFTC_TARGET%%-*}"

cleanup() {
  rm -rf "$STAGED_APP"
}
trap cleanup EXIT

# Finish the complete build and bundle staging before touching a running copy.
swift build \
  --scratch-path "$SCRATCH_PATH" \
  --triple "$SWIFTC_TARGET" \
  --product "$APP_NAME"
BUILD_OUTPUT_DIR="$(swift build \
  --scratch-path "$SCRATCH_PATH" \
  --triple "$SWIFTC_TARGET" \
  --show-bin-path)"
BUILD_BINARY="$BUILD_OUTPUT_DIR/$APP_NAME"

mkdir -p "$DIST_DIR"
stage_translation_app "$BUILD_OUTPUT_DIR" "$BUILD_BINARY" "$STAGED_APP"
assert_binary_archs "$STAGED_APP/Contents/MacOS/$APP_NAME" "$TARGET_ARCH"

# Only terminate the executable from this repository's staged bundle, never
# every process that happens to share the product name.
stop_exact_executable "$APP_BINARY"
rm -rf "$APP_BUNDLE"
mv "$STAGED_APP" "$APP_BUNDLE"

open_app() {
  /usr/bin/open -n "$APP_BUNDLE"
}

case "$MODE" in
  run)
    open_app
    ;;
  --debug|debug)
    lldb -- "$APP_BINARY"
    ;;
  --logs|logs)
    open_app
    /usr/bin/log stream --info --style compact --predicate "process == \"$APP_NAME\""
    ;;
  --telemetry|telemetry)
    open_app
    /usr/bin/log stream --info --style compact --predicate "subsystem == \"$BUNDLE_ID\""
    ;;
  --verify|verify)
    open_app
    sleep 1
    [[ -n "$(find_exact_executable_pids "$APP_BINARY")" ]] || translation_error "staged app did not launch: $APP_BUNDLE"
    ;;
esac
