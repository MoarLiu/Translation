# Changelog

## Translation 1.0.0 (2026-06-20)

- Added English and Simplified Chinese localization resources for the macOS app UI.
- Replaced the app icon and menu bar template icon with Translation-specific artwork.
- Added a reproducible DMG packaging script for local release builds.
- Preserved macOS 12.0 as the minimum supported version.
- Kept private provider settings, credentials, and translation history outside the app bundle and release artifact.

## Translation 0.1.0 (2026-06-20)

- Split AI translation from Companion into an independent macOS menu bar app.
- Kept only translation-related menu bar options: provider settings, provider test, translation window, clipboard translation, selected text translation, accessibility permission, and quit.
- Removed non-translation product surfaces, background services, packaging flows, and documentation.
- Moved local data storage to `~/Library/Application Support/Translation`.
