import Combine
import Foundation

struct TranslationHistoryRecord: Identifiable, Codable, Equatable {
    let id: UUID
    let sourceText: String
    let translatedText: String
    let providerName: String
    let sourceLanguageLabel: String
    let inputSource: TranslationAIInputSource
    let createdAt: Date

    init(
        id: UUID = UUID(),
        sourceText: String,
        translatedText: String,
        providerName: String,
        sourceLanguageLabel: String,
        inputSource: TranslationAIInputSource = .manual,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.sourceText = sourceText
        self.translatedText = translatedText
        self.providerName = providerName
        self.sourceLanguageLabel = sourceLanguageLabel
        self.inputSource = inputSource
        self.createdAt = createdAt
    }

    var displayActionTitle: String {
        TranslationL10n.text("Translate")
    }

    var displayResultTitle: String {
        TranslationL10n.text("Translation")
    }
}

final class TranslationHistoryStore {
    private struct Payload: Codable {
        var records: [TranslationHistoryRecord]
    }

    private let maxStoredRecords = 300
    private let fileManager = FileManager.default
    private let environment: [String: String]
    private let encoder: JSONEncoder
    private let decoder = JSONDecoder()
    private let saveQueue = DispatchQueue(label: "translation.history", qos: .utility)
    private let stateLock = NSLock()
    private var saveBlockedByUnreadableHistory = false

    private var historyURL: URL {
        TranslationDataRoot.currentURL(environment: environment)
            .appendingPathComponent("translation_history.json")
    }

    init(environment: [String: String] = ProcessInfo.processInfo.environment) {
        self.environment = environment

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        self.encoder = encoder
        decoder.dateDecodingStrategy = .iso8601
    }

    func load() -> [TranslationHistoryRecord] {
        guard fileManager.fileExists(atPath: historyURL.path) else {
            setSaveBlocked(false)
            return []
        }

        let data: Data
        do {
            data = try Data(contentsOf: historyURL)
        } catch {
            setSaveBlocked(true)
            TranslationPersistenceAlert.reportLoadFailure(
                context: TranslationL10n.text("Translation History"),
                error: error
            )
            return []
        }

        if let payload = try? decoder.decode(Payload.self, from: data) {
            setSaveBlocked(false)
            return Array(payload.records.prefix(maxStoredRecords))
        }

        if let records = try? decoder.decode([TranslationHistoryRecord].self, from: data) {
            setSaveBlocked(false)
            return Array(records.prefix(maxStoredRecords))
        }

        do {
            let backupURL = try TranslationPersistenceRecovery.quarantineCorruptFile(
                at: historyURL,
                fileManager: fileManager
            )
            setSaveBlocked(false)
            TranslationPersistenceAlert.reportCorruptFileRecovery(
                context: TranslationL10n.text("Translation History"),
                backupURL: backupURL
            )
        } catch {
            setSaveBlocked(true)
            TranslationPersistenceAlert.reportLoadFailure(
                context: TranslationL10n.text("Translation History"),
                error: error
            )
        }
        return []
    }

    func save(_ records: [TranslationHistoryRecord]) {
        guard !isSaveBlocked else {
            TranslationPersistenceAlert.reportSaveFailure(
                context: TranslationL10n.text("Translation History"),
                error: TranslationHistoryPersistenceError.unreadableExistingFile
            )
            return
        }

        let storedRecords = Array(records.prefix(maxStoredRecords))
        let targetURL = historyURL
        saveQueue.async { [fileManager, targetURL, encoder] in
            do {
                try fileManager.createDirectory(at: targetURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                let data = try encoder.encode(Payload(records: storedRecords))
                try data.write(to: targetURL, options: .atomic)
                try? fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: targetURL.path)
            } catch {
                TranslationPersistenceAlert.reportSaveFailure(context: TranslationL10n.text("Translation History"), error: error)
            }
        }
    }

    func flush() {
        saveQueue.sync {}
    }

    private var isSaveBlocked: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return saveBlockedByUnreadableHistory
    }

    private func setSaveBlocked(_ blocked: Bool) {
        stateLock.lock()
        saveBlockedByUnreadableHistory = blocked
        stateLock.unlock()
    }
}

private enum TranslationHistoryPersistenceError: LocalizedError {
    case unreadableExistingFile

    var errorDescription: String? {
        TranslationL10n.text("The existing history file could not be read or preserved, so it was not overwritten.")
    }
}
