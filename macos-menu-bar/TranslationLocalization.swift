import Foundation

enum TranslationL10n {
    private static var resourceRootOverride: URL?

    static func text(_ key: String) -> String {
        text(key, in: .main)
    }

    static func text(_ key: String, localeIdentifier: String) -> String {
        let bundle = Bundle.main
        let resolvedIdentifier = bundle.localizations.first {
            $0.caseInsensitiveCompare(localeIdentifier) == .orderedSame
        } ?? localeIdentifier
        let root = resourceRootOverride ?? bundle.resourceURL
        guard let root else {
            return key
        }
        let localizationDirectory = ((try? FileManager.default.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: nil
        )) ?? []).first { url in
            url.pathExtension.caseInsensitiveCompare("lproj") == .orderedSame
                && url.deletingPathExtension().lastPathComponent.caseInsensitiveCompare(resolvedIdentifier) == .orderedSame
        }
        guard let localizationDirectory,
              let localizedBundle = Bundle(url: localizationDirectory)
        else {
            return key
        }
        return text(key, in: localizedBundle)
    }

    static func format(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: text(key), locale: Locale.current, arguments: arguments)
    }

    private static func text(_ key: String, in bundle: Bundle) -> String {
        bundle.localizedString(forKey: key, value: key, table: nil)
    }

    static func setResourceRootForTesting(_ url: URL?) {
        resourceRootOverride = url
    }
}
