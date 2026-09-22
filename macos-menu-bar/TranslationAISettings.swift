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

    func requiresNewAPIKey(for proposedBaseURL: String) -> Bool {
        guard
            let currentOrigin = try? TranslationProviderBaseURLPolicy.validate(settings.baseURL).originIdentifier,
            let proposedOrigin = try? TranslationProviderBaseURLPolicy.validate(proposedBaseURL).originIdentifier
        else {
            return true
        }
        return currentOrigin != proposedOrigin
    }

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
    case apiKeyRequiredForProviderChange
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
        case .apiKeyRequiredForProviderChange:
            return TranslationL10n.text("Paste a new API Key when changing the provider origin.")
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
        guard let baseURLValidation = try? TranslationProviderBaseURLPolicy.validate(baseURL) else {
            throw TranslationAISettingsError.invalidBaseURL(baseURL)
        }
        guard !model.isEmpty else {
            throw TranslationAISettingsError.missingModel
        }

        let currentOrigin = try? TranslationProviderBaseURLPolicy.validate(current.baseURL).originIdentifier
        let originChanged = currentOrigin != baseURLValidation.originIdentifier
        if originChanged, apiKey.isEmpty {
            throw TranslationAISettingsError.apiKeyRequiredForProviderChange
        }

        var settingsSecretReference = secretReference
        var stagedSecretReference: String?
        if apiKey.isEmpty {
            guard try hasAPIKey(reference: secretReference) else {
                throw TranslationAISettingsError.missingAPIKey
            }
        } else {
            let newReference = Self.makeSecretReference()
            try credentialStore.saveSecret(apiKey, reference: newReference)
            settingsSecretReference = newReference
            stagedSecretReference = newReference
        }

        let settings = TranslationAISettings(
            version: 1,
            providerName: providerName.isEmpty ? TranslationAISettings.default.providerName : providerName,
            baseURL: baseURL,
            model: model,
            secretReference: settingsSecretReference
        )
        do {
            try save(settings)
        } catch {
            if let stagedSecretReference {
                try? credentialStore.delete(reference: stagedSecretReference)
            }
            throw error
        }

        if stagedSecretReference != nil, secretReference != settingsSecretReference {
            try? credentialStore.delete(reference: secretReference)
        }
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
            var unconfiguredSettings = TranslationAISettings.default
            unconfiguredSettings.secretReference = Self.makeSecretReference()
            return unconfiguredSettings
        }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw TranslationAISettingsError.corruptSettings(url)
        }

        do {
            return try decoder.decode(TranslationAISettings.self, from: data)
        } catch {
            do {
                let backupURL = try TranslationPersistenceRecovery.quarantineCorruptFile(
                    at: url,
                    fileManager: fileManager
                )
                var recoveredSettings = TranslationAISettings.default
                recoveredSettings.secretReference = Self.makeSecretReference()
                try save(recoveredSettings)
                TranslationPersistenceAlert.reportCorruptFileRecovery(
                    context: TranslationL10n.text("Translation AI Settings"),
                    backupURL: backupURL
                )
                return recoveredSettings
            } catch {
                throw TranslationAISettingsError.corruptSettings(url)
            }
        }
    }

    private func save(_ settings: TranslationAISettings) throws {
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(settings).write(to: url, options: .atomic)
        try? fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private static func makeSecretReference() -> String {
        "translation-ai-api-key-\(UUID().uuidString.lowercased())"
    }
}

enum TranslationAISettingsPanel {
    static func run(snapshot: TranslationAISettingsSnapshot) -> TranslationAISettingsInput? {
        var result: TranslationAISettingsInput?
        let form = TranslationAISettingsFormModel(snapshot: snapshot)
        let response = TranslationGlassModalHost.runModal(width: 520, fallbackHeight: 470, title: TranslationL10n.text("Translation AI Settings")) {
            TranslationAISettingsPanelView(snapshot: snapshot, form: form) { input in
                result = input
                NSApp.stopModal(withCode: .OK)
            } onCancel: {
                NSApp.stopModal(withCode: .cancel)
            }
        }
        return response == .OK ? result : nil
    }
}

final class TranslationAISettingsFormModel: ObservableObject {
    @Published var providerName: String
    @Published var baseURL: String
    @Published var model: String
    @Published var apiKey: String
    @Published var statusMessage: String
    @Published var statusTone: TranslationFormStatusTone

    init(snapshot: TranslationAISettingsSnapshot) {
        providerName = snapshot.settings.providerName
        baseURL = snapshot.settings.baseURL
        model = snapshot.settings.model
        apiKey = ""
        statusMessage = ""
        statusTone = .neutral
    }
}

struct TranslationAISettingsPanelView: View {
    let snapshot: TranslationAISettingsSnapshot
    @ObservedObject var form: TranslationAISettingsFormModel
    let onSave: (TranslationAISettingsInput) -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    TranslationModalHeader(
                        icon: "sparkles",
                        title: TranslationL10n.text("Translation AI"),
                        message: TranslationL10n.text("Configure the OpenAI-compatible provider used by translation.")
                    )

                    fields

                    if !form.statusMessage.isEmpty {
                        Text(form.statusMessage)
                            .font(.system(size: 12))
                            .foregroundStyle(form.statusTone.color)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(22)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(idealHeight: 390)

            Divider()
            HStack {
                Spacer()
                Button(TranslationL10n.text("Cancel"), action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button(TranslationL10n.text("Save")) {
                    submit()
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 14)
        }
    }

    private var fields: some View {
        VStack(alignment: .leading, spacing: 12) {
            field(TranslationL10n.text("Provider Name")) {
                TextField(TranslationL10n.text("Translation AI"), text: $form.providerName)
                    .textFieldStyle(.roundedBorder)
            }
            field(TranslationL10n.text("API Base URL")) {
                TextField("https://api.openai.com/v1", text: $form.baseURL)
                    .textFieldStyle(.roundedBorder)
            }
            if let warning = TranslationProviderBaseURLPolicy.warningMessage(for: form.baseURL) {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                    Text(warning)
                }
                .font(.system(size: 12))
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
            }
            field(TranslationL10n.text("Model")) {
                TextField("gpt-4o-mini", text: $form.model)
                    .textFieldStyle(.roundedBorder)
            }
            field(TranslationL10n.text("API Key")) {
                SecureField(
                    snapshot.hasStoredAPIKey && !requiresNewAPIKey
                        ? TranslationL10n.text("Leave blank to keep stored key")
                        : TranslationL10n.text("Paste API key"),
                    text: $form.apiKey
                )
                .textFieldStyle(.roundedBorder)
            }
        }
    }

    private var requiresNewAPIKey: Bool {
        snapshot.requiresNewAPIKey(for: form.baseURL)
    }

    @ViewBuilder
    private func field<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            TranslationModalFieldLabel(text: title)
            content()
        }
    }

    private func submit() {
        let trimmedBaseURL = form.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedModel = form.model.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedAPIKey = form.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)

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
        guard !snapshot.requiresNewAPIKey(for: trimmedBaseURL) || !trimmedAPIKey.isEmpty else {
            setStatus(TranslationL10n.text("Paste a new API Key when changing the provider origin."), .error)
            return
        }
        guard snapshot.hasStoredAPIKey || !trimmedAPIKey.isEmpty else {
            setStatus(TranslationL10n.text("Paste API Key before saving."), .error)
            return
        }

        onSave(TranslationAISettingsInput(
            providerName: form.providerName,
            baseURL: trimmedBaseURL,
            model: trimmedModel,
            apiKey: trimmedAPIKey
        ))
    }

    private func setStatus(_ message: String, _ tone: TranslationFormStatusTone) {
        form.statusMessage = message
        form.statusTone = tone
    }
}
