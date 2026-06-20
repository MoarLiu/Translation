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

The provider settings are stored in `ai-settings.json`. API keys are stored in `ai-credentials.json`, and the settings file only keeps a local reference.

## Build

```bash
swift build --product Translation
```

## Test

```bash
swift test
./script/run-tests.sh
```

## Run

```bash
./script/build_and_run.sh
```

The run script builds the SwiftPM app, stages `dist/Translation.app`, and launches it as a normal macOS app bundle.

## Release

```bash
./script/package_dmg.sh
```

The release package is written to `dist/Translation-1.0.0.dmg` with a matching SHA-256 checksum file.

## Version

Current version: `1.0.0`.
