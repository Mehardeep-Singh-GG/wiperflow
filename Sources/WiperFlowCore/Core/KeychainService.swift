import Foundation
import Security

public final class KeychainService: Sendable {
    public static let shared = KeychainService()

    public enum KeyName: String, CaseIterable, Identifiable, Sendable {
        case groqAPIKey = "groq_api_key"
        case openAIAPIKey = "openai_api_key"
        case sarvamAPIKey = "sarvam_api_key"
        case deepgramAPIKey = "deepgram_api_key"
        case anthropicAPIKey = "anthropic_api_key"
        case geminiAPIKey = "gemini_api_key"
        case customASRAPIKey = "custom_asr_api_key"
        case customLLMAPIKey = "custom_llm_api_key"

        public var id: String { rawValue }

        public var displayName: String {
            switch self {
            case .groqAPIKey: return "Groq API Key"
            case .openAIAPIKey: return "OpenAI API Key"
            case .sarvamAPIKey: return "Sarvam AI API Key"
            case .deepgramAPIKey: return "Deepgram API Key"
            case .anthropicAPIKey: return "Anthropic API Key"
            case .geminiAPIKey: return "Google Gemini API Key"
            case .customASRAPIKey: return "Custom ASR API Key"
            case .customLLMAPIKey: return "Custom LLM API Key"
            }
        }
    }

    private let service: String

    public init(service: String = "com.wiperflow.app.secrets") {
        self.service = service
    }

    @discardableResult
    public func set(_ value: String, for key: KeyName) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return delete(key)
        }
        guard let data = trimmed.data(using: .utf8) else { return false }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key.rawValue
        ]
        SecItemDelete(query as CFDictionary)

        var addQuery = query
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(addQuery as CFDictionary, nil)
        return status == errSecSuccess
    }

    public func get(_ key: KeyName) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key.rawValue,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    public func delete(_ key: KeyName) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key.rawValue
        ]
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }

    public func hasKey(_ key: KeyName) -> Bool {
        guard let val = get(key) else { return false }
        return !val.isEmpty
    }
}
