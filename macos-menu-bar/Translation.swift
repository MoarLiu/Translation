import AppKit
import Foundation

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private static let menuBarIconSize = NSSize(width: 28, height: 20)
    private static let menuBarIconItemLength: CGFloat = 34

    let translationAISettingsStore = TranslationAISettingsStore()
    lazy var aiService = TranslationAIService(
        providerResolver: { [weak self] in
            guard let self else {
                throw TranslationAIProviderError.unavailable
            }
            return try self.translationAISettingsStore.providerConfiguration()
        },
        providerDisplayNameResolver: { [weak self] in
            self?.translationAISettingsStore.displayName() ?? TranslationL10n.text("Translation AI")
        }
    )
    lazy var clipboardTranslation = ClipboardTranslationFeature(aiService: aiService)
    lazy var mainMenuCoordinator = TranslationMainMenuCoordinator(app: self)

    let statusItem = NSStatusBar.system.statusItem(withLength: AppDelegate.menuBarIconItemLength)
    let menu = NSMenu()
    let statusItemText = NSMenuItem(title: AppDelegate.statusTitle("Ready"), action: nil, keyEquivalent: "")
    let translationAIStatusItem = NSMenuItem(title: TranslationL10n.text("AI provider not configured"), action: nil, keyEquivalent: "")
    let translationAISettingsItem = NSMenuItem(title: TranslationL10n.text("AI Settings..."), action: #selector(showTranslationAISettingsAction), keyEquivalent: ",")
    let testTranslationAIConnectionItem = NSMenuItem(title: TranslationL10n.text("Test AI Connection"), action: #selector(testTranslationAIConnectionAction), keyEquivalent: "")
    let openTranslationWindowItem = NSMenuItem(title: TranslationL10n.text("Open Translation Window"), action: #selector(openTranslationWindowAction), keyEquivalent: "t")
    let translateClipboardItem = NSMenuItem(title: TranslationL10n.text("Translate Clipboard"), action: #selector(translateClipboardAction), keyEquivalent: "")
    let clipboardTranslationItem = NSMenuItem(title: TranslationL10n.text("Clipboard Translation Popup"), action: #selector(toggleClipboardTranslationAction(_:)), keyEquivalent: "")
    let selectionTranslationItem = NSMenuItem(title: TranslationL10n.text("Selected Text Translation Popup"), action: #selector(toggleSelectionTranslationAction(_:)), keyEquivalent: "")
    let accessibilityPermissionItem = NSMenuItem(title: TranslationL10n.text("Accessibility Permission"), action: #selector(requestAccessibilityPermissionAction), keyEquivalent: "")
    let versionItem = NSMenuItem(title: "Translation", action: nil, keyEquivalent: "")

    var lastMenuRefreshAt = Date.distantPast
    let menuRefreshInterval: TimeInterval = 0.75
    var translationActivityStatus: TranslationActivityStatus = .ready

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        clipboardTranslation.onTranslationStarted = { [weak self] in
            self?.translationActivityStatus = .translating
            self?.statusItemText.title = Self.statusTitle("Translating...")
        }
        clipboardTranslation.onTranslationCompleted = { [weak self] in
            self?.translationActivityStatus = .translated
            self?.statusItemText.title = Self.statusTitle("Translation ready")
        }
        clipboardTranslation.onTranslationFinished = { [weak self] in
            guard let self, self.translationActivityStatus == .translating else {
                return
            }
            self.translationActivityStatus = .ready
            self.refreshStatus()
        }

        if ClipboardTranslationFeature.savedClipboardEnabled {
            clipboardTranslation.start()
        }
        if ClipboardTranslationFeature.savedSelectionEnabled {
            clipboardTranslation.startSelectionPopup(requestPermission: false)
        }

        configureApplicationMenu()
        configureStatusItem()
        configureMenu()
        refreshStatus()
    }

    func applicationWillTerminate(_ notification: Notification) {
        clipboardTranslation.shutdown()
        clipboardTranslation.flushHistory()
    }

    private func configureApplicationMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(NSMenuItem(title: TranslationL10n.text("Close Window"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(NSMenuItem(title: TranslationL10n.text("Quit Translation"), action: #selector(quitAction), keyEquivalent: "q"))
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: TranslationL10n.text("Edit"))
        editMenu.addItem(NSMenuItem(title: TranslationL10n.text("Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        editMenu.addItem(NSMenuItem(title: TranslationL10n.text("Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        editMenu.addItem(NSMenuItem(title: TranslationL10n.text("Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        editMenu.addItem(NSMenuItem(title: TranslationL10n.text("Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        NSApp.mainMenu = mainMenu
    }

    private func configureStatusItem() {
        if let button = statusItem.button {
            button.image = Self.makeMenuBarIcon()
            button.imageScaling = .scaleProportionallyDown
            button.toolTip = TranslationL10n.text("Translation")
        }
        statusItem.menu = menu
    }

    static func versionTitle() -> String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.1.1"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        if let build, !build.isEmpty {
            return "Translation \(version) (\(build))"
        }
        return "Translation \(version)"
    }

    static func statusTitle(_ key: String, _ arguments: CVarArg...) -> String {
        let message = String(format: TranslationL10n.text(key), arguments: arguments)
        return TranslationL10n.format("Status: %@", message)
    }

    private static func makeMenuBarIcon() -> NSImage {
        for resource in ["TranslationMenuBarIcon"] {
            if let url = Bundle.main.url(forResource: resource, withExtension: "png"),
               let image = NSImage(contentsOf: url) {
                image.size = menuBarIconSize
                image.isTemplate = true
                image.accessibilityDescription = TranslationL10n.text("Translation")
                return image
            }
        }

        let image = NSImage(size: menuBarIconSize)
        image.lockFocus()

        NSColor.white.setStroke()
        let globe = NSBezierPath(ovalIn: NSRect(x: 5, y: 2, width: 18, height: 16))
        globe.lineWidth = 1.6
        globe.stroke()

        let meridian = NSBezierPath()
        meridian.move(to: NSPoint(x: 14, y: 2.5))
        meridian.curve(to: NSPoint(x: 14, y: 17.5), controlPoint1: NSPoint(x: 10.5, y: 6), controlPoint2: NSPoint(x: 10.5, y: 14))
        meridian.move(to: NSPoint(x: 14, y: 2.5))
        meridian.curve(to: NSPoint(x: 14, y: 17.5), controlPoint1: NSPoint(x: 17.5, y: 6), controlPoint2: NSPoint(x: 17.5, y: 14))
        meridian.lineWidth = 1.1
        meridian.stroke()

        let horizontal = NSBezierPath()
        horizontal.move(to: NSPoint(x: 6.8, y: 10))
        horizontal.line(to: NSPoint(x: 21.2, y: 10))
        horizontal.lineWidth = 1.1
        horizontal.stroke()

        image.unlockFocus()
        image.isTemplate = false
        image.size = menuBarIconSize
        image.accessibilityDescription = TranslationL10n.text("Translation")
        return image
    }
}

enum TranslationActivityStatus: Equatable {
    case ready
    case translating
    case translated
    case testingProvider
    case providerReady(String)
    case providerFailed
}
