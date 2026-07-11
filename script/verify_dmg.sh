#!/usr/bin/env bash
set -euo pipefail

APP_NAME="Translation"
BUNDLE_ID="com.crazyjal.translation"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT_DIR/script/version.env"
source "$ROOT_DIR/script/common.sh"

DMG_PATH="${1:-$ROOT_DIR/dist/$APP_NAME-$APP_VERSION-macos-universal.dmg}"
CHECKSUM_PATH="$DMG_PATH.sha256"
EXPECTED_ARCHS="${EXPECTED_ARCHS:-arm64 x86_64}"
EXPECTED_HARDENED_RUNTIME="${EXPECTED_HARDENED_RUNTIME:-0}"
EXPECTED_NOTARIZED="${EXPECTED_NOTARIZED:-0}"

case "$EXPECTED_HARDENED_RUNTIME" in
  0|1) ;;
  *) translation_error "EXPECTED_HARDENED_RUNTIME must be 0 or 1" ;;
esac
case "$EXPECTED_NOTARIZED" in
  0|1) ;;
  *) translation_error "EXPECTED_NOTARIZED must be 0 or 1" ;;
esac

require_packaging_tools
[[ -f "$DMG_PATH" ]] || translation_error "DMG not found: $DMG_PATH"
[[ -f "$CHECKSUM_PATH" ]] || translation_error "checksum not found: $CHECKSUM_PATH"

/usr/bin/hdiutil verify "$DMG_PATH" >/dev/null

(
  cd "$(dirname "$DMG_PATH")"
  /usr/bin/shasum -a 256 -c "$(basename "$CHECKSUM_PATH")"
)

TMP_BASE="${TMPDIR:-/tmp}"
MOUNT_ROOT="$(mktemp -d "${TMP_BASE%/}/translation-dmg.XXXXXX")"
MOUNT_POINT="$MOUNT_ROOT/mount"
ATTACHED=0

cleanup() {
  if [[ "$ATTACHED" -eq 1 ]]; then
    /usr/bin/hdiutil detach "$MOUNT_POINT" >/dev/null 2>&1 || /usr/bin/hdiutil detach -force "$MOUNT_POINT" >/dev/null 2>&1 || true
  fi
  rm -rf "$MOUNT_ROOT"
}
trap cleanup EXIT

mkdir -p "$MOUNT_POINT"
MOUNT_POINT="$(cd "$MOUNT_POINT" && pwd -P)"
/usr/bin/hdiutil attach \
  -readonly \
  -nobrowse \
  -mountpoint "$MOUNT_POINT" \
  "$DMG_PATH" >/dev/null
ATTACHED=1

mount_line="$(/sbin/mount | awk -v marker=" on $MOUNT_POINT " 'index($0, marker) { print; exit }')"
[[ -n "$mount_line" ]] || translation_error "could not find mounted DMG at $MOUNT_POINT"
[[ "$mount_line" == *"read-only"* ]] || translation_error "DMG was not mounted read-only: $mount_line"

APP_BUNDLE="$MOUNT_POINT/$APP_NAME.app"
INFO_PLIST="$APP_BUNDLE/Contents/Info.plist"
APP_BINARY="$APP_BUNDLE/Contents/MacOS/$APP_NAME"
APP_RESOURCES="$APP_BUNDLE/Contents/Resources"
[[ -d "$APP_BUNDLE" ]] || translation_error "mounted DMG does not contain $APP_NAME.app"
[[ -L "$MOUNT_POINT/Applications" ]] || translation_error "mounted DMG does not contain the Applications symlink"
[[ "$(readlink "$MOUNT_POINT/Applications")" == "/Applications" ]] || translation_error "Applications symlink does not target /Applications"
[[ -f "$INFO_PLIST" ]] || translation_error "Info.plist not found in mounted app"
[[ -x "$APP_BINARY" ]] || translation_error "app executable not found in mounted app"
[[ -f "$APP_RESOURCES/AppIcon.icns" ]] || translation_error "app icon not found in mounted app"
[[ -f "$APP_RESOURCES/TranslationMenuBarIcon.png" ]] || translation_error "menu bar icon not found in mounted app"
if /usr/bin/strings "$APP_BINARY" | /usr/bin/grep -E '/Users/[^/[:space:]]+' >/dev/null; then
  translation_error "mounted app binary contains a local /Users build path"
fi
unexpected_state_file="$(find "$APP_BUNDLE" \
  \( -name .codex -o -name .claude -o -name auth.json -o -name config.toml \
     -o -name ai-credentials.json -o -name translation_history.json \) \
  -print -quit)"
[[ -z "$unexpected_state_file" ]] || translation_error "mounted app contains local state: $unexpected_state_file"
for locale in en zh-Hans; do
  localization="$APP_RESOURCES/$locale.lproj/Localizable.strings"
  [[ -f "$localization" ]] || translation_error "$locale localization not found in mounted app"
  /usr/bin/plutil -lint "$localization" >/dev/null
done

plist_value() {
  /usr/bin/plutil -extract "$1" raw -o - "$INFO_PLIST"
}

[[ "$(plist_value CFBundleIdentifier)" == "$BUNDLE_ID" ]] || translation_error "unexpected CFBundleIdentifier"
[[ "$(plist_value CFBundleExecutable)" == "$APP_NAME" ]] || translation_error "unexpected CFBundleExecutable"
[[ "$(plist_value CFBundleShortVersionString)" == "$APP_VERSION" ]] || translation_error "unexpected CFBundleShortVersionString"
[[ "$(plist_value CFBundleVersion)" == "$APP_BUILD" ]] || translation_error "unexpected CFBundleVersion"
[[ "$(plist_value LSMinimumSystemVersion)" == "$MIN_SYSTEM_VERSION" ]] || translation_error "unexpected LSMinimumSystemVersion"

EXPECTED_ARCH_ARRAY=()
for arch in $EXPECTED_ARCHS; do
  EXPECTED_ARCH_ARRAY+=("$arch")
done
[[ "${#EXPECTED_ARCH_ARRAY[@]}" -gt 0 ]] || translation_error "EXPECTED_ARCHS must not be empty"
assert_binary_archs "$APP_BINARY" "${EXPECTED_ARCH_ARRAY[@]}"
assert_macos_minos "$APP_BINARY" "$MIN_SYSTEM_VERSION"
/usr/bin/codesign --verify --deep --strict --verbose=2 "$APP_BUNDLE"

if [[ "$EXPECTED_HARDENED_RUNTIME" -eq 1 ]]; then
  signing_details="$(/usr/bin/codesign -dvvv "$APP_BUNDLE" 2>&1)"
  [[ "$signing_details" == *"runtime"* ]] || translation_error "Developer ID build is missing the hardened runtime flag"

  entitlement_dump="$MOUNT_ROOT/entitlements.plist"
  /usr/bin/codesign -d --entitlements :- "$APP_BUNDLE" >"$entitlement_dump" 2>/dev/null
  /usr/bin/plutil -lint "$entitlement_dump" >/dev/null
  grep -A1 -F '<key>com.apple.security.automation.apple-events</key>' "$entitlement_dump" | grep -F '<true/>' >/dev/null \
    || translation_error "hardened app is missing the Apple Events automation entitlement"
  /usr/bin/codesign --verify --verbose=2 "$DMG_PATH"
fi

if [[ "$EXPECTED_NOTARIZED" -eq 1 ]]; then
  xcrun stapler validate "$DMG_PATH"
  /usr/sbin/spctl -a -vv -t open --context context:primary-signature "$DMG_PATH"
fi

echo "Verified read-only DMG: $DMG_PATH"
