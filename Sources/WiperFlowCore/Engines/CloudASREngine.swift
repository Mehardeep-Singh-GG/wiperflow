import Foundation

// MARK: - Errors

public enum CloudASRError: LocalizedError, Sendable {
    case missingAPIKey(String)
    case invalidEndpoint(String)
    case unsupportedProvider(String)
    case httpError(provider: String, statusCode: Int, message: String)
    case invalidResponse(provider: String, details: String)

    public var errorDescription: String? {
        switch self {
        case .missingAPIKey(let provider):
            return "Missing API key for \(provider). Add it in Settings to use cloud transcription."
        case .invalidEndpoint(let url):
            return "Invalid transcription endpoint URL: \(url)"
        case .unsupportedProvider(let name):
            return "Unsupported cloud ASR provider: \(name)"
        case .httpError(let provider, let statusCode, let message):
            return "\(provider) returned HTTP \(statusCode): \(message)"
        case .invalidResponse(let provider, let details):
            return "Failed to parse \(provider) response: \(details)"
        }
    }
}

// MARK: - CloudASREngine

/// Async/await `URLSession` client for cloud speech-to-text providers:
/// Groq, OpenAI, Sarvam AI, Deepgram, and custom OpenAI-compatible endpoints.
public final class CloudASREngine: Sendable {
    private let session: URLSession

    public init(timeoutInterval: TimeInterval = 45) {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeoutInterval
        config.timeoutIntervalForResource = max(timeoutInterval, 90)
        self.session = URLSession(configuration: config)
    }

    /// Dispatches transcription to the selected cloud `ASRProvider`.
    public func transcribe(
        provider: ASRProvider,
        wavURL: URL,
        language: DictationLanguage,
        translateToEnglish: Bool,
        settings: SettingsStore,
        initialPrompt: String? = nil
    ) async throws -> ASRResult {
        switch provider {
        case .groq:
            return try await transcribeGroq(
                wavURL: wavURL,
                model: settings.groqASRModel,
                language: language,
                translateToEnglish: translateToEnglish,
                initialPrompt: initialPrompt
            )
        case .openai:
            return try await transcribeOpenAI(
                wavURL: wavURL,
                model: settings.openAIASRModel,
                language: language,
                translateToEnglish: translateToEnglish,
                initialPrompt: initialPrompt
            )
        case .sarvam:
            return try await transcribeSarvam(
                wavURL: wavURL,
                model: settings.sarvamModel,
                language: language,
                translateToEnglish: translateToEnglish
            )
        case .deepgram:
            return try await transcribeDeepgram(
                wavURL: wavURL,
                model: settings.deepgramModel,
                language: language
            )
        case .custom:
            return try await transcribeCustom(
                wavURL: wavURL,
                endpointURL: settings.customASRURL,
                model: settings.customASRModel,
                language: language,
                translateToEnglish: translateToEnglish,
                initialPrompt: initialPrompt
            )
        default:
            throw CloudASRError.unsupportedProvider(provider.displayName)
        }
    }

    // MARK: - Groq

    public func transcribeGroq(
        wavURL: URL,
        model: String = "whisper-large-v3-turbo",
        language: DictationLanguage,
        translateToEnglish: Bool,
        initialPrompt: String? = nil
    ) async throws -> ASRResult {
        guard let apiKey = KeychainService.shared.get(.groqAPIKey), !apiKey.isEmpty else {
            throw CloudASRError.missingAPIKey("Groq")
        }
        let endpoint = translateToEnglish
            ? "https://api.groq.com/openai/v1/audio/translations"
            : "https://api.groq.com/openai/v1/audio/transcriptions"
        return try await performOpenAICompatibleRequest(
            providerName: "Groq",
            endpointString: endpoint,
            apiKey: apiKey,
            wavURL: wavURL,
            model: model.isEmpty ? "whisper-large-v3-turbo" : model,
            language: language,
            includeLanguageField: !translateToEnglish,
            initialPrompt: initialPrompt,
            engineLabel: "Groq \(model.isEmpty ? "whisper-large-v3-turbo" : model)"
        )
    }

    // MARK: - OpenAI

    public func transcribeOpenAI(
        wavURL: URL,
        model: String = "gpt-4o-mini-transcribe",
        language: DictationLanguage,
        translateToEnglish: Bool,
        initialPrompt: String? = nil
    ) async throws -> ASRResult {
        guard let apiKey = KeychainService.shared.get(.openAIAPIKey), !apiKey.isEmpty else {
            throw CloudASRError.missingAPIKey("OpenAI")
        }
        let endpoint = translateToEnglish
            ? "https://api.openai.com/v1/audio/translations"
            : "https://api.openai.com/v1/audio/transcriptions"
        let effectiveModel = translateToEnglish && model.contains("gpt-4o") ? "whisper-1" : (model.isEmpty ? "gpt-4o-mini-transcribe" : model)
        return try await performOpenAICompatibleRequest(
            providerName: "OpenAI",
            endpointString: endpoint,
            apiKey: apiKey,
            wavURL: wavURL,
            model: effectiveModel,
            language: language,
            includeLanguageField: !translateToEnglish,
            initialPrompt: initialPrompt,
            engineLabel: "OpenAI \(effectiveModel)"
        )
    }

    // MARK: - Sarvam AI

    public func transcribeSarvam(
        wavURL: URL,
        model: String = "saarika:v2.5",
        language: DictationLanguage,
        translateToEnglish: Bool
    ) async throws -> ASRResult {
        guard let apiKey = KeychainService.shared.get(.sarvamAPIKey), !apiKey.isEmpty else {
            throw CloudASRError.missingAPIKey("Sarvam AI")
        }
        let endpointString = translateToEnglish
            ? "https://api.sarvam.ai/speech-to-text-translate"
            : "https://api.sarvam.ai/speech-to-text"
        guard let url = URL(string: endpointString) else {
            throw CloudASRError.invalidEndpoint(endpointString)
        }

        let start = CFAbsoluteTimeGetCurrent()
        let audioData = try Data(contentsOf: wavURL)
        let boundary = "WiperFlowSarvam-\(UUID().uuidString)"
        let effectiveModel = model.isEmpty ? "saarika:v2.5" : model

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue(apiKey, forHTTPHeaderField: "api-subscription-key")
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

        var form = MultipartFormBuilder(boundary: boundary)
        form.addFile(name: "file", filename: wavURL.lastPathComponent, mimeType: "audio/wav", data: audioData)
        form.addField(name: "model", value: effectiveModel)

        if !translateToEnglish {
            let langCode: String
            switch language {
            case .hindi: langCode = "hi-IN"
            case .punjabi: langCode = "pa-IN"
            case .englishIN: langCode = "en-IN"
            case .englishUS: langCode = "en-IN"
            case .auto, .hinglish: langCode = "unknown"
            }
            form.addField(name: "language_code", value: langCode)
        }
        req.httpBody = form.finalize()

        let (data, response) = try await session.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(status) else {
            throw CloudASRError.httpError(
                provider: "Sarvam AI",
                statusCode: status,
                message: Self.extractErrorMessage(from: data)
            )
        }

        struct SarvamResponse: Decodable {
            let transcript: String?
            let language_code: String?
        }

        guard let decoded = try? JSONDecoder().decode(SarvamResponse.self, from: data) else {
            throw CloudASRError.invalidResponse(
                provider: "Sarvam AI",
                details: String(data: data, encoding: .utf8) ?? "Unreadable payload"
            )
        }

        let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
        return ASRResult(
            text: (decoded.transcript ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
            engineUsed: "Sarvam \(effectiveModel)",
            detectedLanguage: decoded.language_code ?? language.rawValue,
            latencyMs: elapsedMs
        )
    }

    // MARK: - Deepgram

    public func transcribeDeepgram(
        wavURL: URL,
        model: String = "nova-3",
        language: DictationLanguage
    ) async throws -> ASRResult {
        guard let apiKey = KeychainService.shared.get(.deepgramAPIKey), !apiKey.isEmpty else {
            throw CloudASRError.missingAPIKey("Deepgram")
        }

        let effectiveModel = model.isEmpty ? "nova-3" : model
        var components = URLComponents(string: "https://api.deepgram.com/v1/listen")!
        var queryItems: [URLQueryItem] = [
            URLQueryItem(name: "model", value: effectiveModel),
            URLQueryItem(name: "smart_format", value: "true")
        ]
        switch language {
        case .auto, .hinglish:
            queryItems.append(URLQueryItem(name: "detect_language", value: "true"))
        case .englishIN:
            queryItems.append(URLQueryItem(name: "language", value: "en-IN"))
        case .englishUS:
            queryItems.append(URLQueryItem(name: "language", value: "en-US"))
        case .hindi:
            queryItems.append(URLQueryItem(name: "language", value: "hi"))
        case .punjabi:
            queryItems.append(URLQueryItem(name: "language", value: "pa"))
        }
        components.queryItems = queryItems

        guard let url = components.url else {
            throw CloudASRError.invalidEndpoint(components.string ?? "Deepgram")
        }

        let start = CFAbsoluteTimeGetCurrent()
        let audioData = try Data(contentsOf: wavURL)

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("Token \(apiKey)", forHTTPHeaderField: "Authorization")
        req.setValue("audio/wav", forHTTPHeaderField: "Content-Type")
        req.httpBody = audioData

        let (data, response) = try await session.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(status) else {
            throw CloudASRError.httpError(
                provider: "Deepgram",
                statusCode: status,
                message: Self.extractErrorMessage(from: data)
            )
        }

        struct DeepgramResponse: Decodable {
            struct Results: Decodable {
                struct Channel: Decodable {
                    struct Alternative: Decodable {
                        let transcript: String?
                    }
                    let alternatives: [Alternative]?
                    let detected_language: String?
                }
                let channels: [Channel]?
            }
            let results: Results?
        }

        guard let decoded = try? JSONDecoder().decode(DeepgramResponse.self, from: data) else {
            throw CloudASRError.invalidResponse(
                provider: "Deepgram",
                details: String(data: data, encoding: .utf8) ?? "Unreadable payload"
            )
        }

        let firstChannel = decoded.results?.channels?.first
        let text = (firstChannel?.alternatives?.first?.transcript ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let detected = firstChannel?.detected_language ?? language.rawValue
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0

        return ASRResult(
            text: text,
            engineUsed: "Deepgram \(effectiveModel)",
            detectedLanguage: detected,
            latencyMs: elapsedMs
        )
    }

    // MARK: - Custom OpenAI-Compatible Endpoint

    public func transcribeCustom(
        wavURL: URL,
        endpointURL: String,
        model: String,
        language: DictationLanguage,
        translateToEnglish: Bool,
        initialPrompt: String? = nil
    ) async throws -> ASRResult {
        let trimmed = endpointURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw CloudASRError.invalidEndpoint(endpointURL)
        }

        let resolvedEndpoint: String
        if translateToEnglish && trimmed.hasSuffix("/transcriptions") {
            resolvedEndpoint = String(trimmed.dropLast("/transcriptions".count)) + "/translations"
        } else {
            resolvedEndpoint = trimmed
        }

        let apiKey = KeychainService.shared.get(.customASRAPIKey)
        let effectiveModel = model.isEmpty ? "whisper-1" : model
        return try await performOpenAICompatibleRequest(
            providerName: "Custom ASR",
            endpointString: resolvedEndpoint,
            apiKey: apiKey,
            wavURL: wavURL,
            model: effectiveModel,
            language: language,
            includeLanguageField: !translateToEnglish,
            initialPrompt: initialPrompt,
            engineLabel: "Custom (\(effectiveModel))"
        )
    }

    // MARK: - Shared OpenAI-Compatible Multipart Helper

    private func performOpenAICompatibleRequest(
        providerName: String,
        endpointString: String,
        apiKey: String?,
        wavURL: URL,
        model: String,
        language: DictationLanguage,
        includeLanguageField: Bool,
        initialPrompt: String?,
        engineLabel: String
    ) async throws -> ASRResult {
        guard let url = URL(string: endpointString), url.scheme != nil else {
            throw CloudASRError.invalidEndpoint(endpointString)
        }

        let start = CFAbsoluteTimeGetCurrent()
        let audioData = try Data(contentsOf: wavURL)
        let boundary = "WiperFlowASR-\(UUID().uuidString)"

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        if let apiKey, !apiKey.isEmpty {
            req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

        var form = MultipartFormBuilder(boundary: boundary)
        form.addFile(name: "file", filename: wavURL.lastPathComponent, mimeType: "audio/wav", data: audioData)
        form.addField(name: "model", value: model)
        form.addField(name: "response_format", value: "json")
        form.addField(name: "temperature", value: "0")

        if includeLanguageField {
            let code = language.whisperCode
            if code != "auto" {
                form.addField(name: "language", value: code)
            }
        }

        if let prompt = initialPrompt?.trimmingCharacters(in: .whitespacesAndNewlines), !prompt.isEmpty {
            form.addField(name: "prompt", value: prompt)
        }
        req.httpBody = form.finalize()

        let (data, response) = try await session.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(status) else {
            throw CloudASRError.httpError(
                provider: providerName,
                statusCode: status,
                message: Self.extractErrorMessage(from: data)
            )
        }

        struct OpenAITranscriptionResponse: Decodable {
            let text: String?
            let language: String?
        }

        guard let decoded = try? JSONDecoder().decode(OpenAITranscriptionResponse.self, from: data) else {
            throw CloudASRError.invalidResponse(
                provider: providerName,
                details: String(data: data, encoding: .utf8) ?? "Unreadable payload"
            )
        }

        let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
        return ASRResult(
            text: (decoded.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
            engineUsed: engineLabel,
            detectedLanguage: decoded.language ?? language.whisperCode,
            latencyMs: elapsedMs
        )
    }

    private static func extractErrorMessage(from data: Data) -> String {
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let errorObj = json["error"] as? [String: Any], let msg = errorObj["message"] as? String {
                return msg
            }
            if let msg = json["message"] as? String {
                return msg
            }
            if let errStr = json["error"] as? String {
                return errStr
            }
        }
        let raw = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return raw.isEmpty ? "Unknown error" : String(raw.prefix(240))
    }
}

// MARK: - MultipartFormBuilder

private struct MultipartFormBuilder {
    private let boundary: String
    private var body = Data()

    init(boundary: String) {
        self.boundary = boundary
    }

    mutating func addField(name: String, value: String) {
        appendString("--\(boundary)\r\n")
        appendString("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n")
        appendString("\(value)\r\n")
    }

    mutating func addFile(name: String, filename: String, mimeType: String, data: Data) {
        appendString("--\(boundary)\r\n")
        appendString("Content-Disposition: form-data; name=\"\(name)\"; filename=\"\(filename)\"\r\n")
        appendString("Content-Type: \(mimeType)\r\n\r\n")
        body.append(data)
        appendString("\r\n")
    }

    mutating func finalize() -> Data {
        appendString("--\(boundary)--\r\n")
        return body
    }

    private mutating func appendString(_ string: String) {
        if let data = string.data(using: .utf8) {
            body.append(data)
        }
    }
}
