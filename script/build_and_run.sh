#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-run}"
APP_NAME="Translation"
BUNDLE_ID="com.crazyjal.translation"
APP_VERSION="1.0.0"
APP_BUILD="${APP_BUILD:-1}"

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT_DIR/script/version.env"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"
APP_CONTENTS="$APP_BUNDLE/Contents"
APP_MACOS="$APP_CONTENTS/MacOS"
APP_RESOURCES="$APP_CONTENTS/Resources"
APP_BINARY="$APP_MACOS/$APP_NAME"
INFO_PLIST="$APP_CONTENTS/Info.plist"

assert_macos_minos() {
  local binary="$1"
  local minos

  minos="$(xcrun vtool -show-build "$binary" | awk '/minos/ { print $2; exit }')"
  if [[ "$minos" != "$MIN_SYSTEM_VERSION" ]]; then
    echo "error: $binary has Mach-O minos $minos; expected $MIN_SYSTEM_VERSION" >&2
    exit 1
  fi
}

pkill -x "$APP_NAME" >/dev/null 2>&1 || true

swift build --product "$APP_NAME"
BUILD_OUTPUT_DIR="$(swift build --show-bin-path)"
BUILD_BINARY="$BUILD_OUTPUT_DIR/$APP_NAME"

rm -rf "$APP_BUNDLE"
mkdir -p "$APP_MACOS" "$APP_RESOURCES"
cp "$BUILD_BINARY" "$APP_BINARY"
chmod +x "$APP_BINARY"

if [[ -f "$ROOT_DIR/assets/translation-icon.icns" ]]; then
  /usr/bin/ditto --noextattr --noacl "$ROOT_DIR/assets/translation-icon.icns" "$APP_RESOURCES/AppIcon.icns"
fi

if [[ -f "$ROOT_DIR/assets/translation-menubar-template.png" ]]; then
  /usr/bin/ditto --noextattr --noacl "$ROOT_DIR/assets/translation-menubar-template.png" "$APP_RESOURCES/TranslationMenuBarIcon.png"
fi

mkdir -p "$APP_RESOURCES/en.lproj" "$APP_RESOURCES/zh-Hans.lproj"
cat >"$APP_RESOURCES/en.lproj/InfoPlist.strings" <<'STRINGS'
"NSAppleEventsUsageDescription" = "Translation uses Apple Events to read the current browser selection for translation when Chrome is frontmost.";
STRINGS
cat >"$APP_RESOURCES/zh-Hans.lproj/InfoPlist.strings" <<'STRINGS'
"NSAppleEventsUsageDescription" = "当 Chrome 位于最前方时，Translation 会使用 Apple Events 读取当前浏览器选中文本以便翻译。";
STRINGS

while IFS= read -r -d '' resource_bundle; do
  bundle_name="$(basename "$resource_bundle")"
  /usr/bin/ditto --noextattr --noacl "$resource_bundle" "$APP_RESOURCES/$bundle_name"
done < <(find "$BUILD_OUTPUT_DIR" -maxdepth 1 -type d -name '*.bundle' -print0)

cat >"$INFO_PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDisplayName</key>
  <string>$APP_NAME</string>
  <key>CFBundleExecutable</key>
  <string>$APP_NAME</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleIdentifier</key>
  <string>$BUNDLE_ID</string>
  <key>CFBundleName</key>
  <string>$APP_NAME</string>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleLocalizations</key>
  <array>
    <string>en</string>
    <string>zh-Hans</string>
  </array>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>$APP_VERSION</string>
  <key>CFBundleVersion</key>
  <string>$APP_BUILD</string>
  <key>LSMinimumSystemVersion</key>
  <string>$MIN_SYSTEM_VERSION</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSAppleEventsUsageDescription</key>
  <string>Translation uses Apple Events to read the current browser selection for translation when Chrome is frontmost.</string>
  <key>NSPrincipalClass</key>
  <string>NSApplication</string>
</dict>
</plist>
PLIST

/usr/bin/plutil -lint "$INFO_PLIST" >/dev/null
assert_macos_minos "$APP_BINARY"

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
    pgrep -x "$APP_NAME" >/dev/null
    ;;
  *)
    echo "usage: $0 [run|--debug|--logs|--telemetry|--verify]" >&2
    exit 2
    ;;
esac
