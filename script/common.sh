#!/usr/bin/env bash

# Shared build and release helpers. Callers are expected to enable
# `set -euo pipefail` and define the Translation metadata before sourcing.

translation_error() {
  echo "error: $*" >&2
  exit 1
}

require_command() {
  local command_name="$1"
  local install_hint="${2:-}"

  if ! command -v "$command_name" >/dev/null 2>&1; then
    if [[ -n "$install_hint" ]]; then
      translation_error "required command '$command_name' was not found. $install_hint"
    fi
    translation_error "required command '$command_name' was not found"
  fi
}

selected_developer_dir() {
  if [[ -n "${DEVELOPER_DIR:-}" ]]; then
    printf '%s\n' "$DEVELOPER_DIR"
    return
  fi

  /usr/bin/xcode-select -p 2>/dev/null || true
}

developer_tools_hint() {
  local developer_dir
  developer_dir="$(selected_developer_dir)"

  cat >&2 <<EOF
Selected developer directory: ${developer_dir:-<unavailable>}
Install/update Apple Command Line Tools, or use a full Xcode toolchain:
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
Then rerun this command. A full Xcode installation is recommended for
cross-architecture release builds.
EOF
}

require_swift_6_toolchain() {
  local swift_version_output
  local swift_major
  local tool

  require_command swift "Install Apple Command Line Tools or Xcode."
  require_command xcrun "Install Apple Command Line Tools or Xcode."

  if ! xcrun --find swiftc >/dev/null 2>&1; then
    developer_tools_hint
    translation_error "xcrun could not locate swiftc"
  fi

  swift_version_output="$(swift --version 2>&1)"
  swift_major="$(printf '%s\n' "$swift_version_output" | sed -nE 's/.*[Ss]wift version ([0-9]+)\..*/\1/p' | head -n 1)"
  if [[ -z "$swift_major" || "$swift_major" -lt 6 ]]; then
    printf '%s\n' "$swift_version_output" >&2
    developer_tools_hint
    translation_error "Swift 6 or newer is required by Package.swift"
  fi

  for tool in vtool lipo; do
    if ! xcrun --find "$tool" >/dev/null 2>&1; then
      developer_tools_hint
      translation_error "xcrun could not locate required tool '$tool'"
    fi
  done
}

require_bundle_tools() {
  require_swift_6_toolchain
  require_command ditto "Bundle staging must run on macOS."
  require_command plutil "Bundle staging must run on macOS."
}

require_packaging_tools() {
  require_bundle_tools

  require_command codesign "Install Apple Command Line Tools or Xcode."
  require_command hdiutil "DMG packaging must run on macOS."
  require_command plutil "Install Apple Command Line Tools or Xcode."
  require_command shasum "Install the system Perl utilities."
  require_command ditto "DMG packaging must run on macOS."
}

find_testing_framework_parent() {
  local developer_dir
  local toolchain_dir
  local candidate
  local framework_path

  developer_dir="$(selected_developer_dir)"
  toolchain_dir="$(xcrun --show-toolchain-path 2>/dev/null || true)"

  for candidate in \
    "$developer_dir/Library/Developer/Frameworks" \
    "$developer_dir/Platforms/MacOSX.platform/Developer/Library/Frameworks" \
    "$toolchain_dir/usr/lib/swift/macosx"; do
    if [[ -d "$candidate/Testing.framework" ]]; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done

  if [[ -n "$developer_dir" && -d "$developer_dir" ]]; then
    framework_path="$(find "$developer_dir" -type d -name Testing.framework -prune -print 2>/dev/null | head -n 1)"
    if [[ -n "$framework_path" ]]; then
      dirname "$framework_path"
      return 0
    fi
  fi

  return 1
}

find_testing_library_parent() {
  local developer_dir
  local toolchain_dir
  local candidate
  local library_path

  developer_dir="$(selected_developer_dir)"
  toolchain_dir="$(xcrun --show-toolchain-path 2>/dev/null || true)"

  for candidate in \
    "$developer_dir/Library/Developer/usr/lib" \
    "$developer_dir/Platforms/MacOSX.platform/Developer/usr/lib" \
    "$toolchain_dir/usr/lib/swift/macosx"; do
    if [[ -f "$candidate/lib_TestingInterop.dylib" ]]; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done

  if [[ -n "$developer_dir" && -d "$developer_dir" ]]; then
    library_path="$(find "$developer_dir" -type f -name lib_TestingInterop.dylib -print 2>/dev/null | head -n 1)"
    if [[ -n "$library_path" ]]; then
      dirname "$library_path"
      return 0
    fi
  fi

  return 1
}

find_testing_macro_plugin_parent() {
  local developer_dir
  local toolchain_dir
  local candidate
  local plugin_path

  developer_dir="$(selected_developer_dir)"
  toolchain_dir="$(xcrun --show-toolchain-path 2>/dev/null || true)"
  for candidate in \
    "$developer_dir/usr/lib/swift/host/plugins/testing" \
    "$developer_dir/usr/lib/swift/host/plugins" \
    "$toolchain_dir/usr/lib/swift/host/plugins/testing" \
    "$toolchain_dir/usr/lib/swift/host/plugins"; do
    if [[ -f "$candidate/libTestingMacros.dylib" ]]; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done

  for candidate in "$toolchain_dir" "$developer_dir"; do
    [[ -n "$candidate" && -d "$candidate" ]] || continue
    plugin_path="$(find "$candidate" -type f -name libTestingMacros.dylib -print 2>/dev/null | head -n 1)"
    if [[ -n "$plugin_path" ]]; then
      dirname "$plugin_path"
      return 0
    fi
  done

  return 1
}

assert_macos_minos() {
  local binary="$1"
  local expected_minos="$2"
  local minos_values
  local minos

  [[ -f "$binary" ]] || translation_error "Mach-O binary not found: $binary"
  minos_values="$(xcrun vtool -show-build "$binary" 2>/dev/null | awk '/^[[:space:]]*minos / { print $2 }' | sort -u)"
  [[ -n "$minos_values" ]] || translation_error "could not read Mach-O minimum OS version from $binary"

  while IFS= read -r minos; do
    if [[ "$minos" != "$expected_minos" ]]; then
      translation_error "$binary has Mach-O minos $minos; expected $expected_minos"
    fi
  done <<<"$minos_values"
}

assert_binary_archs() {
  local binary="$1"
  shift
  local expected_archs=("$@")
  local actual_archs
  local expected
  local actual
  local found

  [[ -f "$binary" ]] || translation_error "Mach-O binary not found: $binary"
  actual_archs="$(xcrun lipo -archs "$binary" 2>/dev/null)"
  [[ -n "$actual_archs" ]] || translation_error "could not read architectures from $binary"

  for expected in "${expected_archs[@]}"; do
    found=0
    for actual in $actual_archs; do
      if [[ "$actual" == "$expected" ]]; then
        found=1
        break
      fi
    done
    [[ "$found" -eq 1 ]] || translation_error "$binary architectures are '$actual_archs'; missing '$expected'"
  done

  for actual in $actual_archs; do
    found=0
    for expected in "${expected_archs[@]}"; do
      if [[ "$actual" == "$expected" ]]; then
        found=1
        break
      fi
    done
    [[ "$found" -eq 1 ]] || translation_error "$binary has unexpected architecture '$actual' (expected: ${expected_archs[*]})"
  done
}

stage_translation_app() {
  local build_output_dir="$1"
  local build_binary="$2"
  local app_bundle="$3"
  local app_contents="$app_bundle/Contents"
  local app_macos="$app_contents/MacOS"
  local app_resources="$app_contents/Resources"
  local app_binary="$app_macos/$APP_NAME"
  local info_plist="$app_contents/Info.plist"
  local locale

  [[ -x "$build_binary" ]] || translation_error "built executable not found: $build_binary"

  rm -rf "$app_bundle"
  mkdir -p "$app_macos" "$app_resources"
  /usr/bin/ditto --noextattr --noacl "$build_binary" "$app_binary"
  chmod +x "$app_binary"

  if [[ -f "$ROOT_DIR/assets/translation-icon.icns" ]]; then
    /usr/bin/ditto --noextattr --noacl "$ROOT_DIR/assets/translation-icon.icns" "$app_resources/AppIcon.icns"
  fi

  if [[ -f "$ROOT_DIR/assets/translation-menubar-template.png" ]]; then
    /usr/bin/ditto --noextattr --noacl "$ROOT_DIR/assets/translation-menubar-template.png" "$app_resources/TranslationMenuBarIcon.png"
  fi

  mkdir -p "$app_resources/en.lproj" "$app_resources/zh-Hans.lproj"
  cat >"$app_resources/en.lproj/InfoPlist.strings" <<'STRINGS'
"NSAppleEventsUsageDescription" = "Translation uses Apple Events to read the current browser selection for translation when Chrome is frontmost.";
STRINGS
  cat >"$app_resources/zh-Hans.lproj/InfoPlist.strings" <<'STRINGS'
"NSAppleEventsUsageDescription" = "当 Chrome 位于最前方时，Translation 会使用 Apple Events 读取当前浏览器选中文本以便翻译。";
STRINGS

  for locale in en zh-Hans; do
    [[ -f "$ROOT_DIR/macos-menu-bar/Resources/$locale.lproj/Localizable.strings" ]] \
      || translation_error "$locale Localizable.strings not found in source tree"
    /usr/bin/ditto --noextattr --noacl \
      "$ROOT_DIR/macos-menu-bar/Resources/$locale.lproj/Localizable.strings" \
      "$app_resources/$locale.lproj/Localizable.strings"
  done

  cat >"$info_plist" <<PLIST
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

  /usr/bin/plutil -lint "$info_plist" >/dev/null
  assert_macos_minos "$app_binary" "$MIN_SYSTEM_VERSION"
}

regex_escape_ere() {
  printf '%s' "$1" | sed 's/[][(){}.^$*+?|\\/]/\\&/g'
}

find_exact_executable_pids() {
  local executable="$1"
  local executable_pattern

  executable_pattern="$(regex_escape_ere "$executable")"
  /usr/bin/pgrep -f "^${executable_pattern}([[:space:]].*)?$" 2>/dev/null || true
}

stop_exact_executable() {
  local executable="$1"
  local pid
  local attempt
  local remaining

  while IFS= read -r pid; do
    [[ -n "$pid" ]] || continue
    /bin/kill -TERM "$pid" 2>/dev/null || true
  done < <(find_exact_executable_pids "$executable")

  for attempt in 1 2 3 4 5 6 7 8 9 10; do
    remaining="$(find_exact_executable_pids "$executable")"
    [[ -z "$remaining" ]] && return 0
    sleep 0.1
  done

  translation_error "the existing staged app did not exit cleanly: $executable"
}
