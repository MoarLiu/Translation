#!/usr/bin/env bash
set -euo pipefail

APP_NAME="Translation"
BUNDLE_ID="com.crazyjal.translation"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT_DIR/script/version.env"
source "$ROOT_DIR/script/common.sh"

CODE_SIGN_IDENTITY="${CODE_SIGN_IDENTITY:--}"
NOTARYTOOL_PROFILE="${NOTARYTOOL_PROFILE:-}"
RUN_TESTS="${RUN_TESTS:-1}"
ENTITLEMENTS_PATH="$ROOT_DIR/script/Translation.entitlements"

case "$RUN_TESTS" in
  0|1) ;;
  *) translation_error "RUN_TESTS must be 0 or 1" ;;
esac

require_packaging_tools

RELEASE_ARCH_ARRAY=()
for arch in $RELEASE_ARCHS; do
  case "$arch" in
    arm64|x86_64) ;;
    *) translation_error "unsupported release architecture '$arch'; expected arm64 and/or x86_64" ;;
  esac

  for existing_arch in "${RELEASE_ARCH_ARRAY[@]:-}"; do
    [[ "$existing_arch" != "$arch" ]] || translation_error "duplicate release architecture '$arch'"
  done
  RELEASE_ARCH_ARRAY+=("$arch")
done
[[ "${#RELEASE_ARCH_ARRAY[@]}" -gt 0 ]] || translation_error "RELEASE_ARCHS must contain at least one architecture"

ARTIFACT_ARCH_LABEL="${RELEASE_ARCH_ARRAY[0]}"
if [[ "${#RELEASE_ARCH_ARRAY[@]}" -eq 2 ]]; then
  ARTIFACT_ARCH_LABEL="universal"
fi

DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"
APP_BINARY="$APP_BUNDLE/Contents/MacOS/$APP_NAME"
DMG_ROOT="$DIST_DIR/dmg-root"
DMG_PATH="$DIST_DIR/$APP_NAME-$APP_VERSION-macos-$ARTIFACT_ARCH_LABEL.dmg"
CHECKSUM_PATH="$DMG_PATH.sha256"
SCRATCH_ROOT="$ROOT_DIR/.build/release-package"
STAGED_APP="$DIST_DIR/.$APP_NAME.app.stage.$$"
COMBINED_BINARY="$DIST_DIR/.$APP_NAME.combined.$$"
EXPECTED_HARDENED_RUNTIME=0
EXPECTED_NOTARIZED=0

cleanup() {
  rm -rf "$STAGED_APP" "$COMBINED_BINARY"
}
trap cleanup EXIT

if [[ "$RUN_TESTS" -eq 1 ]]; then
  "$ROOT_DIR/script/run-tests.sh"
fi

rm -rf "$SCRATCH_ROOT"
mkdir -p "$DIST_DIR"

RELEASE_BINARIES=()
RELEASE_OUTPUT_DIRS=()
for arch in "${RELEASE_ARCH_ARRAY[@]}"; do
  triple="${arch}-apple-macosx${MIN_SYSTEM_VERSION}"
  scratch_path="$SCRATCH_ROOT/$arch"

  echo "Building $APP_NAME release for $triple"
  if ! swift build \
    --scratch-path "$scratch_path" \
    --triple "$triple" \
    -c release \
    --product "$APP_NAME"; then
    developer_tools_hint
    translation_error "release build failed for $triple; select a full Xcode toolchain if the active Command Line Tools cannot cross-compile this architecture"
  fi

  build_output_dir="$(swift build \
    --scratch-path "$scratch_path" \
    --triple "$triple" \
    -c release \
    --show-bin-path)"
  build_binary="$build_output_dir/$APP_NAME"
  [[ -x "$build_binary" ]] || translation_error "release executable not found: $build_binary"
  assert_macos_minos "$build_binary" "$MIN_SYSTEM_VERSION"
  assert_binary_archs "$build_binary" "$arch"
  RELEASE_OUTPUT_DIRS+=("$build_output_dir")
  RELEASE_BINARIES+=("$build_binary")
done

stage_translation_app "${RELEASE_OUTPUT_DIRS[0]}" "${RELEASE_BINARIES[0]}" "$STAGED_APP"

if [[ "${#RELEASE_BINARIES[@]}" -eq 1 ]]; then
  /usr/bin/ditto --noextattr --noacl "${RELEASE_BINARIES[0]}" "$COMBINED_BINARY"
else
  xcrun lipo -create "${RELEASE_BINARIES[@]}" -output "$COMBINED_BINARY"
fi
/usr/bin/ditto --noextattr --noacl "$COMBINED_BINARY" "$STAGED_APP/Contents/MacOS/$APP_NAME"
chmod +x "$STAGED_APP/Contents/MacOS/$APP_NAME"
assert_macos_minos "$STAGED_APP/Contents/MacOS/$APP_NAME" "$MIN_SYSTEM_VERSION"
assert_binary_archs "$STAGED_APP/Contents/MacOS/$APP_NAME" "${RELEASE_ARCH_ARRAY[@]}"

while IFS= read -r -d '' nested_bundle; do
  if [[ "$CODE_SIGN_IDENTITY" == "-" ]]; then
    /usr/bin/codesign --force --sign - "$nested_bundle"
  else
    /usr/bin/codesign --force --timestamp --sign "$CODE_SIGN_IDENTITY" "$nested_bundle"
  fi
done < <(find "$STAGED_APP/Contents/Resources" -type d -name '*.bundle' -print0)

if [[ "$CODE_SIGN_IDENTITY" == "-" ]]; then
  /usr/bin/codesign --force --sign - "$STAGED_APP"
else
  [[ -f "$ENTITLEMENTS_PATH" ]] || translation_error "hardened-runtime entitlements not found: $ENTITLEMENTS_PATH"
  /usr/bin/plutil -lint "$ENTITLEMENTS_PATH" >/dev/null
  /usr/bin/codesign \
    --force \
    --options runtime \
    --timestamp \
    --entitlements "$ENTITLEMENTS_PATH" \
    --sign "$CODE_SIGN_IDENTITY" \
    "$STAGED_APP"
  EXPECTED_HARDENED_RUNTIME=1
fi
/usr/bin/codesign --verify --deep --strict --verbose=2 "$STAGED_APP"

# Replacing an app bundle on disk does not terminate any process. Packaging is
# deliberately side-effect free with respect to a running Translation copy.
rm -rf "$APP_BUNDLE"
mv "$STAGED_APP" "$APP_BUNDLE"

rm -rf "$DMG_ROOT" "$DMG_PATH" "$CHECKSUM_PATH"
mkdir -p "$DMG_ROOT"
/usr/bin/ditto --noextattr --noacl "$APP_BUNDLE" "$DMG_ROOT/$APP_NAME.app"
ln -s /Applications "$DMG_ROOT/Applications"
find "$DMG_ROOT" -name .DS_Store -delete

/usr/bin/hdiutil create \
  -volname "$APP_NAME $APP_VERSION" \
  -srcfolder "$DMG_ROOT" \
  -ov \
  -format UDZO \
  "$DMG_PATH" >/dev/null

if [[ "$CODE_SIGN_IDENTITY" != "-" ]]; then
  /usr/bin/codesign --force --timestamp --sign "$CODE_SIGN_IDENTITY" "$DMG_PATH"
  /usr/bin/codesign --verify --verbose=2 "$DMG_PATH"
fi

if [[ -n "$NOTARYTOOL_PROFILE" ]]; then
  [[ "$CODE_SIGN_IDENTITY" != "-" ]] || translation_error "notarization requires a Developer ID Application identity, not ad-hoc signing"
  xcrun --find notarytool >/dev/null 2>&1 || translation_error "xcrun could not locate notarytool"
  xcrun --find stapler >/dev/null 2>&1 || translation_error "xcrun could not locate stapler"

  xcrun notarytool submit \
    "$DMG_PATH" \
    --keychain-profile "$NOTARYTOOL_PROFILE" \
    --wait
  xcrun stapler staple "$DMG_PATH"
  xcrun stapler validate "$DMG_PATH"
  EXPECTED_NOTARIZED=1
fi

(
  cd "$DIST_DIR"
  /usr/bin/shasum -a 256 "$(basename "$DMG_PATH")"
) >"$CHECKSUM_PATH"

EXPECTED_ARCHS="$RELEASE_ARCHS" \
EXPECTED_HARDENED_RUNTIME="$EXPECTED_HARDENED_RUNTIME" \
EXPECTED_NOTARIZED="$EXPECTED_NOTARIZED" \
  "$ROOT_DIR/script/verify_dmg.sh" "$DMG_PATH"

echo "Created $DMG_PATH"
echo "Created $CHECKSUM_PATH"
