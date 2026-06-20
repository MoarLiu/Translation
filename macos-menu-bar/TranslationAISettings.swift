import AppKit
import Foundation
import SwiftUI

struct TranslationAISettings: Codable, Equatable {
    var version: Int
    var providerName: String
    var baseURL: String
    var model: String
    var secretReference: String

    static let defaultSecretReference = "translation-ai-api-key"

    static let `default` = TranslationAISettings(
        version: 1,
        providerName: "Translation AI",
        baseURL: "https://api.openai.com/v1",
        model: "gpt-4o-mini",
        secretReference: defaultSecretReference
    )

    static func displayProviderName(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == Self.default.providerName {
            return TranslationL10n.text("Translation AI")
        }
        return trimmed
    }
}

struct TranslationAISettingsSnapshot {
    var settings: TranslationAISettings
    var hasStoredAPIKey: Bool

    var menuSummary: String {
        let name = settings.providerName.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = settings.model.trimmingCharacters(in: .whitespacesAndNewlines)
        if hasStoredAPIKey {
            let displayName = TranslationAISettings.displayProviderName(name)
            let displayModel = model.isEmpty ? TranslationL10n.text("No model") : model
            return "\(displayName) · \(displayModel)"
        }
        return TranslationL10n.text("AI provider not configured")
    }
}

struct TranslationAISettingsInput {
    var providerName: String
    var baseURL: String
    var model: String
    var apiKey: String
}

enum TranslationAISettingsError: LocalizedError {
    case missingBaseURL
    case invalidBaseURL(String)
    case missingModel
    case missingAPIKey
    case corruptSettings(URL)

    var errorDescription: String? {
        switch self {
        case .missingBaseURL:
            return TranslationL10n.text("Translation AI is missing an API Base URL.")
        case .invalidBaseURL(let value):
            return TranslationL10n.format("Translation AI has an invalid API Base URL: %@", TranslationProviderBaseURLPolicy.errorMessage(for: value))
        case .missingModel:
            return TranslationL10n.text("Translation AI is missing a model.")
        case .missingAPIKey:
            return TranslationL10n.text("Translation AI is missing an API Key. Open AI Settings and paste a key first.")
        case .corruptSettings(let url):
            return TranslationL10n.format("Translation AI settings are corrupt: %@", url.path)
        }
    }
}

final class TranslationAISettingsStore {
    static let fileName = "ai-settings.json"
    static let credentialFileName = "ai-credentials.json"

    private let environment: [String: String]
    private let fileManager: FileManager
    private let credentialStore: TranslationCredentialStoring
    private let encoder: JSONEncoder
    private let decoder = JSONDecoder()
    private let lock = NSRecursiveLock()

    init(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        fileManager: FileManager = .default,
        credentialStore: TranslationCredentialStoring? = nil
    ) {
        self.environment = environment
        self.fileManager = fileManager
        self.credentialStore = credentialStore ?? TranslationLocalCredentialStore(
            fileName: Self.credentialFileName,
            environment: environment,
            fileManager: fileManager
        )
        encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    }

    var url: URL {
        TranslationDataRoot.currentURL(environment: environment).appendingPathComponent(Self.fileName)
    }

    func snapshot() throws -> TranslationAISettingsSnapshot {
        lock.lock()
        defer { lock.unlock() }
        let settings = try load()
        return TranslationAISettingsSnapshot(
            settings: settings,
            hasStoredAPIKey: try hasAPIKey(reference: settings.secretReference)
        )
    }

    func save(_ input: TranslationAISettingsInput) throws {
        lock.lock()
        defer { lock.unlock() }

        let current = try load()
        let providerName = input.providerName.trimmingCharacters(in: .whitespacesAndNewlines)
        let baseURL = input.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = input.model.trimmingCharacters(in: .whitespacesAndNewlines)
        let apiKey = input.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let secretReference = current.secretReference.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? TranslationAISettings.defaultSecretReference
            : current.secretReference

        guard !baseURL.isEmpty else {
            throw TranslationAISettingsError.missingBaseURL
        }
        guard (try? TranslationProviderBaseURLPolicy.validate(baseURL)) != nil else {
            throw TranslationAISettingsError.invalidBaseURL(baseURL)
        }
        guard !model.isEmpty else {
            throw TranslationAISettingsError.missingModel
        }

        if apiKey.isEmpty {
            guard try hasAPIKey(reference: secretReference) else {
                throw TranslationAISettingsError.missingAPIKey
            }
        } else {
            try credentialStore.saveSecret(apiKey, reference: secretReference)
        }

        let settings = TranslationAISettings(
            version: 1,
            providerName: providerName.isEmpty ? TranslationAISettings.default.providerName : providerName,
            baseURL: baseURL,
            model: model,
            secretReference: secretReference
        )
        try save(settings)
    }

    func providerConfiguration() throws -> TranslationAIProviderConfiguration {
        lock.lock()
        defer { lock.unlock() }

        let settings = try load()
        let providerName = settings.providerName.trimmingCharacters(in: .whitespacesAndNewlines)
        let baseURL = settings.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = settings.model.trimmingCharacters(in: .whitespacesAndNewlines)
        let reference = settings.secretReference.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !baseURL.isEmpty else {
            throw TranslationAISettingsError.missingBaseURL
        }
        guard (try? TranslationProviderBaseURLPolicy.validate(baseURL)) != nil else {
            throw TranslationAISettingsError.invalidBaseURL(baseURL)
        }
        guard !model.isEmpty else {
            throw TranslationAISettingsError.missingModel
        }
        guard !reference.isEmpty,
              let apiKey = try credentialStore.secret(reference: reference)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !apiKey.isEmpty
        else {
            throw TranslationAISettingsError.missingAPIKey
        }

        return TranslationAIProviderConfiguration(
            name: TranslationAISettings.displayProviderName(providerName),
            baseURL: baseURL,
            apiKey: apiKey,
            model: model
        )
    }

    func displayName() -> String {
        let name = (try? snapshot().settings.providerName.trimmingCharacters(in: .whitespacesAndNewlines)) ?? ""
        return TranslationAISettings.displayProviderName(name)
    }

    private func hasAPIKey(reference: String) throws -> Bool {
        guard !reference.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return false
        }
        let secret = try credentialStore.secret(reference: reference)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return secret?.isEmpty == false
    }

    private func load() throws -> TranslationAISettings {
        guard fileManager.fileExists(atPath: url.path) else {
            return .default
        }
        do {
            return try decoder.decode(TranslationAISettings.self, from: Data(contentsOf: url))
        } catch {
            throw TranslationAISettingsError.corruptSettings(url)
        }
    }

    private func save(_ settings: TranslationAISettings) throws {
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(settings).write(to: url, options: .atomic)
        try? fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

enum TranslationAISettingsPanel {
    static func run(snapshot: TranslationAISettingsSnapshot) -> TranslationAISettingsInput? {
        var result: TranslationAISettingsInput?
        let response = TranslationGlassModalHost.runModal(width: 520, fallbackHeight: 470, title: TranslationL10n.text("Translation AI Settings")) {
            TranslationAISettingsPanelView(snapshot: snapshot) { input in
                result = input
                NSApp.stopModal(withCode: .OK)
            } onCancel: {
                NSApp.stopModal(withCode: .cancel)
            }
        }
        return response == .OK ? result : nil
    }
}

private struct TranslationAISettingsPanelView: View {
    let snapshot: TranslationAISettingsSnapshot
    let onSave: (TranslationAISettingsInput) -> Void
    let onCancel: () -> Void

    @State private var providerName: String
    @State private var baseURL: String
    @State private var model: String
    @State private var apiKey = ""
    @State private var statusMessage = ""
    @State private var statusTone: TranslationFormStatusTone = .neutral

    init(
        snapshot: TranslationAISettingsSnapshot,
        onSave: @escaping (TranslationAISettingsInput) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.snapshot = snapshot
        self.onSave = onSave
        self.onCancel = onCancel
        _providerName = State(initialValue: snapshot.settings.providerName)
        _baseURL = State(initialValue: snapshot.settings.baseURL)
        _model = State(initialValue: snapshot.settings.model)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            TranslationModalHeader(
                icon: "sparkles",
                title: TranslationL10n.text("Translation AI"),
                message: TranslationL10n.text("Configure the OpenAI-compatible provider used by translation.")
            )

            VStack(alignment: .leading, spacing: 12) {
                field(TranslationL10n.text("Provider Name")) {
                    TextField(TranslationL10n.text("Translation AI"), text: $providerName)
                        .textFieldStyle(.roundedBorder)
                }
                field(TranslationL10n.text("API Base URL")) {
                    TextField("https://api.openai.com/v1", text: $baseURL)
                        .textFieldStyle(.roundedBorder)
                }
                field(TranslationL10n.text("Model")) {
                    TextField("gpt-4o-mini", text: $model)
                        .textFieldStyle(.roundedBorder)
                }
                field(TranslationL10n.text("API Key")) {
                    SecureField(
                        snapshot.hasStoredAPIKey
                            ? TranslationL10n.text("Leave blank to keep stored key")
                            : TranslationL10n.text("Paste API key"),
                        text: $apiKey
                    )
                    .textFieldStyle(.roundedBorder)
                }
            }

            if !statusMessage.isEmpty {
                Text(statusMessage)
                    .font(.system(size: 12))
                    .foregroundStyle(statusTone.color)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Spacer()
                Button(TranslationL10n.text("Cancel"), action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button(TranslationL10n.text("Save")) {
                    submit()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
    }

    @ViewBuilder
    private func field<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            TranslationModalFieldLabel(text: title)
            content()
        }
    }

    private func submit() {
        let trimmedBaseURL = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedAPIKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !trimmedBaseURL.isEmpty else {
            setStatus(TranslationL10n.text("Fill API Base URL before saving."), .error)
            return
        }
        guard (try? TranslationProviderBaseURLPolicy.validate(trimmedBaseURL)) != nil else {
            setStatus(TranslationProviderBaseURLPolicy.errorMessage(for: trimmedBaseURL), .error)
            return
        }
        guard !trimmedModel.isEmpty else {
            setStatus(TranslationL10n.text("Fill Model before saving."), .error)
            return
        }
        guard snapshot.hasStoredAPIKey || !trimmedAPIKey.isEmpty else {
            setStatus(TranslationL10n.text("Paste API Key before saving."), .error)
            return
        }

        onSave(TranslationAISettingsInput(
            providerName: providerName,
            baseURL: trimmedBaseURL,
            model: trimmedModel,
            apiKey: trimmedAPIKey
        ))
    }

    private func setStatus(_ message: String, _ tone: TranslationFormStatusTone) {
        statusMessage = message
        statusTone = tone
    }
}
