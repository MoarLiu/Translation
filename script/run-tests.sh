#!/usr/bin/env bash
set -euo pipefail

APP_NAME="Translation"
BUNDLE_ID="com.crazyjal.translation"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT_DIR/script/version.env"
source "$ROOT_DIR/script/common.sh"

require_swift_6_toolchain

SCRATCH_PATH="$ROOT_DIR/.build/tests/$SWIFTC_TARGET"
TARGET_ARCH="${SWIFTC_TARGET%%-*}"
FOUND_TEST_BINARY=0

if xcodebuild -version >/dev/null 2>&1; then
  # A complete Xcode toolchain owns Swift Testing's compile and runtime paths.
  # Injecting CLT compatibility paths here breaks runner images whose Xcode
  # does not ship a standalone lib_TestingInterop.dylib.
  TRANSLATION_SUPPRESS_PERSISTENCE_ALERTS=1 \
  swift test \
    --scratch-path "$SCRATCH_PATH" \
    --triple "$SWIFTC_TARGET"
else
  TESTING_FRAMEWORK_PARENT="$(find_testing_framework_parent || true)"
  TESTING_LIBRARY_PARENT="$(find_testing_library_parent || true)"
  TESTING_MACRO_PLUGIN_PARENT="$(find_testing_macro_plugin_parent || true)"
  [[ -n "$TESTING_FRAMEWORK_PARENT" ]] || translation_error "Testing.framework was not found in the selected Swift 6 toolchain"
  [[ -n "$TESTING_LIBRARY_PARENT" ]] || translation_error "lib_TestingInterop.dylib was not found in the selected Swift 6 toolchain"
  [[ -n "$TESTING_MACRO_PLUGIN_PARENT" ]] || translation_error "libTestingMacros.dylib was not found in the selected Swift 6 toolchain"

  TRANSLATION_SUPPRESS_PERSISTENCE_ALERTS=1 \
  DYLD_FRAMEWORK_PATH="$TESTING_FRAMEWORK_PARENT${DYLD_FRAMEWORK_PATH:+:$DYLD_FRAMEWORK_PATH}" \
  DYLD_LIBRARY_PATH="$TESTING_LIBRARY_PARENT${DYLD_LIBRARY_PATH:+:$DYLD_LIBRARY_PATH}" \
  swift test \
    --scratch-path "$SCRATCH_PATH" \
    --triple "$SWIFTC_TARGET" \
    -Xswiftc -F \
    -Xswiftc "$TESTING_FRAMEWORK_PARENT" \
    -Xswiftc -plugin-path \
    -Xswiftc "$TESTING_MACRO_PLUGIN_PARENT" \
    -Xlinker -rpath \
    -Xlinker "$TESTING_FRAMEWORK_PARENT" \
    -Xlinker -rpath \
    -Xlinker "$TESTING_LIBRARY_PARENT"
fi

# SwiftPM's bundle path includes the host/target triple and has changed across
# toolchain versions. Discover the actual generated xctest executable instead
# of assuming an arm64-only directory layout.
while IFS= read -r -d '' test_binary; do
  [[ -x "$test_binary" ]] || continue
  FOUND_TEST_BINARY=1
  assert_binary_archs "$test_binary" "$TARGET_ARCH"
done < <(find "$SCRATCH_PATH" -type f -path '*.xctest/Contents/MacOS/*' -print0)

[[ "$FOUND_TEST_BINARY" -eq 1 ]] || translation_error "SwiftPM test executable was not found under $SCRATCH_PATH"
