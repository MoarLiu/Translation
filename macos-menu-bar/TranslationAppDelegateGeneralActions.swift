import AppKit
import Foundation

extension AppDelegate {
    @objc func refreshStatusAction() {
        refreshStatus()
    }

    func showError(_ message: String) {
        TranslationNonBlockingAlert.present(
            messageText: TranslationL10n.text("Translation Error"),
            informativeText: message,
            tone: .warning
        )
    }

    @objc func quitAction() {
        NSApp.terminate(nil)
    }

    @objc func openTranslationWindowAction() {
        clipboardTranslation.showTranslationWindow(anchorWindow: nil)
        translationActivityStatus = .ready
        refreshStatus()
    }

    @objc func toggleClipboardTranslationAction(_ sender: NSMenuItem) {
        if clipboardTranslation.isClipboardEnabled {
            clipboardTranslation.stop()
        } else {
            clipboardTranslation.start()
        }
        rebuildTranslationMenu()
    }

    @objc func toggleSelectionTranslationAction(_ sender: NSMenuItem) {
        if clipboardTranslation.isSelectionEnabled {
            clipboardTranslation.stopSelectionPopup()
        } else {
            clipboardTranslation.startSelectionPopup()
        }
        rebuildTranslationMenu()
    }

    @objc func requestAccessibilityPermissionAction() {
        clipboardTranslation.requestAccessibilityPermission()
        rebuildTranslationMenu()
    }

    @objc func showTranslationAISettingsAction() {
        do {
            let snapshot = try translationAISettingsStore.snapshot()
            guard let input = TranslationAISettingsPanel.run(snapshot: snapshot) else {
                return
            }
            try translationAISettingsStore.save(input)
            rebuildTranslationMenu()
            statusItemText.title = Self.statusTitle("AI settings saved")
        } catch {
            showError(error.localizedDescription)
        }
    }

    @objc func testTranslationAIConnectionAction() {
        translationActivityStatus = .testingProvider
        statusItemText.title = Self.statusTitle("Testing AI provider...")
        Task {
            do {
                let summary = try await aiService.testConnection()
                await MainActor.run {
                    self.translationActivityStatus = .providerReady(summary)
                    self.statusItemText.title = Self.statusTitle("AI provider ready: %@", summary)
                    self.rebuildTranslationMenu()
                }
            } catch {
                await MainActor.run {
                    self.translationActivityStatus = .providerFailed
                    self.statusItemText.title = Self.statusTitle("AI provider failed")
                    self.showError(error.localizedDescription)
                }
            }
        }
    }

    @objc func translateClipboardAction() {
        clipboardTranslation.translateClipboardNow()
    }
}
