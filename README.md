# Translation

Translation is an independent macOS menu bar app for AI translation. This repository is scoped to translation only: provider settings, clipboard translation, selected-text translation, a manual translation window, and local translation history.

## Features

- AI translation between Chinese and English/Simplified Chinese.
- OpenAI-compatible provider settings.
- Clipboard translation popup.
- Selected text translation popup with macOS Accessibility permission.
- Manual translation window from the menu bar.
- Local translation history.

## Data

Translation stores its local data here:

```text
~/Library/Application Support/Translation
```

The provider settings are stored in `ai-settings.json`. API keys are intentionally stored in the plaintext local JSON file `ai-credentials.json`, and the settings file only keeps a local reference. Translation applies owner-only (`0600`) permissions on a best-effort basis; this design does not use Keychain.

## Build

Requirements:

- A macOS build host with Swift 6 or newer.
- Apple developer command-line capabilities including `swift`, `xcrun`, `vtool`, `lipo`, `codesign`, `hdiutil`, `plutil`, and `ditto`.
- A full Xcode installation is recommended for universal releases. Capability-complete Command Line Tools may build the project, but some versions cannot cross-compile the non-host architecture.

The scripts respect `DEVELOPER_DIR`. To select a full Xcode toolchain for one shell without changing the system-wide selection:

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
swift --version
```

The package requires Swift 6 to parse its manifest but keeps the application and test targets in Swift 5 language mode. A normal development build targets the host architecture and macOS 12.0:

```bash
swift build --product Translation
```

## Test

```bash
swift test
./script/run-tests.sh
```

`run-tests.sh` discovers the generated `.xctest` bundle dynamically and verifies its architecture; it does not assume an arm64 build path. The test host's minimum OS is owned by the selected Swift Testing runtime and can be newer than the app target, so the app's macOS 12.0 minimum is verified on the staged release binary and mounted DMG instead.

## Run

```bash
./script/build_and_run.sh
```

The run script validates its mode before building, completes a new staged bundle, and only then stops the executable at this repository's exact `dist/Translation.app` path. It does not terminate unrelated processes named `Translation`.

Available modes are `run`, `--debug`, `--logs`, `--telemetry`, and `--verify`. Override the development triple when needed:

```bash
SWIFTC_TARGET=x86_64-apple-macosx12.0 ./script/build_and_run.sh --verify
```

## Release

```bash
./script/release_preflight.sh
```

The release preflight runs the tests, builds both `arm64-apple-macosx12.0` and `x86_64-apple-macosx12.0` release binaries, combines them with `lipo`, and creates:

```text
dist/Translation-1.1.0-macos-universal.dmg
dist/Translation-1.1.0-macos-universal.dmg.sha256
```

It then verifies the checksum, mounts the DMG read-only, and checks the app's version, build number, bundle identifier, minimum OS, exact architectures, and code signature. Packaging never stops a running app. `./script/package_dmg.sh` runs the same package checks and includes tests by default; `./script/verify_dmg.sh <path-to-dmg>` can revalidate an existing artifact.

`RELEASE_ARCHS=arm64` or `RELEASE_ARCHS=x86_64` may be used for an explicitly architecture-specific local artifact. The supported release default is universal.

### Signing and notarization

The default package uses an ad-hoc signature (`CODE_SIGN_IDENTITY=-`). It is suitable for local verification but is not notarized and is not a trusted public distribution artifact.

For public distribution, first store notary credentials and then provide a Developer ID Application identity plus the keychain profile:

```bash
xcrun notarytool store-credentials translation-notary \
  --apple-id "you@example.com" \
  --team-id "TEAMID" \
  --password "app-specific-password"

CODE_SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" \
NOTARYTOOL_PROFILE="translation-notary" \
./script/release_preflight.sh
```

Developer ID builds enable the hardened runtime and sign in `script/Translation.entitlements`, including `com.apple.security.automation.apple-events` so the existing Chrome Apple Events selection flow remains available. The script submits with `notarytool`, waits for success, staples and validates the ticket, and performs a Gatekeeper check. Supplying only `CODE_SIGN_IDENTITY` creates a hardened Developer ID-signed but non-notarized artifact.

GitHub Actions runs the complete universal preflight with ad-hoc signing. CI intentionally cannot notarize without repository signing secrets.

## Version

Current version: `1.1.0`.
