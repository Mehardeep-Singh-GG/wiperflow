import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

public enum AppleIntelligenceError: LocalizedError, Sendable {
    case unavailable
    case emptyResponse

    public var errorDescription: String? {
        switch self {
        case .unavailable:
            return "Apple Intelligence on-device model is not available on this Mac."
        case .emptyResponse:
            return "Apple Intelligence returned an empty response."
        }
    }
}

#if canImport(FoundationModels)
@available(macOS 26.0, *)
public actor AppleIntelligenceService {
    public static let shared = AppleIntelligenceService()

    private let model: SystemLanguageModel
    private var prewarmedSession: LanguageModelSession?

    public init() {
        self.model = SystemLanguageModel(
            useCase: .general,
            guardrails: .permissiveContentTransformations
        )
    }

    public static var isAvailable: Bool {
        SystemLanguageModel.default.isAvailable
    }

    public func checkAvailability() -> Bool {
        model.isAvailable || SystemLanguageModel.default.isAvailable
    }

    public func prewarm(instructions: String? = nil) {
        guard model.isAvailable else { return }
        let session = LanguageModelSession(model: model, instructions: instructions)
        session.prewarm()
        prewarmedSession = session
    }

    public func complete(
        instructions: String,
        prompt: String,
        temperature: Double = 0.0,
        maximumResponseTokens: Int = 256
    ) async throws -> String {
        guard model.isAvailable else {
            throw AppleIntelligenceError.unavailable
        }

        // Release any cached prewarmed session after priming model weights so every
        // request starts with a clean transcript and exact instructions.
        prewarmedSession = nil

        let session = LanguageModelSession(model: model, instructions: instructions)
        let options = GenerationOptions(
            temperature: temperature,
            maximumResponseTokens: maximumResponseTokens
        )
        let response = try await session.respond(to: prompt, options: options)
        let content = response.content.trimmingCharacters(in: .whitespacesAndNewlines)

        // Immediately prime a fresh session in the background so the next call stays warm (~220-500ms).
        let warmSession = LanguageModelSession(model: model, instructions: instructions)
        warmSession.prewarm()
        prewarmedSession = warmSession

        guard !content.isEmpty else {
            throw AppleIntelligenceError.emptyResponse
        }
        return content
    }
}
#endif

public final class AppleIntelligenceBridge: Sendable {
    public static let shared = AppleIntelligenceBridge()

    public init() {}

    public static var isAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            return AppleIntelligenceService.isAvailable
        }
        #endif
        return false
    }

    public static func prewarm(instructions: String? = nil) {
        shared.prewarm(instructions: instructions)
    }

    public func prewarm(instructions: String? = nil) {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            Task.detached(priority: .utility) {
                await AppleIntelligenceService.shared.prewarm(instructions: instructions)
            }
        }
        #endif
    }

    public func complete(
        instructions: String,
        prompt: String,
        temperature: Double = 0.0,
        maximumResponseTokens: Int = 256
    ) async throws -> String {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            return try await AppleIntelligenceService.shared.complete(
                instructions: instructions,
                prompt: prompt,
                temperature: temperature,
                maximumResponseTokens: maximumResponseTokens
            )
        }
        #endif
        throw AppleIntelligenceError.unavailable
    }
}
