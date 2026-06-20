import Foundation

enum TranslationL10n {
    private static let bundle: Bundle = {
        findResourceBundle() ?? .main
    }()

    private static let resourceBundleDirectoryName = "Translation_TranslationCore.bundle"

    static func text(_ key: String) -> String {
        text(key, in: bundle)
    }

    static func text(_ key: String, localeIdentifier: String) -> String {
        guard
            let path = bundle.path(forResource: localeIdentifier, ofType: "lproj"),
            let localizedBundle = Bundle(path: path)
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

    private static func findResourceBundle() -> Bundle? {
        var candidates: [URL] = []

        if let resourceURL = Bundle.main.resourceURL {
            candidates.append(resourceURL.appendingPathComponent(resourceBundleDirectoryName))
        }
        candidates.append(Bundle.main.bundleURL.appendingPathComponent(resourceBundleDirectoryName))

        if let executableURL = Bundle.main.executableURL {
            var directory = executableURL.deletingLastPathComponent()
            for _ in 0..<8 {
                candidates.append(directory.appendingPathComponent(resourceBundleDirectoryName))
                candidates.append(directory.appendingPathComponent("Resources").appendingPathComponent(resourceBundleDirectoryName))
                directory.deleteLastPathComponent()
            }
        }

        for bundle in Bundle.allBundles + Bundle.allFrameworks {
            if let resourceURL = bundle.resourceURL {
                candidates.append(resourceURL.appendingPathComponent(resourceBundleDirectoryName))
            }
            candidates.append(bundle.bundleURL.appendingPathComponent(resourceBundleDirectoryName))
        }

        var seen = Set<String>()
        for candidate in candidates {
            let path = candidate.standardizedFileURL.path
            guard seen.insert(path).inserted else {
                continue
            }
            if let bundle = Bundle(url: candidate) {
                return bundle
            }
        }

        return nil
    }
}
