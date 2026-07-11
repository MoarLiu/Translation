import AppKit
import Foundation

final class TranslationMainMenuCoordinator {
    unowned let app: AppDelegate

    init(app: AppDelegate) {
        self.app = app
    }

    func configureMenu() {
        app.menu.delegate = app
        app.menu.removeAllItems()

        app.versionItem.title = AppDelegate.versionTitle()
        app.versionItem.isEnabled = false
        app.menu.addItem(app.versionItem)

        app.statusItemText.isEnabled = false
        app.menu.addItem(app.statusItemText)

        rebuildTranslationMenu()

        app.menu.addItem(NSMenuItem.separator())
        let quit = NSMenuItem(
            title: TranslationL10n.text("Quit Translation"),
            action: #selector(AppDelegate.quitAction),
            keyEquivalent: "q"
        )
        quit.target = app
        app.menu.addItem(quit)
    }

    func menuWillOpen(_ menu: NSMenu) {
        guard menu === app.menu else {
            return
        }

        let now = Date()
        guard now.timeIntervalSince(app.lastMenuRefreshAt) >= app.menuRefreshInterval else {
            refreshStatus()
            return
        }
        app.lastMenuRefreshAt = now
        configureMenu()
        refreshStatus()
    }

    func refreshStatus() {
        switch app.translationActivityStatus {
        case .ready:
            app.statusItemText.title = AppDelegate.statusTitle("Ready")
        case .translating:
            app.statusItemText.title = AppDelegate.statusTitle("Translating...")
        case .translated:
            app.statusItemText.title = AppDelegate.statusTitle("Translation ready")
        case .testingProvider:
            app.statusItemText.title = AppDelegate.statusTitle("Testing AI provider...")
        case .providerReady(let summary):
            app.statusItemText.title = AppDelegate.statusTitle("AI provider ready: %@", summary)
        case .providerFailed:
            app.statusItemText.title = AppDelegate.statusTitle("AI provider failed")
        }
        app.statusItem.button?.toolTip = TranslationL10n.text("Translation")
    }

    func rebuildTranslationMenu() {
        app.clipboardTranslation.refreshSelectionPopupState()

        app.translationAIStatusItem.title = (try? app.translationAISettingsStore.snapshot().menuSummary)
            ?? TranslationL10n.text("AI provider not configured")
        app.translationAIStatusItem.isEnabled = false
        app.menu.addItem(NSMenuItem.separator())
        app.menu.addItem(app.translationAIStatusItem)

        for item in [
            app.translationAISettingsItem,
            app.testTranslationAIConnectionItem,
            app.openTranslationWindowItem,
            app.translateClipboardItem
        ] {
            item.target = app
            app.menu.addItem(item)
        }

        app.menu.addItem(NSMenuItem.separator())

        app.clipboardTranslationItem.target = app
        app.clipboardTranslationItem.title = TranslationL10n.text("Clipboard Translation Popup")
        app.clipboardTranslationItem.state = app.clipboardTranslation.isClipboardEnabled ? .on : .off
        app.menu.addItem(app.clipboardTranslationItem)

        app.selectionTranslationItem.target = app
        app.selectionTranslationItem.state = app.clipboardTranslation.isSelectionEnabled ? .on : .off
        app.selectionTranslationItem.title = app.clipboardTranslation.accessibilityPermissionGranted
            ? TranslationL10n.text("Selected Text Translation Popup")
            : TranslationL10n.text("Selected Text Translation Popup (Needs Permission)")
        app.menu.addItem(app.selectionTranslationItem)

        app.accessibilityPermissionItem.target = app
        app.accessibilityPermissionItem.title = app.clipboardTranslation.accessibilityPermissionGranted
            ? TranslationL10n.text("Accessibility Permission: Granted")
            : TranslationL10n.text("Grant Accessibility Permission")
        app.accessibilityPermissionItem.isEnabled = !app.clipboardTranslation.accessibilityPermissionGranted
        app.menu.addItem(app.accessibilityPermissionItem)
    }
}
