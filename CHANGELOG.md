# Changelog

## Translation 1.1.1 (2026-09-22)

- Made selected-text reads cancellable and moved Chrome automation into a bounded background process, keeping AppKit state capture on the main thread.
- Fixed the floating Translate button so its first click works in the non-activating panel.
- Kept AI settings actions accessible when warnings or validation messages expand the form.
- Prevented copied translation results from triggering another clipboard popup.

## Translation 1.1.0 (2026-07-11)

- Stopped the manual translation window from reading or sending clipboard contents until the user explicitly requests translation.
- Bound provider credentials to provider origins with rollback-safe secret-reference updates while retaining the local JSON credential store.
- Prevented ambiguous network and response failures from replaying billable translation requests.
- Preserved source whitespace and rejected provider output when protected line-break markers are changed.
- Added request/response size limits, persistence corruption recovery, and visible local-HTTP warnings.
- Fixed stale translation results, selection-popup preference state, multi-display AX coordinates, dark-mode panels, window closing, and activity status reporting.
- Added history enable/disable, delete-one, and clear-all controls.
- Removed test-target framework and runtime paths tied to one Command Line Tools installation.
- Added Swift/tool capability checks with actionable `DEVELOPER_DIR` guidance.
- Made the default DMG a verified arm64 + x86_64 universal artifact targeting macOS 12.0.
- Added dynamic test-bundle discovery and architecture checks, with exact app minimum-OS validation on staged and mounted release binaries.
- Added checksum verification, read-only DMG mounting, bundle metadata checks, and strict code-signature verification to the release preflight.
- Added optional Developer ID signing, hardened runtime with the Apple Events automation entitlement, `notarytool` submission, stapling, and Gatekeeper validation.
- Added macOS CI for package/script validation and the complete ad-hoc universal release preflight.
- Made development relaunches target only this repository's staged executable and removed process termination from packaging.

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
