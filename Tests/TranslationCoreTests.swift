import Foundation
import AppKit
import SwiftUI
import Testing
@testable import TranslationCore

@Suite(.serialized)
struct TranslationCoreTests {
    @Test
    func aiSettingsStoreSavesProviderConfiguration() throws {
        let (environment, home) = try testEnvironment()
        defer { cleanupTemporaryHome(home) }
        let store = TranslationAISettingsStore(environment: environment)

        let initial = try store.snapshot()
        #expect(!initial.hasStoredAPIKey)

        try store.save(TranslationAISettingsInput(
            providerName: "Local Translation AI",
            baseURL: "https://api.example.com/v1",
            model: "example-model",
            apiKey: "sk-test"
        ))

        let snapshot = try store.snapshot()
        let configuration = try store.providerConfiguration()
        #expect(snapshot.hasStoredAPIKey)
        #expect(snapshot.menuSummary == "Local Translation AI · example-model")
        #expect(configuration.name == "Local Translation AI")
        #expect(configuration.baseURL == "https://api.example.com/v1")
        #expect(configuration.model == "example-model")
        #expect(configuration.apiKey == "sk-test")
    }

    @Test
    func changingProviderOriginRequiresNewAPIKey() throws {
        let (environment, home) = try testEnvironment()
        defer { cleanupTemporaryHome(home) }
        let store = TranslationAISettingsStore(environment: environment)

        try store.save(TranslationAISettingsInput(
            providerName: "First",
            baseURL: "https://first.example/v1",
            model: "model-a",
            apiKey: "first-key"
        ))

        do {
            try store.save(TranslationAISettingsInput(
                providerName: "Second",
                baseURL: "https://second.example/v1",
                model: "model-b",
                apiKey: ""
            ))
            Issue.record("Changing provider origin unexpectedly reused the stored API key")
        } catch TranslationAISettingsError.apiKeyRequiredForProviderChange {
            // Expected.
        } catch {
            Issue.record("Unexpected error: \(error)")
        }

        let configuration = try store.providerConfiguration()
        #expect(configuration.name == "First")
        #expect(configuration.apiKey == "first-key")
    }

    @Test
    func stagedCredentialIsDeletedWhenSettingsWriteFails() throws {
        let home = try temporaryHome()
        defer { cleanupTemporaryHome(home) }
        let environment = ["HOME": home.path]
        let credentialStore = RecordingCredentialStore()
        let store = TranslationAISettingsStore(
            environment: environment,
            credentialStore: credentialStore
        )

        try Data("not a directory".utf8).write(
            to: home.appendingPathComponent("Library")
        )

        #expect(throws: (any Error).self) {
            try store.save(TranslationAISettingsInput(
                providerName: "Provider",
                baseURL: "https://provider.example/v1",
                model: "model",
                apiKey: "staged-key"
            ))
        }
        #expect(credentialStore.secrets.isEmpty)
        #expect(credentialStore.deletedReferences.count == 1)
    }

    @Test
    func corruptSettingsAreQuarantined() throws {
        let (environment, home) = try testEnvironment()
        defer { cleanupTemporaryHome(home) }
        let store = TranslationAISettingsStore(environment: environment)
        try FileManager.default.createDirectory(
            at: store.url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data("{broken".utf8).write(to: store.url)

        let snapshot = try store.snapshot()
        let directoryEntries = try FileManager.default.contentsOfDirectory(
            atPath: store.url.deletingLastPathComponent().path
        )

        #expect(!snapshot.hasStoredAPIKey)
        #expect(FileManager.default.fileExists(atPath: store.url.path))
        #expect(directoryEntries.contains { $0.hasPrefix("ai-settings.json.corrupt-") && $0.hasSuffix(".backup") })
    }

    @Test
    func translationHistoryRoundTrips() throws {
        let (environment, home) = try testEnvironment()
        defer { cleanupTemporaryHome(home) }
        let store = TranslationHistoryStore(environment: environment)
        let record = historyRecord(id: UUID())

        store.save([record])
        store.flush()
        let loaded = store.load()
        #expect(loaded == [record])
    }

    @Test
    func corruptHistoryIsQuarantinedBeforeNewWrites() throws {
        let (environment, home) = try testEnvironment()
        defer { cleanupTemporaryHome(home) }
        let store = TranslationHistoryStore(environment: environment)
        let historyURL = TranslationDataRoot.currentURL(environment: environment)
            .appendingPathComponent("translation_history.json")
        try FileManager.default.createDirectory(
            at: historyURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data("not-json".utf8).write(to: historyURL)

        #expect(store.load().isEmpty)
        let backupNames = try FileManager.default.contentsOfDirectory(
            atPath: historyURL.deletingLastPathComponent().path
        )
        #expect(backupNames.contains { $0.hasPrefix("translation_history.json.corrupt-") && $0.hasSuffix(".backup") })

        let record = historyRecord(id: UUID())
        store.save([record])
        store.flush()
        #expect(store.load() == [record])
    }

    @Test
    func unreadableHistoryIsNotOverwritten() throws {
        let (environment, home) = try testEnvironment()
        defer { cleanupTemporaryHome(home) }
        let store = TranslationHistoryStore(environment: environment)
        let historyURL = TranslationDataRoot.currentURL(environment: environment)
            .appendingPathComponent("translation_history.json", isDirectory: true)
        try FileManager.default.createDirectory(at: historyURL, withIntermediateDirectories: true)

        #expect(store.load().isEmpty)
        store.save([historyRecord(id: UUID())])
        store.flush()

        var isDirectory: ObjCBool = false
        #expect(FileManager.default.fileExists(atPath: historyURL.path, isDirectory: &isDirectory))
        #expect(isDirectory.boolValue)
    }

    @Test
    func providerBaseURLPolicyAllowsHTTPS() throws {
        let validation = try TranslationProviderBaseURLPolicy.validate("https://api.example.com/v1")
        #expect(validation.url.absoluteString == "https://api.example.com/v1")
        #expect(validation.originIdentifier == "https://api.example.com:443")
    }

    @Test
    func providerBaseURLOriginIncludesEffectivePort() throws {
        let implicit = try TranslationProviderBaseURLPolicy.validate("https://api.example.com/v1")
        let explicitDefault = try TranslationProviderBaseURLPolicy.validate("https://api.example.com:443/other")
        let custom = try TranslationProviderBaseURLPolicy.validate("https://api.example.com:8443/v1")
        #expect(implicit.originIdentifier == explicitDefault.originIdentifier)
        #expect(implicit.originIdentifier != custom.originIdentifier)
    }

    @Test
    func localizationResourcesResolveEnglishAndSimplifiedChinese() {
        let sourceRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("macos-menu-bar/Resources", isDirectory: true)
        TranslationL10n.setResourceRootForTesting(sourceRoot)
        defer { TranslationL10n.setResourceRootForTesting(nil) }

        #expect(TranslationL10n.text("Translate", localeIdentifier: "en") == "Translate")
        #expect(TranslationL10n.text("Translate", localeIdentifier: "zh-Hans") == "翻译")
        #expect(TranslationL10n.text("AI provider not configured", localeIdentifier: "zh-Hans") == "未配置 AI 服务")
    }

    @Test
    func translationPreservesWhitespaceAndLineBreakMarkers() async throws {
        let recorder = RequestRecorder()
        let service = makeService(recorder: recorder) { request in
            let protectedText = try requestText(request)
            return response(
                for: request,
                status: 200,
                json: ["output_text": protectedText]
            )
        }
        let source = "  first\r\n\rsecond\nthird  "

        let translated = try await service.translate(text: source)

        #expect(translated == source)
        #expect(recorder.requests.count == 1)
    }

    @Test
    func changedLineBreakMarkersAreRejected() async {
        let service = makeService { request in
            response(for: request, status: 200, json: ["output_text": "translated without markers"])
        }

        do {
            _ = try await service.translate(text: "first\nsecond")
            Issue.record("Translation with missing protected markers unexpectedly succeeded")
        } catch {
            #expect(error.localizedDescription.contains("line-break markers"))
        }
    }

    @Test
    func invalidSuccessfulResponseDoesNotRetry() async {
        let recorder = RequestRecorder()
        let service = makeService(recorder: recorder) { request in
            response(for: request, status: 200, json: ["unexpected": true])
        }

        do {
            _ = try await service.translate(text: "hello")
            Issue.record("Invalid successful response unexpectedly succeeded")
        } catch {
            #expect(recorder.requests.count == 1)
        }
    }

    @Test
    func serverErrorDoesNotRetryOrSwitchAPI() async {
        let recorder = RequestRecorder()
        let service = makeService(recorder: recorder) { request in
            response(
                for: request,
                status: 500,
                json: ["error": ["message": "server failed"]]
            )
        }

        do {
            _ = try await service.translate(text: "hello")
            Issue.record("HTTP 500 unexpectedly succeeded")
        } catch {
            #expect(recorder.requests.count == 1)
            #expect(error.localizedDescription.contains("HTTP 500"))
        }
    }

    @Test
    func notFoundSwitchesFromResponsesToChatCompletions() async throws {
        let recorder = RequestRecorder()
        let service = makeService(recorder: recorder) { request in
            if request.url?.path.hasSuffix("/responses") == true {
                return response(for: request, status: 404, json: [:])
            }
            return response(
                for: request,
                status: 200,
                json: ["choices": [["message": ["content": "你好"]]]]
            )
        }

        let translated = try await service.translate(text: "hello")
        let paths = recorder.requests.compactMap { $0.url?.path }

        #expect(translated == "你好")
        #expect(paths == ["/v1/responses", "/v1/chat/completions"])
    }

    @Test
    func inputAndResponseSizeLimitsAreEnforced() async {
        let inputRecorder = RequestRecorder()
        let inputService = makeService(recorder: inputRecorder) { request in
            response(for: request, status: 200, json: ["output_text": "unused"])
        }
        do {
            _ = try await inputService.translate(
                text: String(repeating: "a", count: TranslationAIService.maximumInputBytes + 1)
            )
            Issue.record("Oversized input unexpectedly succeeded")
        } catch {
            #expect(error.localizedDescription.contains("64 KB"))
            #expect(inputRecorder.requests.isEmpty)
        }

        let responseService = makeService { request in
            let headers = ["Content-Length": "\(TranslationAIService.maximumResponseBytes + 1)"]
            return response(for: request, status: 200, headers: headers, data: Data("{}".utf8))
        }
        do {
            _ = try await responseService.translate(text: "hello")
            Issue.record("Oversized response unexpectedly succeeded")
        } catch {
            #expect(error.localizedDescription.contains("KB safety limit"))
        }
    }

    @Test
    func coordinateConversionAndPanelClampingSupportOffsetDisplays() {
        let converted = TranslationScreenCoordinateConverter.appKitPoint(
            fromAccessibilityPoint: CGPoint(x: -640, y: 450),
            cgDisplayBounds: CGRect(x: -1280, y: 0, width: 1280, height: 900),
            appKitScreenFrame: CGRect(x: -1280, y: 120, width: 1280, height: 900)
        )
        #expect(converted == CGPoint(x: -640, y: 570))

        let clamped = TranslationScreenCoordinateConverter.clampedPanelOrigin(
            near: CGPoint(x: 999, y: -999),
            panelSize: CGSize(width: 126, height: 38),
            visibleFrame: CGRect(x: -500, y: -300, width: 500, height: 300)
        )
        #expect(clamped == CGPoint(x: -132, y: -294))

        let anchor = TranslationScreenCoordinateConverter.appKitAnchor(
            fromAccessibilityBounds: CGRect(x: -660, y: 400, width: 40, height: 50),
            geometries: [TranslationDisplayGeometry(
                cgBounds: CGRect(x: -1280, y: 0, width: 1280, height: 900),
                appKitFrame: CGRect(x: -1280, y: 120, width: 1280, height: 900)
            )]
        )
        #expect(anchor == CGPoint(x: -640, y: 560))
    }

    @MainActor
    @Test
    func floatingPanelHostingViewAcceptsFirstMouse() {
        let hostingView = TranslationInteractiveHostingView(rootView: Text("Translate"))
        #expect(hostingView.acceptsFirstMouse(for: nil))
    }

    @MainActor
    @Test
    func settingsPanelContentScrollsWhenStatusAppears() {
        let snapshot = TranslationAISettingsSnapshot(settings: .default, hasStoredAPIKey: false)
        let form = TranslationAISettingsFormModel(snapshot: snapshot)
        let hostingView = NSHostingView(rootView: TranslationAISettingsPanelView(
            snapshot: snapshot,
            form: form,
            onSave: { _ in },
            onCancel: {}
        ))
        let width = hostingView.widthAnchor.constraint(equalToConstant: 520)
        width.isActive = true
        hostingView.layoutSubtreeIfNeeded()
        let initialHeight = hostingView.fittingSize.height

        form.baseURL = "http://localhost:1234/v1"
        form.statusMessage = String(repeating: "Connection validation failed. ", count: 16)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        hostingView.layoutSubtreeIfNeeded()

        #expect(initialHeight > 300)
        #expect(hostingView.fittingSize.height <= initialHeight + 1)
    }

    @MainActor
    @Test
    func copyingResultDoesNotTriggerClipboardOffer() throws {
        let (environment, home) = try testEnvironment()
        defer { cleanupTemporaryHome(home) }
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("translation-tests-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        let viewModel = TranslationViewModel(
            aiService: makeService { request in
                response(for: request, status: 200, json: ["output_text": "unused"])
            },
            historyStore: TranslationHistoryStore(environment: environment),
            pasteboard: pasteboard
        )
        var changes = TranslationPasteboardChangeTracker(changeCount: pasteboard.changeCount)
        viewModel.onResultCopied = { changes.markOwnWrite(changeCount: $0) }

        viewModel.translatedText = "Hello"
        viewModel.copyResult()
        #expect(pasteboard.string(forType: .string) == "Hello")
        let handlesOwnCopy = changes.shouldHandle(changeCount: pasteboard.changeCount)
        #expect(!handlesOwnCopy)

        pasteboard.clearContents()
        pasteboard.setString("External copy", forType: .string)
        let handlesExternalCopy = changes.shouldHandle(changeCount: pasteboard.changeCount)
        #expect(handlesExternalCopy)
    }

    @Test
    func cancellingSelectionReadTerminatesRunningProcess() {
        let operation = TranslationSelectionReadOperation()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sleep")
        process.arguments = ["5"]
        let finished = DispatchSemaphore(value: 0)

        DispatchQueue.global().async {
            _ = operation.run(process)
            finished.signal()
        }
        let deadline = Date().addingTimeInterval(2)
        while !process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.01)
        }
        #expect(process.isRunning)
        operation.cancel()
        #expect(finished.wait(timeout: .now() + 2) == .success)
        #expect(operation.isCancelled)

        let notStarted = TranslationSelectionReadOperation()
        notStarted.cancel()
        let skipped = Process()
        skipped.executableURL = URL(fileURLWithPath: "/bin/sleep")
        skipped.arguments = ["5"]
        #expect(notStarted.run(skipped) == nil)
    }

    @Test
    func selectionScriptProcessReturnsText() {
        let operation = TranslationSelectionReadOperation()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", "return \"first\" & linefeed & \"second\""]
        let output = operation.run(process)
        #expect(String(data: output ?? Data(), encoding: .utf8) == "first\nsecond\n")
    }

    @MainActor
    @Test
    func editingSourceCancelsAndInvalidatesPendingTranslation() async throws {
        let service = makeService { request in
            response(
                for: request,
                status: 200,
                json: ["output_text": "stale result"],
                delay: 0.2
            )
        }
        let (environment, home) = try testEnvironment()
        defer { cleanupTemporaryHome(home) }
        let defaults = try testUserDefaults()
        defer { defaults.removePersistentDomain(forName: defaultsSuiteName) }
        let viewModel = TranslationViewModel(
            aiService: service,
            historyStore: TranslationHistoryStore(environment: environment),
            userDefaults: defaults
        )

        viewModel.sourceText = "first"
        viewModel.translate()
        #expect(viewModel.isLoading)
        viewModel.updateSourceText("edited")
        #expect(!viewModel.isLoading)
        #expect(viewModel.translatedText.isEmpty)

        try await Task.sleep(nanoseconds: 400_000_000)
        #expect(viewModel.sourceText == "edited")
        #expect(viewModel.translatedText.isEmpty)
        #expect(viewModel.history.isEmpty)
    }

    @MainActor
    @Test
    func historyPreferenceDeletionAndClearingPersist() throws {
        let (environment, home) = try testEnvironment()
        defer { cleanupTemporaryHome(home) }
        let defaults = try testUserDefaults()
        defer { defaults.removePersistentDomain(forName: defaultsSuiteName) }
        let store = TranslationHistoryStore(environment: environment)
        let service = makeService { request in
            response(for: request, status: 200, json: ["output_text": "unused"])
        }
        let first = historyRecord(id: UUID(), source: "first")
        let second = historyRecord(id: UUID(), source: "second")
        store.save([first, second])
        store.flush()
        let viewModel = TranslationViewModel(aiService: service, historyStore: store, userDefaults: defaults)

        viewModel.setHistoryEnabled(false)
        #expect(!viewModel.isHistoryEnabled)
        #expect(defaults.bool(forKey: TranslationViewModel.historyEnabledDefaultsKey) == false)

        viewModel.deleteHistory(id: first.id)
        store.flush()
        #expect(viewModel.history == [second])
        #expect(store.load() == [second])

        viewModel.clearHistory()
        store.flush()
        #expect(viewModel.history.isEmpty)
        #expect(store.load().isEmpty)
    }

    private func makeService(
        recorder: RequestRecorder = RequestRecorder(),
        handler: @escaping (URLRequest) throws -> MockURLProtocol.Stub
    ) -> TranslationAIService {
        MockURLProtocol.install { request in
            recorder.append(request)
            return try handler(request)
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        return TranslationAIService(
            providerResolver: {
                TranslationAIProviderConfiguration(
                    name: "Test Provider",
                    baseURL: "https://provider.example/v1",
                    apiKey: "test-key",
                    model: "test-model"
                )
            },
            urlSession: URLSession(configuration: configuration)
        )
    }

    private func requestText(_ request: URLRequest) throws -> String {
        let data: Data
        if let body = request.httpBody {
            data = body
        } else if let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var collected = Data()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                guard count >= 0 else {
                    throw stream.streamError ?? TestSupportError.missingRequestText
                }
                guard count > 0 else { break }
                collected.append(buffer, count: count)
            }
            data = collected
        } else {
            throw TestSupportError.missingRequestText
        }
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        if let input = object["input"] as? [[String: Any]],
           let content = input.first?["content"] as? String {
            return content
        }
        if let messages = object["messages"] as? [[String: Any]],
           let content = messages.last?["content"] as? String {
            return content
        }
        throw TestSupportError.missingRequestText
    }

    private func response(
        for request: URLRequest,
        status: Int,
        json: [String: Any],
        delay: TimeInterval = 0
    ) -> MockURLProtocol.Stub {
        response(
            for: request,
            status: status,
            headers: ["Content-Type": "application/json"],
            data: (try? JSONSerialization.data(withJSONObject: json)) ?? Data(),
            delay: delay
        )
    }

    private func response(
        for request: URLRequest,
        status: Int,
        headers: [String: String],
        data: Data,
        delay: TimeInterval = 0
    ) -> MockURLProtocol.Stub {
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: status,
            httpVersion: "HTTP/1.1",
            headerFields: headers
        )!
        return MockURLProtocol.Stub(response: response, data: data, delay: delay)
    }

    private func historyRecord(
        id: UUID,
        source: String = "你好"
    ) -> TranslationHistoryRecord {
        TranslationHistoryRecord(
            id: id,
            sourceText: source,
            translatedText: "Hello",
            providerName: "Local Translation AI",
            sourceLanguageLabel: "中文 -> English",
            inputSource: .manual,
            createdAt: Date(timeIntervalSince1970: 1_800_000_000)
        )
    }

    private func testEnvironment() throws -> ([String: String], URL) {
        let home = try temporaryHome()
        return (["HOME": home.path], home)
    }

    private func temporaryHome() throws -> URL {
        let root = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("translation-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func cleanupTemporaryHome(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }

    private var defaultsSuiteName: String {
        "TranslationCoreTests"
    }

    private func testUserDefaults() throws -> UserDefaults {
        let defaults = try #require(UserDefaults(suiteName: defaultsSuiteName))
        defaults.removePersistentDomain(forName: defaultsSuiteName)
        return defaults
    }
}

private enum TestSupportError: Error {
    case missingRequestText
    case missingURLProtocolHandler
}

private final class RecordingCredentialStore: TranslationCredentialStoring {
    private(set) var secrets: [String: String] = [:]
    private(set) var deletedReferences: [String] = []

    func secret(reference: String) throws -> String? {
        secrets[reference]
    }

    func saveSecret(_ secret: String, reference: String) throws {
        secrets[reference] = secret
    }

    func delete(reference: String) throws {
        deletedReferences.append(reference)
        secrets.removeValue(forKey: reference)
    }
}

private final class RequestRecorder {
    private let lock = NSLock()
    private var storage: [URLRequest] = []

    var requests: [URLRequest] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    func append(_ request: URLRequest) {
        lock.lock()
        storage.append(request)
        lock.unlock()
    }
}

private final class MockURLProtocol: URLProtocol {
    struct Stub {
        let response: HTTPURLResponse
        let data: Data
        var delay: TimeInterval = 0
    }

    private static let handlerLock = NSLock()
    private static var handler: ((URLRequest) throws -> Stub)?

    private let stateLock = NSLock()
    private var stopped = false

    static func install(_ handler: @escaping (URLRequest) throws -> Stub) {
        handlerLock.lock()
        self.handler = handler
        handlerLock.unlock()
    }

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        Self.handlerLock.lock()
        let handler = Self.handler
        Self.handlerLock.unlock()

        guard let handler else {
            client?.urlProtocol(self, didFailWithError: TestSupportError.missingURLProtocolHandler)
            return
        }

        do {
            let stub = try handler(request)
            let deliver = { [weak self] in
                guard let self, !self.isStopped else { return }
                self.client?.urlProtocol(self, didReceive: stub.response, cacheStoragePolicy: .notAllowed)
                self.client?.urlProtocol(self, didLoad: stub.data)
                self.client?.urlProtocolDidFinishLoading(self)
            }
            if stub.delay > 0 {
                DispatchQueue.global().asyncAfter(deadline: .now() + stub.delay, execute: deliver)
            } else {
                deliver()
            }
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {
        stateLock.lock()
        stopped = true
        stateLock.unlock()
    }

    private var isStopped: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return stopped
    }
}
