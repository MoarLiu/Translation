import Foundation

struct TranslationAIProviderConfiguration {
    var name: String
    var baseURL: String
    var apiKey: String
    var model: String
}

enum TranslationAIProviderError: LocalizedError {
    case unavailable
    case noProviderConfigured
    case missingBaseURL(String)
    case invalidBaseURL(String, String)
    case missingAPIKey(String)
    case missingModel

    var errorDescription: String? {
        switch self {
        case .unavailable:
            return TranslationL10n.text("Translation AI is unavailable. Open AI Settings and configure a provider.")
        case .noProviderConfigured:
            return TranslationL10n.text("No AI provider is configured. Open AI Settings and add one first.")
        case .missingBaseURL(let profileName):
            return TranslationL10n.format("\"%@\" is missing an API Base URL. Open AI Settings and try again.", profileName)
        case .invalidBaseURL(let profileName, let value):
            return TranslationL10n.format("\"%@\" has an invalid API Base URL: %@", profileName, TranslationProviderBaseURLPolicy.errorMessage(for: value))
        case .missingAPIKey(let profileName):
            return TranslationL10n.format("\"%@\" is missing an API Key. Open AI Settings and try again.", profileName)
        case .missingModel:
            return TranslationL10n.text("Translation AI is missing a model. Open AI Settings and try again.")
        }
    }
}

private enum TranslationAIRequestError: LocalizedError {
    case invalidBaseURL(String)
    case invalidResponse
    case requestFailed(Int, String)
    case emptyResponse
    case inputTooLarge(Int)
    case requestBodyTooLarge(Int)
    case responseTooLarge(Int)
    case structureMarkersChanged

    var errorDescription: String? {
        switch self {
        case .invalidBaseURL(let value):
            return TranslationProviderBaseURLPolicy.errorMessage(for: value)
        case .invalidResponse:
            return TranslationL10n.text("The provider returned an unrecognized response.")
        case .requestFailed(let status, let message) where status == 429:
            return message.isEmpty
                ? TranslationL10n.text("The provider request was rate-limited. Try again later.")
                : TranslationL10n.format("The provider request was rate-limited. Try again later: %@", message)
        case .requestFailed(let status, let message):
            if message.isEmpty {
                return TranslationL10n.format("Provider request failed: HTTP %d.", status)
            }
            return TranslationL10n.format("Provider request failed: HTTP %d, %@.", status, message)
        case .emptyResponse:
            return TranslationL10n.text("The provider returned no text.")
        case .inputTooLarge(let maximumBytes):
            return TranslationL10n.format("The source text is too large. Keep it under %d KB.", maximumBytes / 1024)
        case .requestBodyTooLarge(let maximumBytes):
            return TranslationL10n.format("The protected translation request is too large. Keep it under %d KB.", maximumBytes / 1024)
        case .responseTooLarge(let maximumBytes):
            return TranslationL10n.format("The provider response exceeded the %d KB safety limit.", maximumBytes / 1024)
        case .structureMarkersChanged:
            return TranslationL10n.text("The provider changed protected line-break markers, so the translation was rejected to prevent structure loss.")
        }
    }
}

struct TranslationAIChatMessage: Equatable, Codable {
    enum Role: String, Codable {
        case user
        case assistant
        case system
    }

    var role: Role
    var text: String
}

enum TranslationAIInputSource: String, Codable, Equatable, CaseIterable {
    case selection
    case clipboard
    case manual

    var title: String {
        switch self {
        case .selection:
            return TranslationL10n.text("Selected Text")
        case .clipboard:
            return TranslationL10n.text("Clipboard")
        case .manual:
            return TranslationL10n.text("Manual")
        }
    }
}

final class TranslationAIService {
    typealias ProviderResolver = () throws -> TranslationAIProviderConfiguration
    typealias ProviderDisplayNameResolver = () -> String

    static let maximumInputBytes = 64 * 1024
    static let maximumRequestBodyBytes = 1024 * 1024
    static let maximumResponseBytes = 1024 * 1024
    static let requestTimeout: TimeInterval = 60

    private enum CompletionEndpoint: String {
        case responses
        case chatCompletions = "chat/completions"
    }

    private struct EndpointCacheKey: Hashable {
        var baseURL: String
        var model: String
        var endpoint: String
    }

    private struct ProviderEndpointPreferenceKey: Hashable {
        var baseURL: String
        var model: String
    }

    private let providerResolver: ProviderResolver
    private let providerDisplayNameResolver: ProviderDisplayNameResolver?
    private let urlSession: URLSession
    private let endpointCacheLock = NSLock()
    private var endpointURLCache: [EndpointCacheKey: URL] = [:]
    private var endpointPreferenceCache: [ProviderEndpointPreferenceKey: CompletionEndpoint] = [:]

    init(
        providerResolver: @escaping ProviderResolver,
        providerDisplayNameResolver: ProviderDisplayNameResolver? = nil,
        urlSession: URLSession = .shared
    ) {
        self.providerResolver = providerResolver
        self.providerDisplayNameResolver = providerDisplayNameResolver
        self.urlSession = urlSession
    }

    func providerDisplayName() -> String {
        if let providerDisplayNameResolver {
            return providerDisplayNameResolver()
        }
        return (try? providerResolver().name) ?? TranslationL10n.text("Translation AI")
    }

    func testConnection() async throws -> String {
        let provider = try providerResolver()
        _ = try await complete(
            provider: provider,
            systemPrompt: "Reply with OK only.",
            messages: [TranslationAIChatMessage(role: .user, text: "Ping")]
        )
        return "\(provider.name) · \(provider.model)"
    }

    func translate(text: String) async throws -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return ""
        }
        guard text.utf8.count <= Self.maximumInputBytes else {
            throw TranslationAIRequestError.inputTooLarge(Self.maximumInputBytes)
        }

        let provider = try providerResolver()
        let structure = TranslationStructureProtection.protect(text)
        let systemPrompt = """
        You are a precise translation engine. If the source text is mostly Chinese, translate it into natural English. Otherwise translate it into natural Simplified Chinese.

        The source text may contain protected line-break markers such as <<<TRANSLATION_LINE_BREAK_...>>>.
        Preserve every protected marker exactly once, in the same order, without translating, deleting, merging, splitting, quoting, or wrapping it.
        Keep visible structure around each marker unchanged, including blank lines, list markers, Markdown prefixes, and indentation.
        Translate only the natural-language content.
        Return only the translated text, with no explanation.
        """
        let messages = [TranslationAIChatMessage(role: .user, text: structure.protectedText)]
        let translated = try await complete(provider: provider, systemPrompt: systemPrompt, messages: messages)
        return try structure.restore(translated)
    }

    private func complete(provider: TranslationAIProviderConfiguration, systemPrompt: String, messages: [TranslationAIChatMessage]) async throws -> String {
        let preferenceKey = ProviderEndpointPreferenceKey(
            baseURL: provider.baseURL.trimmingCharacters(in: .whitespacesAndNewlines),
            model: provider.model.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        if cachedCompletionEndpoint(for: preferenceKey) == .chatCompletions {
            do {
                let text = try await completeWithChatCompletionsAPI(provider: provider, systemPrompt: systemPrompt, messages: messages)
                rememberCompletionEndpoint(.chatCompletions, for: preferenceKey)
                return text
            } catch let error as TranslationAIRequestError {
                if case .requestFailed(let status, _) = error,
                   Self.shouldFallbackToResponses(forHTTPStatus: status) {
                    return try await completeWithResponsesAndRemember(provider: provider, systemPrompt: systemPrompt, messages: messages, preferenceKey: preferenceKey)
                }
                throw error
            }
        }

        do {
            return try await completeWithResponsesAndRemember(provider: provider, systemPrompt: systemPrompt, messages: messages, preferenceKey: preferenceKey)
        } catch let error as TranslationAIRequestError {
            switch error {
            case .requestFailed(let status, _):
                guard Self.shouldFallbackToChatCompletions(forHTTPStatus: status) else {
                    throw error
                }
                let text = try await completeWithChatCompletionsAPI(provider: provider, systemPrompt: systemPrompt, messages: messages)
                rememberCompletionEndpoint(.chatCompletions, for: preferenceKey)
                return text
            default:
                throw error
            }
        }
    }

    private func completeWithResponsesAndRemember(
        provider: TranslationAIProviderConfiguration,
        systemPrompt: String,
        messages: [TranslationAIChatMessage],
        preferenceKey: ProviderEndpointPreferenceKey
    ) async throws -> String {
        let text = try await completeWithResponsesAPI(provider: provider, systemPrompt: systemPrompt, messages: messages)
        rememberCompletionEndpoint(.responses, for: preferenceKey)
        return text
    }

    private func completeWithResponsesAPI(provider: TranslationAIProviderConfiguration, systemPrompt: String, messages: [TranslationAIChatMessage]) async throws -> String {
        let input = messages.map { message -> [String: String] in
            [
                "role": message.role.rawValue,
                "content": message.text
            ]
        }
        let body: [String: Any] = [
            "model": provider.model,
            "instructions": systemPrompt,
            "input": input
        ]
        return try await complete(body: body, provider: provider, endpoint: CompletionEndpoint.responses.rawValue)
    }

    private func completeWithChatCompletionsAPI(provider: TranslationAIProviderConfiguration, systemPrompt: String, messages: [TranslationAIChatMessage]) async throws -> String {
        let chatMessages: [[String: String]] = [["role": "system", "content": systemPrompt]]
            + messages.map { ["role": $0.role.rawValue, "content": $0.text] }
        let body: [String: Any] = [
            "model": provider.model,
            "messages": chatMessages
        ]
        return try await complete(body: body, provider: provider, endpoint: CompletionEndpoint.chatCompletions.rawValue)
    }

    private func complete(body: [String: Any], provider: TranslationAIProviderConfiguration, endpoint: String) async throws -> String {
        let urls = try endpointURLs(for: provider, endpoint: endpoint)
        let cacheKey = EndpointCacheKey(
            baseURL: provider.baseURL.trimmingCharacters(in: .whitespacesAndNewlines),
            model: provider.model.trimmingCharacters(in: .whitespacesAndNewlines),
            endpoint: endpoint
        )
        let orderedURLs = orderedEndpointURLs(urls, cacheKey: cacheKey)
        var lastError: Error?

        for url in orderedURLs {
            do {
                let data = try await postJSON(body, to: url, apiKey: provider.apiKey)
                let text = try extractText(from: data)
                rememberSuccessfulEndpointURL(url, cacheKey: cacheKey)
                return text
            } catch let error as TranslationAIRequestError {
                if case .requestFailed(let status, _) = error,
                   Self.shouldTryNextEndpointCandidate(forHTTPStatus: status) {
                    lastError = error
                    continue
                }
                throw error
            } catch {
                throw error
            }
        }

        throw lastError ?? TranslationAIRequestError.invalidResponse
    }

    private func orderedEndpointURLs(_ urls: [URL], cacheKey: EndpointCacheKey) -> [URL] {
        endpointCacheLock.lock()
        let cachedURL = endpointURLCache[cacheKey]
        endpointCacheLock.unlock()
        guard let cachedURL, urls.contains(cachedURL) else {
            return urls
        }
        return [cachedURL] + urls.filter { $0 != cachedURL }
    }

    private func rememberSuccessfulEndpointURL(_ url: URL, cacheKey: EndpointCacheKey) {
        endpointCacheLock.lock()
        endpointURLCache[cacheKey] = url
        endpointCacheLock.unlock()
    }

    private func cachedCompletionEndpoint(for cacheKey: ProviderEndpointPreferenceKey) -> CompletionEndpoint? {
        endpointCacheLock.lock()
        let endpoint = endpointPreferenceCache[cacheKey]
        endpointCacheLock.unlock()
        return endpoint
    }

    private func rememberCompletionEndpoint(_ endpoint: CompletionEndpoint, for cacheKey: ProviderEndpointPreferenceKey) {
        endpointCacheLock.lock()
        endpointPreferenceCache[cacheKey] = endpoint
        endpointCacheLock.unlock()
    }

    private func endpointURLs(for provider: TranslationAIProviderConfiguration, endpoint: String) throws -> [URL] {
        let trimmed = provider.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let baseURL = try? TranslationProviderBaseURLPolicy.validate(trimmed).url else {
            throw TranslationAIRequestError.invalidBaseURL(trimmed)
        }

        let normalizedEndpoint = endpoint.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let existingPath = baseURL.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if existingPath.hasSuffix(normalizedEndpoint) {
            return [baseURL]
        }

        var candidates: [URL] = []
        if existingPath.isEmpty {
            candidates.append(baseURL.appendingPathComponent("v1").appendingPathComponent(normalizedEndpoint))
        } else if !existingPath.hasSuffix("v1") && !existingPath.contains("/v1/") {
            candidates.append(baseURL.appendingPathComponent("v1").appendingPathComponent(normalizedEndpoint))
        }

        candidates.append(baseURL.appendingPathComponent(normalizedEndpoint))
        return Self.deduplicated(candidates)
    }

    private func postJSON(_ body: [String: Any], to url: URL, apiKey: String) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = Self.requestTimeout
        let requestBody = try JSONSerialization.data(withJSONObject: body, options: [])
        guard requestBody.count <= Self.maximumRequestBodyBytes else {
            throw TranslationAIRequestError.requestBodyTooLarge(Self.maximumRequestBodyBytes)
        }
        request.httpBody = requestBody

        let (bytes, response) = try await urlSession.bytes(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw TranslationAIRequestError.invalidResponse
        }

        if Self.shouldTryNextEndpointCandidate(forHTTPStatus: httpResponse.statusCode) {
            bytes.task.cancel()
            throw TranslationAIRequestError.requestFailed(httpResponse.statusCode, "")
        }

        if httpResponse.expectedContentLength > Int64(Self.maximumResponseBytes) {
            bytes.task.cancel()
            throw TranslationAIRequestError.responseTooLarge(Self.maximumResponseBytes)
        }

        var data = Data()
        if httpResponse.expectedContentLength > 0 {
            data.reserveCapacity(min(Int(httpResponse.expectedContentLength), Self.maximumResponseBytes))
        }
        for try await byte in bytes {
            if data.count >= Self.maximumResponseBytes {
                bytes.task.cancel()
                throw TranslationAIRequestError.responseTooLarge(Self.maximumResponseBytes)
            }
            data.append(byte)
        }

        guard (200..<300).contains(httpResponse.statusCode) else {
            throw TranslationAIRequestError.requestFailed(httpResponse.statusCode, Self.errorMessage(from: data))
        }

        return data
    }

    private func extractText(from data: Data) throws -> String {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw TranslationAIRequestError.invalidResponse
        }

        if let outputText = object["output_text"] as? String {
            let trimmed = outputText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return outputText
            }
        }

        if let output = object["output"] as? [[String: Any]] {
            let parts = output.flatMap { item -> [String] in
                guard let content = item["content"] as? [[String: Any]] else {
                    return []
                }
                return content.compactMap { contentItem in
                    (contentItem["text"] as? String)
                        ?? (contentItem["output_text"] as? String)
                }
            }
            let text = parts.joined(separator: "\n")
            if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return text
            }
        }

        if let choices = object["choices"] as? [[String: Any]],
           let first = choices.first,
           let message = first["message"] as? [String: Any],
           let content = message["content"] as? String {
            let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return content
            }
        }

        throw TranslationAIRequestError.emptyResponse
    }

    private static func shouldFallbackToChatCompletions(forHTTPStatus status: Int) -> Bool {
        status == 404 || status == 405
    }

    private static func shouldFallbackToResponses(forHTTPStatus status: Int) -> Bool {
        status == 404 || status == 405
    }

    private static func shouldTryNextEndpointCandidate(forHTTPStatus status: Int) -> Bool {
        status == 404 || status == 405
    }

    private static func deduplicated(_ urls: [URL]) -> [URL] {
        var seen = Set<String>()
        var output: [URL] = []
        for url in urls {
            let key = url.absoluteString
            guard !seen.contains(key) else {
                continue
            }
            seen.insert(key)
            output.append(url)
        }
        return output
    }

    private static func errorMessage(from data: Data) -> String {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        }

        if let error = object["error"] as? [String: Any] {
            return (error["message"] as? String) ?? String(describing: error)
        }

        if let message = object["message"] as? String {
            return message
        }

        return ""
    }
}

private struct TranslationStructureProtection {
    let protectedText: String
    private let lineBreaks: [(token: String, value: String)]
    private let tokenPrefix: String

    static func protect(_ text: String) -> TranslationStructureProtection {
        var output = ""
        var lineBreaks: [(token: String, value: String)] = []
        let tokenPrefix = uniqueLineBreakTokenPrefix(for: text)
        var index = text.startIndex

        while index < text.endIndex {
            let character = text[index]

            if character == "\r" {
                let nextIndex = text.index(after: index)
                let lineBreak: String
                if nextIndex < text.endIndex, text[nextIndex] == "\n" {
                    lineBreak = "\r\n"
                    index = text.index(after: nextIndex)
                } else {
                    lineBreak = "\r"
                    index = nextIndex
                }

                let token = "\(tokenPrefix)\(String(format: "%04d", lineBreaks.count))>>>"
                output += token
                lineBreaks.append((token, lineBreak))
                continue
            }

            if character == "\n" {
                let token = "\(tokenPrefix)\(String(format: "%04d", lineBreaks.count))>>>"
                output += token
                lineBreaks.append((token, "\n"))
                index = text.index(after: index)
                continue
            }

            output.append(character)
            index = text.index(after: index)
        }

        return TranslationStructureProtection(protectedText: output, lineBreaks: lineBreaks, tokenPrefix: tokenPrefix)
    }

    func restore(_ translatedText: String) throws -> String {
        guard !lineBreaks.isEmpty else {
            return translatedText
        }

        var foundTokens: [String] = []
        var searchStart = translatedText.startIndex
        while searchStart < translatedText.endIndex,
              let prefixRange = translatedText.range(
                  of: tokenPrefix,
                  range: searchStart..<translatedText.endIndex
              ) {
            guard let suffixRange = translatedText.range(
                of: ">>>",
                range: prefixRange.upperBound..<translatedText.endIndex
            ) else {
                throw TranslationAIRequestError.structureMarkersChanged
            }
            foundTokens.append(String(translatedText[prefixRange.lowerBound..<suffixRange.upperBound]))
            searchStart = suffixRange.upperBound
        }

        let expectedTokens = lineBreaks.map(\.token)
        guard foundTokens == expectedTokens else {
            throw TranslationAIRequestError.structureMarkersChanged
        }

        var output = translatedText
        for lineBreak in lineBreaks {
            output = output.replacingOccurrences(of: lineBreak.token, with: lineBreak.value)
        }
        return output
    }

    private static func uniqueLineBreakTokenPrefix(for text: String) -> String {
        for _ in 0..<8 {
            let nonce = UUID().uuidString.replacingOccurrences(of: "-", with: "")
            let prefix = "<<<TRANSLATION_LINE_BREAK_\(nonce)_"
            if !text.contains(prefix) {
                return prefix
            }
        }

        return "<<<TRANSLATION_LINE_BREAK_FALLBACK_"
    }
}
