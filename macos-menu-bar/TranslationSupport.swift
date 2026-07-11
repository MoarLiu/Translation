import AppKit
import Foundation

enum TranslationDataRoot {
    static func homeDirectory(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        URL(fileURLWithPath: environment["HOME"] ?? NSHomeDirectory(), isDirectory: true)
            .standardizedFileURL
    }

    static func currentURL(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        homeDirectory(environment: environment)
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Application Support", isDirectory: true)
            .appendingPathComponent("Translation", isDirectory: true)
            .standardizedFileURL
    }
}

protocol TranslationCredentialStoring {
    func secret(reference: String) throws -> String?
    func saveSecret(_ secret: String, reference: String) throws
    func delete(reference: String) throws
}

final class TranslationLocalCredentialStore: TranslationCredentialStoring {
    private struct Document: Codable, Equatable {
        var secrets: [String: String]

        static let empty = Document(secrets: [:])
    }

    private let fileManager: FileManager
    private let environment: [String: String]
    private let fileName: String
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private let lock = NSRecursiveLock()

    init(
        fileName: String,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        fileManager: FileManager = .default
    ) {
        self.fileName = fileName
        self.environment = environment
        self.fileManager = fileManager
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    }

    var url: URL {
        TranslationDataRoot.currentURL(environment: environment).appendingPathComponent(fileName)
    }

    func secret(reference: String) throws -> String? {
        lock.lock()
        defer { lock.unlock() }
        return try load().secrets[reference]
    }

    func saveSecret(_ secret: String, reference: String) throws {
        lock.lock()
        defer { lock.unlock() }
        var document = try load()
        document.secrets[reference] = secret
        try save(document)
    }

    func delete(reference: String) throws {
        lock.lock()
        defer { lock.unlock() }
        var document = try load()
        document.secrets.removeValue(forKey: reference)
        try save(document)
    }

    private func load() throws -> Document {
        guard fileManager.fileExists(atPath: url.path) else {
            return .empty
        }

        let data = try Data(contentsOf: url)
        do {
            return try decoder.decode(Document.self, from: data)
        } catch {
            let backupURL = try TranslationPersistenceRecovery.quarantineCorruptFile(
                at: url,
                fileManager: fileManager
            )
            TranslationPersistenceAlert.reportCorruptFileRecovery(
                context: TranslationL10n.text("Translation AI Credentials"),
                backupURL: backupURL
            )
            return .empty
        }
    }

    private func save(_ document: Document) throws {
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(document).write(to: url, options: .atomic)
        try? fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

enum TranslationPersistenceRecovery {
    static func quarantineCorruptFile(at url: URL, fileManager: FileManager = .default) throws -> URL {
        let backupName = "\(url.lastPathComponent).corrupt-\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString).backup"
        let backupURL = url.deletingLastPathComponent().appendingPathComponent(backupName)
        try fileManager.moveItem(at: url, to: backupURL)
        return backupURL
    }
}

enum TranslationPersistenceAlert {
    static func reportSaveFailure(context: String, error: Error) {
        guard !isSuppressed else { return }
        DispatchQueue.main.async {
            TranslationNonBlockingAlert.present(
                messageText: TranslationL10n.format("%@ save failed", context),
                informativeText: error.localizedDescription,
                tone: .warning
            )
        }
    }

    static func reportLoadFailure(context: String, error: Error) {
        guard !isSuppressed else { return }
        DispatchQueue.main.async {
            TranslationNonBlockingAlert.present(
                messageText: TranslationL10n.format("%@ load failed", context),
                informativeText: error.localizedDescription,
                tone: .warning
            )
        }
    }

    static func reportCorruptFileRecovery(context: String, backupURL: URL) {
        guard !isSuppressed else { return }
        DispatchQueue.main.async {
            TranslationNonBlockingAlert.present(
                messageText: TranslationL10n.format("%@ was reset after file corruption", context),
                informativeText: TranslationL10n.format("The original file was preserved at: %@", backupURL.path),
                tone: .warning
            )
        }
    }

    private static var isSuppressed: Bool {
        ProcessInfo.processInfo.environment["TRANSLATION_SUPPRESS_PERSISTENCE_ALERTS"] == "1"
    }
}
