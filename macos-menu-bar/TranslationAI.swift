import AppKit
import Combine
import Foundation
import SwiftUI

final class ClipboardTranslationFeature {
    static var savedClipboardEnabled: Bool {
        UserDefaults.standard.object(forKey: clipboardDefaultsKey) as? Bool ?? false
    }

    static var savedSelectionEnabled: Bool {
        UserDefaults.standard.object(forKey: selectionDefaultsKey) as? Bool ?? false
    }

    var onTranslationStarted: (() -> Void)?
    var onTranslationCompleted: (() -> Void)?
    var onTranslationFinished: (() -> Void)?

    private static let clipboardDefaultsKey = "Translation.ClipboardPopupEnabled"
    private static let selectionDefaultsKey = "Translation.SelectionPopupEnabled"

    private let aiService: TranslationAIService
    private let selectionMonitor = TranslationSelectionMonitor()
    private lazy var translationWindowController = TranslationWindowController(aiService: aiService)
    private var clipboardTimer: Timer?
    private var lastPasteboardChangeCount = NSPasteboard.general.changeCount
    private var floatingButton: TranslationFloatingButtonController?

    init(aiService: TranslationAIService) {
        self.aiService = aiService
        selectionMonitor.onSelectionChanged = { [weak self] snapshot in
            guard let snapshot else {
                self?.floatingButton?.close()
                return
            }
            self?.showTranslateButton(text: snapshot.text, anchor: snapshot.anchor, source: .selection)
        }
        selectionMonitor.shouldIgnoreMouseDown = { [weak self] location in
            self?.floatingButton?.containsScreenPoint(location) ?? false
        }
    }

    var isClipboardEnabled: Bool {
        clipboardTimer != nil
    }

    var isSelectionEnabled: Bool {
        selectionMonitor.isRunning
    }

    var accessibilityPermissionGranted: Bool {
        TranslationAccessibilityPermission.isTrusted
    }

    func start() {
        UserDefaults.standard.set(true, forKey: Self.clipboardDefaultsKey)
        guard clipboardTimer == nil else {
            return
        }
        lastPasteboardChangeCount = NSPasteboard.general.changeCount
        clipboardTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.checkClipboard()
        }
    }

    func stop() {
        UserDefaults.standard.set(false, forKey: Self.clipboardDefaultsKey)
        clipboardTimer?.invalidate()
        clipboardTimer = nil
        floatingButton?.close()
    }

    func startSelectionPopup(requestPermission: Bool = true) {
        UserDefaults.standard.set(true, forKey: Self.selectionDefaultsKey)
        if !TranslationAccessibilityPermission.isTrusted {
            if requestPermission {
                TranslationAccessibilityPermission.request()
            }
            return
        }
        selectionMonitor.start()
    }

    func stopSelectionPopup() {
        UserDefaults.standard.set(false, forKey: Self.selectionDefaultsKey)
        selectionMonitor.stop()
        floatingButton?.close()
    }

    func refreshSelectionPopupState() {
        guard Self.savedSelectionEnabled else {
            return
        }
        if TranslationAccessibilityPermission.isTrusted, !selectionMonitor.isRunning {
            selectionMonitor.start()
        }
    }

    func requestAccessibilityPermission() {
        TranslationAccessibilityPermission.request()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            self?.refreshSelectionPopupState()
        }
    }

    func translateClipboardNow() {
        let text = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !text.isEmpty else {
            showEmptyTranslationWindow(message: TranslationL10n.text("Clipboard does not contain text."))
            return
        }
        showTranslationWindow(text: text, source: .clipboard)
    }

    func showTranslationWindow(anchorWindow: NSWindow?) {
        if let text = NSPasteboard.general.string(forType: .string), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            showTranslationWindow(text: text, source: .clipboard)
        } else {
            translationWindowController.showEmpty()
        }
    }

    private func checkClipboard() {
        let pasteboard = NSPasteboard.general
        guard pasteboard.changeCount != lastPasteboardChangeCount else {
            return
        }
        lastPasteboardChangeCount = pasteboard.changeCount

        guard
            let text = pasteboard.string(forType: .string),
            shouldOfferTranslation(for: text)
        else {
            return
        }

        showTranslateButton(text: text, anchor: NSEvent.mouseLocation, source: .clipboard)
    }

    private func shouldOfferTranslation(for text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2, trimmed.count <= 8_000 else {
            return false
        }
        guard trimmed.rangeOfCharacter(from: .letters) != nil else {
            return false
        }
        return true
    }

    private func showTranslateButton(text: String, anchor: CGPoint, source: TranslationAIInputSource) {
        floatingButton?.close()
        let controller = TranslationFloatingButtonController(
            text: text,
            anchor: anchor,
            source: source,
            translateAction: { [weak self] text, source in
                self?.showTranslationWindow(text: text, source: source)
            }
        )
        floatingButton = controller
        controller.show()
    }

    private func showTranslationWindow(text: String, source: TranslationAIInputSource) {
        floatingButton?.close()
        translationWindowController.onTranslationStarted = onTranslationStarted
        translationWindowController.onTranslationCompleted = onTranslationCompleted
        translationWindowController.onTranslationFinished = onTranslationFinished
        translationWindowController.show(sourceText: text, source: source)
    }

    private func showEmptyTranslationWindow(message: String) {
        translationWindowController.showEmpty(message: message)
    }

    func flushHistory() {
        translationWindowController.flushHistory()
    }
}

private final class TranslationFloatingButtonController {
    private let text: String
    private let anchor: CGPoint
    private let source: TranslationAIInputSource
    private let translateAction: (String, TranslationAIInputSource) -> Void
    private var panel: NSPanel?

    init(
        text: String,
        anchor: CGPoint,
        source: TranslationAIInputSource,
        translateAction: @escaping (String, TranslationAIInputSource) -> Void
    ) {
        self.text = text
        self.anchor = anchor
        self.source = source
        self.translateAction = translateAction
    }

    func show() {
        let width: CGFloat = 126
        let height: CGFloat = 38
        let panel = NSPanel(
            contentRect: NSRect(x: anchor.x + 10, y: anchor.y - height - 10, width: width, height: height),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.isReleasedWhenClosed = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true

        let view = TranslationFloatingButtonView(source: source) { [weak self] in
            guard let self else { return }
            self.translateAction(self.text, self.source)
        }
        panel.contentView = NSHostingView(rootView: view)
        panel.orderFrontRegardless()
        self.panel = panel
    }

    func close() {
        panel?.close()
        panel = nil
    }

    func containsScreenPoint(_ point: CGPoint) -> Bool {
        panel?.frame.contains(point) ?? false
    }
}

private struct TranslationFloatingButtonView: View {
    let source: TranslationAIInputSource
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: "globe")
                    .font(.system(size: 13, weight: .semibold))
                Text(TranslationL10n.text("Translate"))
                    .font(.system(size: 13, weight: .semibold))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(TranslationTheme.tint, in: Capsule(style: .continuous))
            .overlay(Capsule(style: .continuous).stroke(Color.white.opacity(0.3), lineWidth: 1))
            .shadow(color: TranslationTheme.softShadow.opacity(0.3), radius: 10, x: 0, y: 5)
        }
        .buttonStyle(.plain)
        .help(source.title)
        .padding(2)
    }
}

private final class TranslationWindowController {
    var onTranslationStarted: (() -> Void)?
    var onTranslationCompleted: (() -> Void)?
    var onTranslationFinished: (() -> Void)?

    private let aiService: TranslationAIService
    private let historyStore = TranslationHistoryStore()
    private var panel: NSPanel?
    private var cancellables = Set<AnyCancellable>()
    private lazy var viewModel = TranslationViewModel(aiService: aiService, historyStore: historyStore)

    init(aiService: TranslationAIService) {
        self.aiService = aiService
        bindCallbacks()
    }

    func show(sourceText: String, source: TranslationAIInputSource) {
        ensurePanel()
        viewModel.sourceText = sourceText
        viewModel.inputSource = source
        panel?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        viewModel.translate()
    }

    func showEmpty(message: String = "") {
        ensurePanel()
        viewModel.showEmpty(message: message)
        panel?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func flushHistory() {
        historyStore.flush()
    }

    private func bindCallbacks() {
        viewModel.onStarted = { [weak self] in self?.onTranslationStarted?() }
        viewModel.onCompleted = { [weak self] in self?.onTranslationCompleted?() }
        viewModel.onFinished = { [weak self] in self?.onTranslationFinished?() }
    }

    private func ensurePanel() {
        if panel != nil {
            return
        }

        let panel = TranslationModalPanelStyle.makePanel(
            contentRect: NSRect(x: 0, y: 0, width: 780, height: 560),
            title: TranslationL10n.text("Translation")
        )
        panel.becomesKeyOnlyIfNeeded = false
        panel.collectionBehavior = [.managed, .fullScreenAuxiliary]
        let hostingView = TranslationInteractiveHostingView(rootView: TranslationWindowView(viewModel: viewModel))
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor
        TranslationModalPanelStyle.installGlassContent(hostingView, in: panel)
        panel.center()
        self.panel = panel
    }
}

private final class TranslationViewModel: ObservableObject {
    @Published var sourceText = ""
    @Published var translatedText = ""
    @Published var providerName = TranslationL10n.text("Translation AI")
    @Published var sourceLanguageLabel = TranslationL10n.text("Auto Detect")
    @Published var inputSource: TranslationAIInputSource = .manual
    @Published var isLoading = false
    @Published var history: [TranslationHistoryRecord]

    var onStarted: (() -> Void)?
    var onCompleted: (() -> Void)?
    var onFinished: (() -> Void)?

    private let aiService: TranslationAIService
    private let historyStore: TranslationHistoryStore
    private var currentTask: Task<Void, Never>?
    private var currentRequestID = UUID()

    init(aiService: TranslationAIService, historyStore: TranslationHistoryStore) {
        self.aiService = aiService
        self.historyStore = historyStore
        history = historyStore.load()
    }

    func translate() {
        let text = sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            translatedText = TranslationL10n.text("Enter or copy text to translate.")
            return
        }

        currentTask?.cancel()
        let requestID = UUID()
        currentRequestID = requestID
        providerName = aiService.providerDisplayName()
        sourceLanguageLabel = Self.languageLabel(for: text)
        translatedText = ""
        isLoading = true
        onStarted?()

        currentTask = Task { [weak self] in
            guard let self else { return }
            do {
                let result = try await self.aiService.translate(text: text)
                await MainActor.run {
                    guard self.currentRequestID == requestID else {
                        return
                    }
                    self.translatedText = result
                    self.saveHistory(sourceText: text, translatedText: result)
                    self.isLoading = false
                    self.currentTask = nil
                    self.onCompleted?()
                    self.onFinished?()
                }
            } catch is CancellationError {
                return
            } catch {
                await MainActor.run {
                    guard self.currentRequestID == requestID else {
                        return
                    }
                    self.translatedText = error.localizedDescription
                    self.isLoading = false
                    self.currentTask = nil
                    self.onFinished?()
                }
            }
        }
    }

    func copyResult() {
        let result = translatedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !result.isEmpty else {
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(result, forType: .string)
    }

    func clear() {
        currentTask?.cancel()
        currentTask = nil
        currentRequestID = UUID()
        sourceText = ""
        translatedText = ""
        inputSource = .manual
        isLoading = false
    }

    func showEmpty(message: String = "") {
        clear()
        translatedText = message
        providerName = aiService.providerDisplayName()
        sourceLanguageLabel = TranslationL10n.text("Auto Detect")
    }

    func loadHistory(_ record: TranslationHistoryRecord) {
        sourceText = record.sourceText
        translatedText = record.translatedText
        providerName = record.providerName
        sourceLanguageLabel = record.sourceLanguageLabel
        inputSource = record.inputSource
    }

    private func saveHistory(sourceText: String, translatedText: String) {
        let record = TranslationHistoryRecord(
            sourceText: String(sourceText.prefix(40_000)),
            translatedText: String(translatedText.prefix(40_000)),
            providerName: providerName,
            sourceLanguageLabel: sourceLanguageLabel,
            inputSource: inputSource
        )
        history.insert(record, at: 0)
        history = Array(history.prefix(300))
        historyStore.save(history)
    }

    private static func languageLabel(for text: String) -> String {
        let chineseCount = text.unicodeScalars.filter { scalar in
            (0x4E00...0x9FFF).contains(Int(scalar.value))
        }.count
        let letterCount = text.unicodeScalars.filter { CharacterSet.letters.contains($0) }.count
        guard letterCount > 0 else {
            return TranslationL10n.text("Auto Detect")
        }
        return chineseCount * 2 >= letterCount
            ? TranslationL10n.text("Chinese -> English")
            : TranslationL10n.text("Auto -> Simplified Chinese")
    }
}

private struct TranslationWindowView: View {
    @ObservedObject var viewModel: TranslationViewModel

    var body: some View {
        VStack(spacing: 0) {
            header

            Divider()
                .opacity(0.35)

            HStack(spacing: 0) {
                editorPane
                    .frame(minWidth: 310)

                Divider()
                    .opacity(0.35)

                resultPane
                    .frame(minWidth: 310)
            }

            if !viewModel.history.isEmpty {
                Divider()
                    .opacity(0.35)
                historyStrip
            }
        }
        .frame(minWidth: 720, minHeight: 500)
        .background(TranslationLiquidWindowBackground())
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "globe.asia.australia.fill")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(TranslationTheme.tint)
                .frame(width: 36, height: 36)
                .background(TranslationTheme.tint.opacity(0.14), in: Circle())

            VStack(alignment: .leading, spacing: 3) {
                Text(TranslationL10n.text("Translation"))
                    .font(.system(size: 17, weight: .semibold))
                Text("\(viewModel.providerName) · \(viewModel.inputSource.title) · \(viewModel.sourceLanguageLabel)")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            if viewModel.isLoading {
                ProgressView()
                    .scaleEffect(0.75)
            }

            Button {
                viewModel.clear()
            } label: {
                Image(systemName: "xmark")
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .help(TranslationL10n.text("Clear"))
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
    }

    private var editorPane: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(TranslationL10n.text("Source Text"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    viewModel.translate()
                } label: {
                    Label(TranslationL10n.text("Translate"), systemImage: "arrow.right.circle.fill")
                }
                .buttonStyle(TranslationGlassButtonStyle(tone: .primary, minWidth: 104, height: 32))
                .disabled(viewModel.isLoading || viewModel.sourceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            TextEditor(text: $viewModel.sourceText)
                .font(.system(size: 14))
                .padding(8)
                .background(TranslationTheme.glassFieldFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(TranslationTheme.glassHairline, lineWidth: 1)
                )
        }
        .padding(16)
    }

    private var resultPane: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(TranslationL10n.text("Result"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    viewModel.copyResult()
                } label: {
                    Label(TranslationL10n.text("Copy"), systemImage: "doc.on.doc")
                }
                .buttonStyle(TranslationGlassButtonStyle(tone: .neutral, minWidth: 82, height: 32))
                .disabled(viewModel.translatedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            ScrollView {
                Text(viewModel.translatedText.isEmpty && viewModel.isLoading ? TranslationL10n.text("Translating...") : viewModel.translatedText)
                    .font(.system(size: 14))
                    .foregroundStyle(viewModel.translatedText.isEmpty ? .secondary : .primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .padding(12)
            }
            .background(TranslationTheme.glassFieldFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(TranslationTheme.glassHairline, lineWidth: 1)
            )
        }
        .padding(16)
    }

    private var historyStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(viewModel.history.prefix(12)) { record in
                    Button {
                        viewModel.loadHistory(record)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(record.sourceText)
                                .font(.system(size: 12, weight: .semibold))
                                .lineLimit(1)
                            Text(record.translatedText)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        .frame(width: 180, height: 54, alignment: .leading)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(TranslationTheme.glassWhitewash, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(TranslationTheme.glassHairline, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .frame(height: 86)
    }
}
