import Foundation

public enum CloudLLMError: LocalizedError, Sendable {
    case unsupportedProvider(LLMProvider)
    case missingAPIKey(KeychainService.KeyName)
    case invalidURL(String)
    case httpError(statusCode: Int, body: String)
    case invalidResponse
    case emptyContent

    public var errorDescription: String? {
        switch self {
        case .unsupportedProvider(let provider):
            return "Provider \(provider.shortName) is not supported by CloudLLMService."
        case .missingAPIKey(let key):
            return "Missing \(key.displayName). Add it in Settings."
        case .invalidURL(let url):
            return "Invalid endpoint URL: \(url)"
        case .httpError(let code, let body):
            let snippet = String(body.prefix(240))
            return "LLM HTTP \(code): \(snippet)"
        case .invalidResponse:
            return "Invalid response payload from LLM endpoint."
        case .emptyContent:
            return "LLM returned an empty response."
        }
    }
}

public struct LLMRequestConfig: Sendable {
    public var provider: LLMProvider
    public var ollamaBaseURL: String
    public var ollamaModel: String
    public var llamaServerURL: String
    public var groqLLMModel: String
    public var openAILLMModel: String
    public var anthropicModel: String
    public var geminiModel: String
    public var customLLMURL: String
    public var customLLMModel: String

    public init(
        provider: LLMProvider,
        ollamaBaseURL: String,
        ollamaModel: String,
        llamaServerURL: String,
        groqLLMModel: String,
        openAILLMModel: String,
        anthropicModel: String,
        geminiModel: String,
        customLLMURL: String,
        customLLMModel: String
    ) {
        self.provider = provider
        self.ollamaBaseURL = ollamaBaseURL
        self.ollamaModel = ollamaModel
        self.llamaServerURL = llamaServerURL
        self.groqLLMModel = groqLLMModel
        self.openAILLMModel = openAILLMModel
        self.anthropicModel = anthropicModel
        self.geminiModel = geminiModel
        self.customLLMURL = customLLMURL
        self.customLLMModel = customLLMModel
    }

    public init(settings: SettingsStore) {
        self.init(
            provider: settings.llmProvider,
            ollamaBaseURL: settings.ollamaBaseURL,
            ollamaModel: settings.ollamaModel,
            llamaServerURL: settings.llamaServerURL,
            groqLLMModel: settings.groqLLMModel,
            openAILLMModel: settings.openAILLMModel,
            anthropicModel: settings.anthropicModel,
            geminiModel: settings.geminiModel,
            customLLMURL: settings.customLLMURL,
            customLLMModel: settings.customLLMModel
        )
    }
}

public final class CloudLLMService: Sendable {
    public static let shared = CloudLLMService()

    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func complete(
        provider: LLMProvider,
        instructions: String,
        prompt: String,
        settings: SettingsStore,
        temperature: Double = 0.1,
        maxTokens: Int = 1024,
        timeoutSec: TimeInterval = 25
    ) async throws -> String {
        var config = LLMRequestConfig(settings: settings)
        config.provider = provider
        return try await complete(
            config: config,
            instructions: instructions,
            prompt: prompt,
            temperature: temperature,
            maxTokens: maxTokens,
            timeoutSec: timeoutSec
        )
    }

    public func complete(
        config: LLMRequestConfig,
        instructions: String,
        prompt: String,
        temperature: Double = 0.1,
        maxTokens: Int = 1024,
        timeoutSec: TimeInterval = 25
    ) async throws -> String {
        switch config.provider {
        case .ollama:
            return try await callOllama(
                baseURL: config.ollamaBaseURL,
                model: config.ollamaModel,
                instructions: instructions,
                prompt: prompt,
                temperature: temperature,
                maxTokens: maxTokens,
                timeoutSec: timeoutSec
            )
        case .llamaServer:
            let url = resolveOpenAIChatURL(from: config.llamaServerURL)
            return try await callOpenAICompatible(
                urlString: url,
                apiKey: nil,
                model: config.customLLMModel.isEmpty ? "local-model" : config.customLLMModel,
                instructions: instructions,
                prompt: prompt,
                temperature: temperature,
                maxTokens: maxTokens,
                timeoutSec: timeoutSec
            )
        case .groq:
            guard let key = KeychainService.shared.get(.groqAPIKey), !key.isEmpty else {
                throw CloudLLMError.missingAPIKey(.groqAPIKey)
            }
            return try await callOpenAICompatible(
                urlString: "https://api.groq.com/openai/v1/chat/completions",
                apiKey: key,
                model: config.groqLLMModel,
                instructions: instructions,
                prompt: prompt,
                temperature: temperature,
                maxTokens: maxTokens,
                timeoutSec: timeoutSec
            )
        case .openai:
            guard let key = KeychainService.shared.get(.openAIAPIKey), !key.isEmpty else {
                throw CloudLLMError.missingAPIKey(.openAIAPIKey)
            }
            return try await callOpenAICompatible(
                urlString: "https://api.openai.com/v1/chat/completions",
                apiKey: key,
                model: config.openAILLMModel,
                instructions: instructions,
                prompt: prompt,
                temperature: temperature,
                maxTokens: maxTokens,
                timeoutSec: timeoutSec
            )
        case .anthropic:
            guard let key = KeychainService.shared.get(.anthropicAPIKey), !key.isEmpty else {
                throw CloudLLMError.missingAPIKey(.anthropicAPIKey)
            }
            return try await callAnthropic(
                apiKey: key,
                model: config.anthropicModel,
                instructions: instructions,
                prompt: prompt,
                temperature: temperature,
                maxTokens: maxTokens,
                timeoutSec: timeoutSec
            )
        case .gemini:
            guard let key = KeychainService.shared.get(.geminiAPIKey), !key.isEmpty else {
                throw CloudLLMError.missingAPIKey(.geminiAPIKey)
            }
            return try await callGemini(
                apiKey: key,
                model: config.geminiModel,
                instructions: instructions,
                prompt: prompt,
                temperature: temperature,
                maxTokens: maxTokens,
                timeoutSec: timeoutSec
            )
        case .custom:
            let url = resolveOpenAIChatURL(from: config.customLLMURL)
            let key = KeychainService.shared.get(.customLLMAPIKey)
            return try await callOpenAICompatible(
                urlString: url,
                apiKey: key,
                model: config.customLLMModel,
                instructions: instructions,
                prompt: prompt,
                temperature: temperature,
                maxTokens: maxTokens,
                timeoutSec: timeoutSec
            )
        case .none, .appleIntelligence:
            throw CloudLLMError.unsupportedProvider(config.provider)
        }
    }

    // MARK: - Ollama

    private func callOllama(
        baseURL: String,
        model: String,
        instructions: String,
        prompt: String,
        temperature: Double,
        maxTokens: Int,
        timeoutSec: TimeInterval
    ) async throws -> String {
        let trimmedBase = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))

        // If user configured an OpenAI-compatible URL directly, honor it.
        if trimmedBase.hasSuffix("/v1/chat/completions") {
            return try await callOpenAICompatible(
                urlString: trimmedBase,
                apiKey: nil,
                model: model,
                instructions: instructions,
                prompt: prompt,
                temperature: temperature,
                maxTokens: maxTokens,
                timeoutSec: timeoutSec
            )
        }

        let chatURLString = trimmedBase.hasSuffix("/api/chat")
            ? trimmedBase
            : "\(trimmedBase)/api/chat"

        guard let url = URL(string: chatURLString) else {
            throw CloudLLMError.invalidURL(chatURLString)
        }

        var request = URLRequest(url: url, timeoutInterval: timeoutSec)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        var messages: [[String: String]] = []
        if !instructions.isEmpty {
            messages.append(["role": "system", "content": instructions])
        }
        messages.append(["role": "user", "content": prompt])

        let payload: [String: Any] = [
            "model": model,
            "messages": messages,
            "stream": false,
            "options": [
                "temperature": temperature,
                "num_predict": maxTokens
            ]
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, http) = try await perform(request)
        if http.statusCode == 404 {
            // Fall back to Ollama's OpenAI-compatible endpoint
            let openAIURL = "\(trimmedBase)/v1/chat/completions"
            return try await callOpenAICompatible(
                urlString: openAIURL,
                apiKey: nil,
                model: model,
                instructions: instructions,
                prompt: prompt,
                temperature: temperature,
                maxTokens: maxTokens,
                timeoutSec: timeoutSec
            )
        }
        guard (200...299).contains(http.statusCode) else {
            throw CloudLLMError.httpError(
                statusCode: http.statusCode,
                body: String(data: data, encoding: .utf8) ?? ""
            )
        }

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let message = json["message"] as? [String: Any],
              let content = message["content"] as? String else {
            throw CloudLLMError.invalidResponse
        }

        let cleaned = Self.stripReasoningTags(content)
        guard !cleaned.isEmpty else { throw CloudLLMError.emptyContent }
        return cleaned
    }

    // MARK: - OpenAI-Compatible (Groq, OpenAI, llama.cpp, Custom)

    private func callOpenAICompatible(
        urlString: String,
        apiKey: String?,
        model: String,
        instructions: String,
        prompt: String,
        temperature: Double,
        maxTokens: Int,
        timeoutSec: TimeInterval
    ) async throws -> String {
        guard let url = URL(string: urlString) else {
            throw CloudLLMError.invalidURL(urlString)
        }

        var request = URLRequest(url: url, timeoutInterval: timeoutSec)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let apiKey, !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }

        var messages: [[String: String]] = []
        if !instructions.isEmpty {
            messages.append(["role": "system", "content": instructions])
        }
        messages.append(["role": "user", "content": prompt])

        let payload: [String: Any] = [
            "model": model,
            "messages": messages,
            "temperature": temperature,
            "max_tokens": maxTokens
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, http) = try await perform(request)
        guard (200...299).contains(http.statusCode) else {
            throw CloudLLMError.httpError(
                statusCode: http.statusCode,
                body: String(data: data, encoding: .utf8) ?? ""
            )
        }

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let first = choices.first,
              let message = first["message"] as? [String: Any],
              let content = message["content"] as? String else {
            throw CloudLLMError.invalidResponse
        }

        let cleaned = Self.stripReasoningTags(content)
        guard !cleaned.isEmpty else { throw CloudLLMError.emptyContent }
        return cleaned
    }

    // MARK: - Anthropic Messages API

    private func callAnthropic(
        apiKey: String,
        model: String,
        instructions: String,
        prompt: String,
        temperature: Double,
        maxTokens: Int,
        timeoutSec: TimeInterval
    ) async throws -> String {
        let urlString = "https://api.anthropic.com/v1/messages"
        guard let url = URL(string: urlString) else {
            throw CloudLLMError.invalidURL(urlString)
        }

        var request = URLRequest(url: url, timeoutInterval: timeoutSec)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")

        var payload: [String: Any] = [
            "model": model,
            "max_tokens": maxTokens,
            "temperature": temperature,
            "messages": [
                ["role": "user", "content": prompt]
            ]
        ]
        if !instructions.isEmpty {
            payload["system"] = instructions
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, http) = try await perform(request)
        guard (200...299).contains(http.statusCode) else {
            throw CloudLLMError.httpError(
                statusCode: http.statusCode,
                body: String(data: data, encoding: .utf8) ?? ""
            )
        }

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let contentBlocks = json["content"] as? [[String: Any]] else {
            throw CloudLLMError.invalidResponse
        }

        let text = contentBlocks
            .compactMap { block -> String? in
                guard (block["type"] as? String) == "text" else { return nil }
                return block["text"] as? String
            }
            .joined(separator: "\n")

        let cleaned = Self.stripReasoningTags(text)
        guard !cleaned.isEmpty else { throw CloudLLMError.emptyContent }
        return cleaned
    }

    // MARK: - Google Gemini API

    private func callGemini(
        apiKey: String,
        model: String,
        instructions: String,
        prompt: String,
        temperature: Double,
        maxTokens: Int,
        timeoutSec: TimeInterval
    ) async throws -> String {
        let encodedModel = model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? model
        let encodedKey = apiKey.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? apiKey
        let urlString = "https://generativelanguage.googleapis.com/v1beta/models/\(encodedModel):generateContent?key=\(encodedKey)"
        guard let url = URL(string: urlString) else {
            throw CloudLLMError.invalidURL(urlString)
        }

        var request = URLRequest(url: url, timeoutInterval: timeoutSec)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        var payload: [String: Any] = [
            "contents": [
                [
                    "role": "user",
                    "parts": [["text": prompt]]
                ]
            ],
            "generationConfig": [
                "temperature": temperature,
                "maxOutputTokens": maxTokens
            ]
        ]
        if !instructions.isEmpty {
            payload["systemInstruction"] = [
                "parts": [["text": instructions]]
            ]
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, http) = try await perform(request)
        guard (200...299).contains(http.statusCode) else {
            throw CloudLLMError.httpError(
                statusCode: http.statusCode,
                body: String(data: data, encoding: .utf8) ?? ""
            )
        }

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let candidates = json["candidates"] as? [[String: Any]],
              let first = candidates.first,
              let content = first["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]] else {
            throw CloudLLMError.invalidResponse
        }

        let text = parts.compactMap { $0["text"] as? String }.joined()
        let cleaned = Self.stripReasoningTags(text)
        guard !cleaned.isEmpty else { throw CloudLLMError.emptyContent }
        return cleaned
    }

    // MARK: - Helpers

    private func perform(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw CloudLLMError.invalidResponse
        }
        return (data, http)
    }

    private func resolveOpenAIChatURL(from raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if trimmed.hasSuffix("/v1/chat/completions") || trimmed.hasSuffix("/chat/completions") {
            return trimmed
        }
        if trimmed.hasSuffix("/v1") {
            return "\(trimmed)/chat/completions"
        }
        return "\(trimmed)/v1/chat/completions"
    }

    static func stripReasoningTags(_ text: String) -> String {
        var result = text
        if let regex = try? NSRegularExpression(
            pattern: "<think>[\\s\\S]*?</think>",
            options: [.caseInsensitive]
        ) {
            let range = NSRange(location: 0, length: (result as NSString).length)
            result = regex.stringByReplacingMatches(in: result, options: [], range: range, withTemplate: "")
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
