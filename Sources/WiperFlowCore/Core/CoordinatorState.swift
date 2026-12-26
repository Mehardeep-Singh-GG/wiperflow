import Foundation
import Observation

/// Shared Observable state & command contract between AppCoordinator (App/) and SwiftUI Views (UI/).
/// Defined in Core so UI views and engines can compile concurrently without circular dependencies.
@MainActor
@Observable
public final class CoordinatorState {
    // Navigation & Theme
    public var selectedTab: DashboardTab = .home
    public var searchQuery: String = ""

    // Settings
    public var settings: SettingsStore

    // Live Recording & HUD State
    public var phase: RecordingPhase = .idle
    public var currentMode: DictationMode = .dictate
    public var partialTranscript: String = ""
    public var liveAudioLevels: [Float] = Array(repeating: 0, count: 24)
    public var systemAudioLevels: [Float] = Array(repeating: 0, count: 24)
    public var recordingElapsedSec: Double = 0
    public var isLockedHandsFree: Bool = false
    public var statusBanner: String? = nil
    public var lastLatencyMs: Double = 0
    public var lastWordCount: Int = 0
    public var lastRawText: String = ""
    public var lastCleanedText: String = ""
    public var activeTargetAppName: String = ""
    public var activeStyleName: String = "Natural"

    // Engine Health
    public var whisperServerHealthy: Bool = false
    public var whisperServerStatus: String = "Standby"
    public var appleIntelligenceAvailable: Bool = false
    public var appleSpeechSupported: Bool = false
    public var installedModels: [LocalModelInfo] = []
    public var modelDownloadProgress: [String: Double] = [:]
    public var wisprFlowRunning: Bool = false
    public var wisprFlowDatabaseFound: Bool = false
    public var permissions: PermissionsSnapshot = PermissionsSnapshot()
    public var eventTapActive: Bool = false
    public var lastHotkeyDebug: String = ""
    public var availableMicrophones: [(uid: String, name: String)] = []

    // Persisted Data
    public var dictations: [DictationRecord] = []
    public var dictionaryEntries: [DictionaryEntry] = []
    public var snippets: [SnippetEntry] = []
    public var styleProfiles: [StyleProfile] = []
    public var transformPresets: [TransformPreset] = []
    public var notes: [ScratchpadNote] = []
    public var meetings: [MeetingRecord] = []
    public var upcomingCalendarEvents: [CalendarMeetingItem] = []
    public var stats: UserStats = UserStats()
    public var voiceProfile: VoiceProfileReport? = nil

    // Meeting Recording
    public var isMeetingRecording: Bool = false
    public var activeMeetingID: UUID? = nil
    public var liveMeetingTranscript: String = ""
    public var meetingElapsedSec: Double = 0
    public var isGeneratingSummary: Bool = false
    public var isGeneratingVoiceProfile: Bool = false
    public var playingAudioDictationID: UUID? = nil
    public var retranscribingDictationID: UUID? = nil
    public var launchAtLoginEnabled: Bool = false
    public var isTestingMic: Bool = false
    public var isDownloadingOnboardingModels: Bool = false

    // Software Updates
    public var availableUpdate: AppReleaseInfo? = nil
    public var isCheckingForUpdates: Bool = false
    public var isInstallingUpdate: Bool = false
    public var updateDownloadProgress: Double = 0
    public var updateStatusMessage: String? = nil

    // Sandbox / Transform Tester
    public var transformSandboxInput: String = ""
    public var transformSandboxOutput: String = ""
    public var isRunningTransform: Bool = false

    // Command Callbacks wired by AppCoordinator
    public var onToggleDictation: ((DictationMode) -> Void)?
    public var onStartDictation: ((DictationMode) -> Void)?
    public var onStopDictation: (() -> Void)?
    public var onCancelDictation: (() -> Void)?
    public var onDictateIntoNote: ((UUID) -> Void)?
    public var onRevertLastToRaw: (() -> Void)?
    public var onPasteLastDictation: (() -> Void)?
    public var onShowHUDPreview: (() -> Void)?
    public var onRunDemoSample: (() -> Void)?

    // Data Callbacks
    public var onRefreshData: (() -> Void)?
    public var onToggleFavoriteDictation: ((UUID) -> Void)?
    public var onDeleteDictation: ((UUID) -> Void)?
    public var onTogglePlayAudio: ((DictationRecord) -> Void)?
    public var onExportAudio: ((DictationRecord) -> Void)?
    public var onRetranscribeDictation: ((DictationRecord) async -> Void)?
    public var onOpenRecordingsFolder: (() -> Void)?
    public var onSetLaunchAtLogin: ((Bool) -> Void)?
    public var onToggleMicTest: (() -> Void)?
    public var onDownloadRecommendedModels: (() async -> Void)?
    public var onSaveDictionaryEntry: ((DictionaryEntry) -> Void)?
    public var onDeleteDictionaryEntry: ((UUID) -> Void)?
    public var onSaveSnippet: ((SnippetEntry) -> Void)?
    public var onDeleteSnippet: ((UUID) -> Void)?
    public var onSaveStyleProfile: ((StyleProfile) -> Void)?
    public var onDeleteStyleProfile: ((UUID) -> Void)?
    public var onSaveTransformPreset: ((TransformPreset) -> Void)?
    public var onDeleteTransformPreset: ((UUID) -> Void)?
    public var onRunTransform: ((String, TransformPreset) async -> String)?
    public var onSaveNote: ((ScratchpadNote) -> Void)?
    public var onDeleteNote: ((UUID) -> Void)?
    public var onPolishNote: ((UUID) async -> Void)?
    public var onExtractNoteTodos: ((UUID) async -> Void)?

    // Meeting & Calendar Callbacks
    public var onConnectCalendar: (() async -> Void)?
    public var onStartMeeting: ((String, String?, String) -> Void)?
    public var onStopMeeting: (() async -> Void)?
    public var onRegenerateMeetingSummary: ((UUID) async -> Void)?
    public var onAskMeetingQuestion: ((UUID, String) async -> String)?
    public var onDeleteMeeting: ((UUID) -> Void)?

    // Voice Profile & System Callbacks
    public var onGenerateVoiceProfile: (() async -> Void)?
    public var onRestartWhisperServer: (() async -> Void)?
    public var onDownloadModel: ((LocalModelInfo) async -> Void)?
    public var onImportFromWisprFlow: (() async -> WisprImportReport?)?
    public var onRefreshPermissions: (() -> Void)?
    public var onRequestAccessibility: (() -> Void)?
    public var onRequestInputMonitoring: (() -> Void)?
    public var onToggleSpeedMode: (() -> Void)?
    public var onOpenSystemSettingsPane: ((String) -> Void)?
    public var onSaveAPIKey: ((KeychainService.KeyName, String) -> Void)?
    public var onDeleteAPIKey: ((KeychainService.KeyName) -> Void)?
    public var onHasAPIKey: ((KeychainService.KeyName) -> Bool)?
    public var onCheckForUpdates: ((Bool) async -> Void)?
    public var onInstallUpdate: (() async -> Void)?
    public var onQuitApp: (() -> Void)?

    public init(settings: SettingsStore = SettingsStore()) {
        self.settings = settings
    }

    public var filteredDictations: [DictationRecord] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return dictations }
        return dictations.filter {
            $0.cleanedText.lowercased().contains(q)
                || $0.rawText.lowercased().contains(q)
                || $0.appName.lowercased().contains(q)
                || $0.engineUsed.lowercased().contains(q)
        }
    }

    public var setupCompletionCount: Int {
        var count = 0
        if settings.triedDictation || stats.totalDictations > 0 { count += 1 }
        if settings.connectedCalendar || permissions.calendarAuthorized { count += 1 }
        if settings.importedFromWispr || !dictionaryEntries.isEmpty { count += 1 }
        if permissions.accessibilityTrusted && permissions.listenEventsTrusted { count += 1 }
        return count
    }

    public func showToast(_ message: String) {
        statusBanner = message
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            if self.statusBanner == message {
                self.statusBanner = nil
            }
        }
    }
}
