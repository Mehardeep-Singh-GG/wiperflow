import Foundation

// MARK: - Navigation & Mode Enums

public enum DashboardTab: String, CaseIterable, Identifiable, Codable, Sendable {
    case home = "Home"
    case notetaker = "Notetaker"
    case insights = "Insights"
    case dictionary = "Dictionary"
    case snippets = "Snippets"
    case style = "Style"
    case transforms = "Transforms"
    case scratchpad = "Scratchpad"
    case settings = "Settings"

    public var id: String { rawValue }

    public var systemImage: String {
        switch self {
        case .home: return "square.grid.2x2"
        case .notetaker: return "record.circle"
        case .insights: return "chart.bar.xaxis"
        case .dictionary: return "character.book.closed"
        case .snippets: return "scissors"
        case .style: return "textformat.size"
        case .transforms: return "wand.and.stars"
        case .scratchpad: return "note.text"
        case .settings: return "gearshape"
        }
    }

    public static var primaryTabs: [DashboardTab] {
        [.home, .notetaker, .insights, .dictionary, .snippets, .style, .transforms, .scratchpad]
    }
}

public enum DictationMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case dictate = "Dictate"
    case edit = "Voice Edit"
    case translate = "Translate → EN"
    case scratchpad = "Scratchpad"
    case meeting = "Notetaker"

    public var id: String { rawValue }

    public var badgeLabel: String {
        switch self {
        case .dictate: return "DICTATE"
        case .edit: return "EDIT"
        case .translate: return "TRANSLATE"
        case .scratchpad: return "NOTE"
        case .meeting: return "MEETING"
        }
    }

    public var systemImage: String {
        switch self {
        case .dictate: return "waveform"
        case .edit: return "pencil.and.outline"
        case .translate: return "globe"
        case .scratchpad: return "note.text"
        case .meeting: return "person.2.wave.2"
        }
    }
}

public enum RecordingPhase: String, Equatable, Sendable {
    case idle
    case warmingUp
    case recording
    case transcribing
    case polishing
    case pasting
    case completed
    case error
    case cancelled
}

public enum ASRProvider: String, CaseIterable, Identifiable, Codable, Sendable {
    case hybrid = "hybrid"
    case localWhisper = "local_whisper"
    case appleSpeech = "apple_speech"
    case groq = "groq"
    case openai = "openai"
    case sarvam = "sarvam"
    case deepgram = "deepgram"
    case custom = "custom"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .hybrid: return "Hybrid Live + Turbo (Metal)"
        case .localWhisper: return "Local Whisper (Metal)"
        case .appleSpeech: return "Apple Speech (On-Device)"
        case .groq: return "Groq Whisper (BYOK)"
        case .openai: return "OpenAI Transcribe (BYOK)"
        case .sarvam: return "Sarvam AI (Indic/Hinglish)"
        case .deepgram: return "Deepgram Nova-3 (BYOK)"
        case .custom: return "Custom Endpoint (BYOK)"
        }
    }

    public var shortName: String {
        switch self {
        case .hybrid: return "Hybrid Metal"
        case .localWhisper: return "Whisper Metal"
        case .appleSpeech: return "Apple Speech"
        case .groq: return "Groq Cloud"
        case .openai: return "OpenAI"
        case .sarvam: return "Sarvam"
        case .deepgram: return "Deepgram"
        case .custom: return "Custom ASR"
        }
    }

    public var isLocal: Bool {
        switch self {
        case .hybrid, .localWhisper, .appleSpeech: return true
        default: return false
        }
    }

    public var keychainKey: KeychainService.KeyName? {
        switch self {
        case .groq: return .groqAPIKey
        case .openai: return .openAIAPIKey
        case .sarvam: return .sarvamAPIKey
        case .deepgram: return .deepgramAPIKey
        case .custom: return .customASRAPIKey
        default: return nil
        }
    }
}

public enum LLMProvider: String, CaseIterable, Identifiable, Codable, Sendable {
    case none = "none"
    case appleIntelligence = "apple_intelligence"
    case ollama = "ollama"
    case llamaServer = "llama_server"
    case groq = "groq"
    case openai = "openai"
    case anthropic = "anthropic"
    case gemini = "gemini"
    case custom = "custom"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .none: return "Deterministic Only (0ms)"
        case .appleIntelligence: return "Apple Intelligence (On-Device)"
        case .ollama: return "Ollama Local (127.0.0.1)"
        case .llamaServer: return "llama.cpp Server (Local)"
        case .groq: return "Groq Llama/Qwen (BYOK)"
        case .openai: return "OpenAI GPT (BYOK)"
        case .anthropic: return "Anthropic Claude (BYOK)"
        case .gemini: return "Google Gemini (BYOK)"
        case .custom: return "Custom OpenAI-Compat (BYOK)"
        }
    }

    public var shortName: String {
        switch self {
        case .none: return "Raw+Rules"
        case .appleIntelligence: return "Apple AI"
        case .ollama: return "Ollama"
        case .llamaServer: return "llama.cpp"
        case .groq: return "Groq LLM"
        case .openai: return "OpenAI LLM"
        case .anthropic: return "Claude"
        case .gemini: return "Gemini"
        case .custom: return "Custom LLM"
        }
    }

    public var isLocal: Bool {
        switch self {
        case .none, .appleIntelligence, .ollama, .llamaServer: return true
        default: return false
        }
    }
}

public enum HotkeyTrigger: String, CaseIterable, Identifiable, Codable, Sendable {
    case fn = "fn"
    case rightOption = "right_option"
    case rightCommand = "right_command"
    case optionSpace = "option_space"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .fn: return "Fn (Globe) Key"
        case .rightOption: return "Right Option (⌥)"
        case .rightCommand: return "Right Command (⌘)"
        case .optionSpace: return "Option + Space (⌥␣)"
        }
    }

    public var symbolLabel: String {
        switch self {
        case .fn: return "fn"
        case .rightOption: return "⌥R"
        case .rightCommand: return "⌘R"
        case .optionSpace: return "⌥␣"
        }
    }
}

public enum DictationLanguage: String, CaseIterable, Identifiable, Codable, Sendable {
    case auto = "auto"
    case englishIN = "en-IN"
    case englishUS = "en-US"
    case hindi = "hi"
    case punjabi = "pa"
    case hinglish = "hinglish"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .auto: return "Auto-Detect (99 langs)"
        case .englishIN: return "English (India)"
        case .englishUS: return "English (US)"
        case .hindi: return "Hindi (हिन्दी)"
        case .punjabi: return "Punjabi (ਪੰਜਾਬੀ)"
        case .hinglish: return "Hinglish (Code-Switch)"
        }
    }

    public var whisperCode: String {
        switch self {
        case .auto: return "auto"
        case .hinglish, .englishIN, .englishUS: return "en"
        case .hindi: return "hi"
        case .punjabi: return "pa"
        }
    }

    public var appleLocaleID: String {
        switch self {
        case .auto, .englishIN, .hinglish: return "en_IN"
        case .englishUS: return "en_US"
        case .hindi: return "hi_IN"
        case .punjabi: return "pa_IN"
        }
    }
}

public enum HUDPosition: String, CaseIterable, Identifiable, Codable, Sendable {
    case bottomCenter = "bottom_center"
    case topCenter = "top_center"
    case nearCursor = "near_cursor"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .bottomCenter: return "Bottom Center"
        case .topCenter: return "Top Center (Notch Pill)"
        case .nearCursor: return "Near Cursor"
        }
    }
}

public enum FormalityLevel: String, CaseIterable, Identifiable, Codable, Sendable {
    case casual = "Casual"
    case balanced = "Balanced"
    case formal = "Formal"
    case technical = "Technical"

    public var id: String { rawValue }
}

public enum AppearancePreference: String, CaseIterable, Identifiable, Codable, Sendable {
    case dark = "dark"
    case light = "light"
    case system = "system"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .dark: return "Obsidian Dark"
        case .light: return "Studio Light"
        case .system: return "System"
        }
    }
}

// MARK: - Core Data Models

public struct DictationRecord: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var createdAt: Date
    public var rawText: String
    public var cleanedText: String
    public var mode: DictationMode
    public var engineUsed: String
    public var llmUsed: String
    public var language: String
    public var appName: String
    public var appBundleID: String
    public var windowTitle: String
    public var styleProfileName: String
    public var durationSec: Double
    public var asrLatencyMs: Double
    public var llmLatencyMs: Double
    public var totalLatencyMs: Double
    public var wordCount: Int
    public var fillersRemoved: Int
    public var dictionaryHits: Int
    public var snippetUsed: String?
    public var audioPath: String?
    public var isFavorite: Bool

    public init(
        id: UUID = UUID(),
        createdAt: Date = Date(),
        rawText: String,
        cleanedText: String,
        mode: DictationMode = .dictate,
        engineUsed: String,
        llmUsed: String,
        language: String = "auto",
        appName: String = "",
        appBundleID: String = "",
        windowTitle: String = "",
        styleProfileName: String = "Natural",
        durationSec: Double = 0,
        asrLatencyMs: Double = 0,
        llmLatencyMs: Double = 0,
        totalLatencyMs: Double = 0,
        wordCount: Int = 0,
        fillersRemoved: Int = 0,
        dictionaryHits: Int = 0,
        snippetUsed: String? = nil,
        audioPath: String? = nil,
        isFavorite: Bool = false
    ) {
        self.id = id
        self.createdAt = createdAt
        self.rawText = rawText
        self.cleanedText = cleanedText
        self.mode = mode
        self.engineUsed = engineUsed
        self.llmUsed = llmUsed
        self.language = language
        self.appName = appName
        self.appBundleID = appBundleID
        self.windowTitle = windowTitle
        self.styleProfileName = styleProfileName
        self.durationSec = durationSec
        self.asrLatencyMs = asrLatencyMs
        self.llmLatencyMs = llmLatencyMs
        self.totalLatencyMs = totalLatencyMs
        self.wordCount = wordCount > 0 ? wordCount : Self.countWords(in: cleanedText)
        self.fillersRemoved = fillersRemoved
        self.dictionaryHits = dictionaryHits
        self.snippetUsed = snippetUsed
        self.audioPath = audioPath
        self.isFavorite = isFavorite
    }

    public static func countWords(in text: String) -> Int {
        text.split { $0.isWhitespace || $0.isNewline }.count
    }

    public var effectiveWPM: Int {
        guard durationSec >= 0.4, wordCount > 0 else { return 0 }
        return Int((Double(wordCount) / (durationSec / 60.0)).rounded())
    }
}

public struct DictionaryEntry: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var phrase: String
    public var replacement: String
    public var isStarred: Bool
    public var isAutoLearned: Bool
    public var frequencyUsed: Int
    public var source: String
    public var createdAt: Date
    public var modifiedAt: Date

    public init(
        id: UUID = UUID(),
        phrase: String,
        replacement: String = "",
        isStarred: Bool = false,
        isAutoLearned: Bool = false,
        frequencyUsed: Int = 0,
        source: String = "manual",
        createdAt: Date = Date(),
        modifiedAt: Date = Date()
    ) {
        self.id = id
        self.phrase = phrase
        self.replacement = replacement.isEmpty ? phrase : replacement
        self.isStarred = isStarred
        self.isAutoLearned = isAutoLearned
        self.frequencyUsed = frequencyUsed
        self.source = source
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
    }
}

public struct SnippetEntry: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var trigger: String
    public var expansion: String
    public var category: String
    public var isEnabled: Bool
    public var usageCount: Int
    public var createdAt: Date
    public var modifiedAt: Date

    public init(
        id: UUID = UUID(),
        trigger: String,
        expansion: String,
        category: String = "General",
        isEnabled: Bool = true,
        usageCount: Int = 0,
        createdAt: Date = Date(),
        modifiedAt: Date = Date()
    ) {
        self.id = id
        self.trigger = trigger
        self.expansion = expansion
        self.category = category
        self.isEnabled = isEnabled
        self.usageCount = usageCount
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
    }
}

public enum PreferredSpeedMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case inherit = "inherit"
    case hinglish = "hinglish"
    case fastEN = "fast_en"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .inherit: return "Follow Top Bar"
        case .hinglish: return "🇮🇳 Hinglish + EN"
        case .fastEN: return "⚡ Fast EN"
        }
    }
}

public struct StyleProfile: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var matchBundleIDs: [String]
    public var matchAppKeywords: [String]
    public var formality: FormalityLevel
    public var allowEmojis: Bool
    public var preserveCodeSwitching: Bool
    public var removeFillers: Bool
    public var autoPunctuate: Bool
    public var customInstructions: String
    public var preferredMode: PreferredSpeedMode
    public var isDefault: Bool
    public var isEnabled: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        matchBundleIDs: [String] = [],
        matchAppKeywords: [String] = [],
        formality: FormalityLevel = .balanced,
        allowEmojis: Bool = false,
        preserveCodeSwitching: Bool = true,
        removeFillers: Bool = true,
        autoPunctuate: Bool = true,
        customInstructions: String = "",
        preferredMode: PreferredSpeedMode = .inherit,
        isDefault: Bool = false,
        isEnabled: Bool = true
    ) {
        self.id = id
        self.name = name
        self.matchBundleIDs = matchBundleIDs
        self.matchAppKeywords = matchAppKeywords
        self.formality = formality
        self.allowEmojis = allowEmojis
        self.preserveCodeSwitching = preserveCodeSwitching
        self.removeFillers = removeFillers
        self.autoPunctuate = autoPunctuate
        self.customInstructions = customInstructions
        self.preferredMode = preferredMode
        self.isDefault = isDefault
        self.isEnabled = isEnabled
    }

    public func matches(bundleID: String, appName: String) -> Bool {
        guard isEnabled else { return false }
        let b = bundleID.lowercased()
        let n = appName.lowercased()
        if matchBundleIDs.contains(where: { !$0.isEmpty && b.contains($0.lowercased()) }) {
            return true
        }
        if matchAppKeywords.contains(where: { !$0.isEmpty && (n.contains($0.lowercased()) || b.contains($0.lowercased())) }) {
            return true
        }
        return false
    }
}

public struct TransformPreset: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var iconName: String
    public var category: String
    public var promptTemplate: String
    public var isBuiltIn: Bool
    public var usageCount: Int
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        iconName: String = "wand.and.stars",
        category: String = "Rewrite",
        promptTemplate: String,
        isBuiltIn: Bool = false,
        usageCount: Int = 0,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.iconName = iconName
        self.category = category
        self.promptTemplate = promptTemplate
        self.isBuiltIn = isBuiltIn
        self.usageCount = usageCount
        self.createdAt = createdAt
    }
}

public struct ScratchpadNote: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var title: String
    public var content: String
    public var isPinned: Bool
    public var createdAt: Date
    public var modifiedAt: Date

    public init(
        id: UUID = UUID(),
        title: String = "Untitled Note",
        content: String = "",
        isPinned: Bool = false,
        createdAt: Date = Date(),
        modifiedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.content = content
        self.isPinned = isPinned
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
    }

    public var preview: String {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "Empty note — click dictate or start typing" }
        return String(trimmed.prefix(140))
    }
}

public struct MeetingChatMessage: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var role: String
    public var content: String
    public var createdAt: Date

    public init(id: UUID = UUID(), role: String, content: String, createdAt: Date = Date()) {
        self.id = id
        self.role = role
        self.content = content
        self.createdAt = createdAt
    }
}

public struct MeetingRecord: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var title: String
    public var createdAt: Date
    public var endedAt: Date?
    public var durationSec: Double
    public var transcript: String
    public var summary: String
    public var keyDecisions: String
    public var actionItems: String
    public var calendarEventID: String?
    public var participants: String
    public var chatHistory: [MeetingChatMessage]

    public init(
        id: UUID = UUID(),
        title: String,
        createdAt: Date = Date(),
        endedAt: Date? = nil,
        durationSec: Double = 0,
        transcript: String = "",
        summary: String = "",
        keyDecisions: String = "",
        actionItems: String = "",
        calendarEventID: String? = nil,
        participants: String = "",
        chatHistory: [MeetingChatMessage] = []
    ) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.endedAt = endedAt
        self.durationSec = durationSec
        self.transcript = transcript
        self.summary = summary
        self.keyDecisions = keyDecisions
        self.actionItems = actionItems
        self.calendarEventID = calendarEventID
        self.participants = participants
        self.chatHistory = chatHistory
    }
}

public struct CalendarMeetingItem: Identifiable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var startDate: Date
    public var endDate: Date
    public var participants: String

    public init(id: String, title: String, startDate: Date, endDate: Date, participants: String = "") {
        self.id = id
        self.title = title
        self.startDate = startDate
        self.endDate = endDate
        self.participants = participants
    }
}

// MARK: - Context, Analytics & Model Info

public struct AppContextSnapshot: Equatable, Sendable {
    public var appName: String
    public var bundleID: String
    public var windowTitle: String
    public var selectedText: String
    public var surroundingText: String
    public var browserURL: String?
    public var ocrHint: String?
    public var charBeforeCaret: String?
    public var capturedAt: Date

    public init(
        appName: String = "",
        bundleID: String = "",
        windowTitle: String = "",
        selectedText: String = "",
        surroundingText: String = "",
        browserURL: String? = nil,
        ocrHint: String? = nil,
        charBeforeCaret: String? = nil,
        capturedAt: Date = Date()
    ) {
        self.appName = appName
        self.bundleID = bundleID
        self.windowTitle = windowTitle
        self.selectedText = selectedText
        self.surroundingText = surroundingText
        self.browserURL = browserURL
        self.ocrHint = ocrHint
        self.charBeforeCaret = charBeforeCaret
        self.capturedAt = capturedAt
    }

    public var isEmpty: Bool {
        appName.isEmpty && bundleID.isEmpty && windowTitle.isEmpty && selectedText.isEmpty
    }

    public static let empty = AppContextSnapshot()
}

public struct DailyWordStat: Identifiable, Equatable, Sendable {
    public var id: String { dateKey }
    public var dateKey: String
    public var date: Date
    public var wordCount: Int
    public var sessionCount: Int

    public init(dateKey: String, date: Date, wordCount: Int, sessionCount: Int) {
        self.dateKey = dateKey
        self.date = date
        self.wordCount = wordCount
        self.sessionCount = sessionCount
    }
}

public struct AppUsageStat: Identifiable, Equatable, Sendable {
    public var id: String { appName }
    public var appName: String
    public var wordCount: Int
    public var sessionCount: Int

    public init(appName: String, wordCount: Int, sessionCount: Int) {
        self.appName = appName
        self.wordCount = wordCount
        self.sessionCount = sessionCount
    }
}

public struct UserStats: Equatable, Sendable {
    public var totalWords: Int
    public var totalDictations: Int
    public var totalNotes: Int
    public var totalMeetings: Int
    public var streakDays: Int
    public var averageWPM: Int
    public var averageLatencyMs: Double
    public var totalFillersRemoved: Int
    public var totalDictionaryHits: Int
    public var estimatedMinutesSaved: Double
    public var dailyStats: [DailyWordStat]
    public var topApps: [AppUsageStat]

    public init(
        totalWords: Int = 0,
        totalDictations: Int = 0,
        totalNotes: Int = 0,
        totalMeetings: Int = 0,
        streakDays: Int = 0,
        averageWPM: Int = 0,
        averageLatencyMs: Double = 0,
        totalFillersRemoved: Int = 0,
        totalDictionaryHits: Int = 0,
        estimatedMinutesSaved: Double = 0,
        dailyStats: [DailyWordStat] = [],
        topApps: [AppUsageStat] = []
    ) {
        self.totalWords = totalWords
        self.totalDictations = totalDictations
        self.totalNotes = totalNotes
        self.totalMeetings = totalMeetings
        self.streakDays = streakDays
        self.averageWPM = averageWPM
        self.averageLatencyMs = averageLatencyMs
        self.totalFillersRemoved = totalFillersRemoved
        self.totalDictionaryHits = totalDictionaryHits
        self.estimatedMinutesSaved = estimatedMinutesSaved
        self.dailyStats = dailyStats
        self.topApps = topApps
    }

    public var formattedTotalWords: String {
        if totalWords >= 1000 {
            let k = Double(totalWords) / 1000.0
            return k >= 10 ? String(format: "%.0fK", k) : String(format: "%.1fK", k)
        }
        return "\(totalWords)"
    }
}

public struct LocalModelInfo: Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var fileName: String
    public var filePath: String
    public var sizeBytes: Int64
    public var languageSummary: String
    public var downloadURL: String?
    public var isInstalled: Bool
    public var isVAD: Bool

    public init(
        id: String,
        name: String,
        fileName: String,
        filePath: String,
        sizeBytes: Int64,
        languageSummary: String,
        downloadURL: String? = nil,
        isInstalled: Bool,
        isVAD: Bool = false
    ) {
        self.id = id
        self.name = name
        self.fileName = fileName
        self.filePath = filePath
        self.sizeBytes = sizeBytes
        self.languageSummary = languageSummary
        self.downloadURL = downloadURL
        self.isInstalled = isInstalled
        self.isVAD = isVAD
    }

    public var formattedSize: String {
        let mb = Double(sizeBytes) / 1_048_576.0
        if mb >= 1000 {
            return String(format: "%.2f GB", mb / 1024.0)
        }
        return String(format: "%.0f MB", mb)
    }
}

public struct VoiceProfileReport: Codable, Equatable, Sendable {
    public var generatedAt: Date
    public var headline: String
    public var summary: String
    public var topStrengths: [String]
    public var vocabularyHighlights: [String]
    public var styleTips: [String]

    public init(
        generatedAt: Date = Date(),
        headline: String,
        summary: String,
        topStrengths: [String] = [],
        vocabularyHighlights: [String] = [],
        styleTips: [String] = []
    ) {
        self.generatedAt = generatedAt
        self.headline = headline
        self.summary = summary
        self.topStrengths = topStrengths
        self.vocabularyHighlights = vocabularyHighlights
        self.styleTips = styleTips
    }
}

public struct PermissionsSnapshot: Equatable, Sendable {
    public var accessibilityTrusted: Bool
    public var listenEventsTrusted: Bool
    public var postEventsTrusted: Bool
    public var microphoneStatus: String
    public var speechStatus: String
    public var calendarAuthorized: Bool
    public var appleIntelligenceAvailable: Bool

    public init(
        accessibilityTrusted: Bool = false,
        listenEventsTrusted: Bool = false,
        postEventsTrusted: Bool = false,
        microphoneStatus: String = "unknown",
        speechStatus: String = "unknown",
        calendarAuthorized: Bool = false,
        appleIntelligenceAvailable: Bool = false
    ) {
        self.accessibilityTrusted = accessibilityTrusted
        self.listenEventsTrusted = listenEventsTrusted
        self.postEventsTrusted = postEventsTrusted
        self.microphoneStatus = microphoneStatus
        self.speechStatus = speechStatus
        self.calendarAuthorized = calendarAuthorized
        self.appleIntelligenceAvailable = appleIntelligenceAvailable
    }
}

public struct WisprImportReport: Equatable, Sendable {
    public var dictionaryImported: Int
    public var snippetsImported: Int
    public var notesImported: Int
    public var historyImported: Int
    public var sourcePath: String

    public init(
        dictionaryImported: Int = 0,
        snippetsImported: Int = 0,
        notesImported: Int = 0,
        historyImported: Int = 0,
        sourcePath: String = ""
    ) {
        self.dictionaryImported = dictionaryImported
        self.snippetsImported = snippetsImported
        self.notesImported = notesImported
        self.historyImported = historyImported
        self.sourcePath = sourcePath
    }

    public var totalImported: Int {
        dictionaryImported + snippetsImported + notesImported + historyImported
    }
}

public struct HUDStateSnapshot: Equatable, Sendable {
    public var phase: RecordingPhase
    public var mode: DictationMode
    public var activeAppName: String
    public var styleName: String
    public var partialTranscript: String
    public var statusMessage: String
    public var audioLevels: [Float]
    public var elapsedSeconds: Double
    public var isLockedHandsFree: Bool
    public var lastLatencyMs: Double
    public var lastWordCount: Int

    public init(
        phase: RecordingPhase = .idle,
        mode: DictationMode = .dictate,
        activeAppName: String = "",
        styleName: String = "Natural",
        partialTranscript: String = "",
        statusMessage: String = "",
        audioLevels: [Float] = Array(repeating: 0, count: 24),
        elapsedSeconds: Double = 0,
        isLockedHandsFree: Bool = false,
        lastLatencyMs: Double = 0,
        lastWordCount: Int = 0
    ) {
        self.phase = phase
        self.mode = mode
        self.activeAppName = activeAppName
        self.styleName = styleName
        self.partialTranscript = partialTranscript
        self.statusMessage = statusMessage
        self.audioLevels = audioLevels
        self.elapsedSeconds = elapsedSeconds
        self.isLockedHandsFree = isLockedHandsFree
        self.lastLatencyMs = lastLatencyMs
        self.lastWordCount = lastWordCount
    }
}

public struct PipelineResult: Equatable, Sendable {
    public var rawText: String
    public var deterministicText: String
    public var cleanedText: String
    public var llmUsed: String
    public var llmLatencyMs: Double
    public var fillersRemoved: Int
    public var dictionaryHits: Int
    public var snippetUsed: String?
    public var styleProfileName: String

    public init(
        rawText: String,
        deterministicText: String,
        cleanedText: String,
        llmUsed: String,
        llmLatencyMs: Double,
        fillersRemoved: Int,
        dictionaryHits: Int,
        snippetUsed: String?,
        styleProfileName: String
    ) {
        self.rawText = rawText
        self.deterministicText = deterministicText
        self.cleanedText = cleanedText
        self.llmUsed = llmUsed
        self.llmLatencyMs = llmLatencyMs
        self.fillersRemoved = fillersRemoved
        self.dictionaryHits = dictionaryHits
        self.snippetUsed = snippetUsed
        self.styleProfileName = styleProfileName
    }
}

public struct ASRResult: Equatable, Sendable {
    public var text: String
    public var engineUsed: String
    public var detectedLanguage: String
    public var latencyMs: Double

    public init(text: String, engineUsed: String, detectedLanguage: String = "auto", latencyMs: Double) {
        self.text = text
        self.engineUsed = engineUsed
        self.detectedLanguage = detectedLanguage
        self.latencyMs = latencyMs
    }
}
