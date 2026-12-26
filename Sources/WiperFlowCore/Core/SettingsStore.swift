import Foundation
import Observation

@Observable
public final class SettingsStore {
    private let defaults: UserDefaults

    public var userName: String {
        didSet { defaults.set(userName, forKey: "wf.userName") }
    }
    public var asrProvider: ASRProvider {
        didSet { defaults.set(asrProvider.rawValue, forKey: "wf.asrProvider") }
    }
    public var llmProvider: LLMProvider {
        didSet { defaults.set(llmProvider.rawValue, forKey: "wf.llmProvider") }
    }
    public var language: DictationLanguage {
        didSet { defaults.set(language.rawValue, forKey: "wf.language") }
    }
    public var selectedWhisperModelPath: String {
        didSet { defaults.set(selectedWhisperModelPath, forKey: "wf.whisperModelPath") }
    }
    public var hotkeyTrigger: HotkeyTrigger {
        didSet { defaults.set(hotkeyTrigger.rawValue, forKey: "wf.hotkeyTrigger") }
    }
    public var doubleTapHandsFreeEnabled: Bool {
        didSet { defaults.set(doubleTapHandsFreeEnabled, forKey: "wf.doubleTapHandsFree") }
    }
    public var autoCleanupEnabled: Bool {
        didSet { defaults.set(autoCleanupEnabled, forKey: "wf.autoCleanup") }
    }
    public var fastModeEnabled: Bool {
        didSet { defaults.set(fastModeEnabled, forKey: "wf.fastMode") }
    }
    public var aiPolishForDictation: Bool {
        didSet { defaults.set(aiPolishForDictation, forKey: "wf.aiPolishForDictation") }
    }
    public var stripFillersEnabled: Bool {
        didSet { defaults.set(stripFillersEnabled, forKey: "wf.stripFillers") }
    }
    public var contextAwareEnabled: Bool {
        didSet { defaults.set(contextAwareEnabled, forKey: "wf.contextAware") }
    }
    public var ocrFallbackEnabled: Bool {
        didSet { defaults.set(ocrFallbackEnabled, forKey: "wf.ocrFallback") }
    }
    public var mediaDuckingEnabled: Bool {
        didSet { defaults.set(mediaDuckingEnabled, forKey: "wf.mediaDucking") }
    }
    public var soundCuesEnabled: Bool {
        didSet { defaults.set(soundCuesEnabled, forKey: "wf.soundCues") }
    }
    public var restoreClipboardEnabled: Bool {
        didSet { defaults.set(restoreClipboardEnabled, forKey: "wf.restoreClipboard") }
    }
    public var saveAudioRecordings: Bool {
        didSet { defaults.set(saveAudioRecordings, forKey: "wf.saveAudio") }
    }
    public var offlineFallbackEnabled: Bool {
        didSet { defaults.set(offlineFallbackEnabled, forKey: "wf.offlineFallback") }
    }
    public var hudPosition: HUDPosition {
        didSet { defaults.set(hudPosition.rawValue, forKey: "wf.hudPosition") }
    }
    public var appearance: AppearancePreference {
        didSet { defaults.set(appearance.rawValue, forKey: "wf.appearance") }
    }
    public var preferredMicUID: String {
        didSet { defaults.set(preferredMicUID, forKey: "wf.preferredMicUID") }
    }
    public var customASRURL: String {
        didSet { defaults.set(customASRURL, forKey: "wf.customASRURL") }
    }
    public var customASRModel: String {
        didSet { defaults.set(customASRModel, forKey: "wf.customASRModel") }
    }
    public var customLLMURL: String {
        didSet { defaults.set(customLLMURL, forKey: "wf.customLLMURL") }
    }
    public var customLLMModel: String {
        didSet { defaults.set(customLLMModel, forKey: "wf.customLLMModel") }
    }
    public var ollamaBaseURL: String {
        didSet { defaults.set(ollamaBaseURL, forKey: "wf.ollamaBaseURL") }
    }
    public var ollamaModel: String {
        didSet { defaults.set(ollamaModel, forKey: "wf.ollamaModel") }
    }
    public var llamaServerURL: String {
        didSet { defaults.set(llamaServerURL, forKey: "wf.llamaServerURL") }
    }
    public var groqASRModel: String {
        didSet { defaults.set(groqASRModel, forKey: "wf.groqASRModel") }
    }
    public var groqLLMModel: String {
        didSet { defaults.set(groqLLMModel, forKey: "wf.groqLLMModel") }
    }
    public var openAIASRModel: String {
        didSet { defaults.set(openAIASRModel, forKey: "wf.openAIASRModel") }
    }
    public var openAILLMModel: String {
        didSet { defaults.set(openAILLMModel, forKey: "wf.openAILLMModel") }
    }
    public var anthropicModel: String {
        didSet { defaults.set(anthropicModel, forKey: "wf.anthropicModel") }
    }
    public var geminiModel: String {
        didSet { defaults.set(geminiModel, forKey: "wf.geminiModel") }
    }
    public var sarvamModel: String {
        didSet { defaults.set(sarvamModel, forKey: "wf.sarvamModel") }
    }
    public var deepgramModel: String {
        didSet { defaults.set(deepgramModel, forKey: "wf.deepgramModel") }
    }
    public var triedDictation: Bool {
        didSet { defaults.set(triedDictation, forKey: "wf.triedDictation") }
    }
    public var connectedCalendar: Bool {
        didSet { defaults.set(connectedCalendar, forKey: "wf.connectedCalendar") }
    }
    public var importedFromWispr: Bool {
        didSet { defaults.set(importedFromWispr, forKey: "wf.importedFromWispr") }
    }
    public var whisperServerPort: Int {
        didSet { defaults.set(whisperServerPort, forKey: "wf.whisperServerPort") }
    }
    public var autoCheckUpdates: Bool {
        didSet { defaults.set(autoCheckUpdates, forKey: "wf.autoCheckUpdates") }
    }
    public var lastUpdateCheckAt: Double {
        didSet { defaults.set(lastUpdateCheckAt, forKey: "wf.lastUpdateCheckAt") }
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let defaultName = NSFullUserName().split(separator: " ").first.map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? "there"
        self.userName = defaults.string(forKey: "wf.userName") ?? defaultName
        self.asrProvider = ASRProvider(rawValue: defaults.string(forKey: "wf.asrProvider") ?? "") ?? .localWhisper
        self.llmProvider = LLMProvider(rawValue: defaults.string(forKey: "wf.llmProvider") ?? "") ?? .appleIntelligence
        self.language = DictationLanguage(rawValue: defaults.string(forKey: "wf.language") ?? "") ?? .englishIN
        self.selectedWhisperModelPath = defaults.string(forKey: "wf.whisperModelPath") ?? Self.defaultWhisperModelPath()
        self.hotkeyTrigger = HotkeyTrigger(rawValue: defaults.string(forKey: "wf.hotkeyTrigger") ?? "") ?? .fn
        self.doubleTapHandsFreeEnabled = defaults.object(forKey: "wf.doubleTapHandsFree") as? Bool ?? true
        self.autoCleanupEnabled = defaults.object(forKey: "wf.autoCleanup") as? Bool ?? true
        self.fastModeEnabled = defaults.object(forKey: "wf.fastMode") as? Bool ?? true
        self.aiPolishForDictation = defaults.object(forKey: "wf.aiPolishForDictation") as? Bool ?? false
        self.stripFillersEnabled = defaults.object(forKey: "wf.stripFillers") as? Bool ?? true
        self.contextAwareEnabled = defaults.object(forKey: "wf.contextAware") as? Bool ?? true
        self.ocrFallbackEnabled = defaults.object(forKey: "wf.ocrFallback") as? Bool ?? false
        self.mediaDuckingEnabled = defaults.object(forKey: "wf.mediaDucking") as? Bool ?? true
        self.soundCuesEnabled = defaults.object(forKey: "wf.soundCues") as? Bool ?? true
        self.restoreClipboardEnabled = defaults.object(forKey: "wf.restoreClipboard") as? Bool ?? true
        self.saveAudioRecordings = defaults.object(forKey: "wf.saveAudio") as? Bool ?? true
        self.offlineFallbackEnabled = defaults.object(forKey: "wf.offlineFallback") as? Bool ?? true
        self.hudPosition = HUDPosition(rawValue: defaults.string(forKey: "wf.hudPosition") ?? "") ?? .bottomCenter
        self.appearance = AppearancePreference(rawValue: defaults.string(forKey: "wf.appearance") ?? "") ?? .dark
        self.preferredMicUID = defaults.string(forKey: "wf.preferredMicUID") ?? ""
        self.customASRURL = defaults.string(forKey: "wf.customASRURL") ?? "http://127.0.0.1:8080/v1/audio/transcriptions"
        self.customASRModel = defaults.string(forKey: "wf.customASRModel") ?? "whisper-1"
        self.customLLMURL = defaults.string(forKey: "wf.customLLMURL") ?? "http://127.0.0.1:1234/v1/chat/completions"
        self.customLLMModel = defaults.string(forKey: "wf.customLLMModel") ?? "local-model"
        self.ollamaBaseURL = defaults.string(forKey: "wf.ollamaBaseURL") ?? "http://127.0.0.1:11434"
        self.ollamaModel = defaults.string(forKey: "wf.ollamaModel") ?? "llama3.2"
        self.llamaServerURL = defaults.string(forKey: "wf.llamaServerURL") ?? "http://127.0.0.1:8081"
        self.groqASRModel = defaults.string(forKey: "wf.groqASRModel") ?? "whisper-large-v3-turbo"
        self.groqLLMModel = defaults.string(forKey: "wf.groqLLMModel") ?? "llama-3.3-70b-versatile"
        self.openAIASRModel = defaults.string(forKey: "wf.openAIASRModel") ?? "gpt-4o-mini-transcribe"
        self.openAILLMModel = defaults.string(forKey: "wf.openAILLMModel") ?? "gpt-4o-mini"
        self.anthropicModel = defaults.string(forKey: "wf.anthropicModel") ?? "claude-sonnet-4-20250514"
        self.geminiModel = defaults.string(forKey: "wf.geminiModel") ?? "gemini-2.5-flash"
        self.sarvamModel = defaults.string(forKey: "wf.sarvamModel") ?? "saarika:v2.5"
        self.deepgramModel = defaults.string(forKey: "wf.deepgramModel") ?? "nova-3"
        self.triedDictation = defaults.bool(forKey: "wf.triedDictation")
        self.connectedCalendar = defaults.bool(forKey: "wf.connectedCalendar")
        self.importedFromWispr = defaults.bool(forKey: "wf.importedFromWispr")
        let port = defaults.integer(forKey: "wf.whisperServerPort")
        self.whisperServerPort = port > 0 ? port : 18421
        self.autoCheckUpdates = defaults.object(forKey: "wf.autoCheckUpdates") as? Bool ?? true
        self.lastUpdateCheckAt = defaults.double(forKey: "wf.lastUpdateCheckAt")

        // One-time migration to Hinglish + EN (Apex Q5_0, Roman script, ~500ms) default
        if !defaults.bool(forKey: "wf.speedDefaultV4") {
            defaults.set(true, forKey: "wf.speedDefaultV4")
            defaults.set(true, forKey: "wf.speedDefaultV3")
            defaults.set(true, forKey: "wf.speedDefaultV2")
            applySpeedPreset(multilingual: true)
        }

        // One-time migration: keep raw WAV backups enabled by default for safety & re-transcription
        if !defaults.bool(forKey: "wf.audioSafetyDefaultV1") {
            defaults.set(true, forKey: "wf.audioSafetyDefaultV1")
            self.saveAudioRecordings = true
        }
    }

    public func applySpeedPreset(multilingual: Bool) {
        let modelsDir = FileManager.default.homeDirectoryForCurrentUser.path + "/Library/Application Support/WiperFlow/models"
        let fm = FileManager.default
        let hinglishCandidates = [
            "\(modelsDir)/ggml-apex-hinglish-q5_0.bin",
            "\(modelsDir)/ggml-hinglish-swift-q5_1.bin",
            "\(modelsDir)/ggml-small-q5_1.bin",
            "\(modelsDir)/ggml-large-v3-turbo-q5_0.bin"
        ]
        let fastEnCandidates = [
            "\(modelsDir)/ggml-small-q5_1.bin",
            "\(modelsDir)/ggml-small.en-q5_1.bin",
            "\(modelsDir)/ggml-base.en.bin"
        ]
        if multilingual {
            fastModeEnabled = false
            asrProvider = .localWhisper
            language = .hinglish
            aiPolishForDictation = false
            if let model = hinglishCandidates.first(where: { fm.fileExists(atPath: $0) }) {
                selectedWhisperModelPath = model
            }
        } else {
            fastModeEnabled = true
            asrProvider = .localWhisper
            language = .englishIN
            aiPolishForDictation = false
            if let model = fastEnCandidates.first(where: { fm.fileExists(atPath: $0) }) {
                selectedWhisperModelPath = model
            }
        }
    }

    public static func defaultWhisperModelPath() -> String {
        let modelsDir = FileManager.default.homeDirectoryForCurrentUser.path + "/Library/Application Support/WiperFlow/models"
        let candidates = [
            "\(modelsDir)/ggml-apex-hinglish-q5_0.bin",
            "\(modelsDir)/ggml-small-q5_1.bin",
            "\(modelsDir)/ggml-hinglish-swift-q5_1.bin",
            "\(modelsDir)/ggml-small.en-q5_1.bin",
            "\(modelsDir)/ggml-large-v3-turbo-q5_0.bin",
            "\(modelsDir)/ggml-base.en.bin"
        ]
        return candidates.first(where: { FileManager.default.fileExists(atPath: $0) }) ?? candidates[0]
    }
}
