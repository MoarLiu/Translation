import Foundation
import Testing
@testable import TranslationCore

@Suite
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
    func translationHistoryRoundTrips() throws {
        let (environment, home) = try testEnvironment()
        defer { cleanupTemporaryHome(home) }
        let store = TranslationHistoryStore(environment: environment)
        let record = TranslationHistoryRecord(
            sourceText: "你好",
            translatedText: "Hello",
            providerName: "Local Translation AI",
            sourceLanguageLabel: "中文 -> English",
            inputSource: .manual,
            createdAt: Date(timeIntervalSince1970: 1_800_000_000)
        )

        store.save([record])
        store.flush()
        let loaded = store.load()
        #expect(loaded == [record])
    }

    @Test
    func providerBaseURLPolicyAllowsHTTPS() throws {
        let validation = try TranslationProviderBaseURLPolicy.validate("https://api.example.com/v1")
        #expect(validation.url.absoluteString == "https://api.example.com/v1")
    }

    @Test
    func localizationResourcesResolveEnglishAndSimplifiedChinese() {
        #expect(TranslationL10n.text("Translate", localeIdentifier: "en") == "Translate")
        #expect(TranslationL10n.text("Translate", localeIdentifier: "zh-Hans") == "翻译")
        #expect(TranslationL10n.text("AI provider not configured", localeIdentifier: "zh-Hans") == "未配置 AI 服务")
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
}
