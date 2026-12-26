import Foundation
import AppKit
import AVFoundation
import ServiceManagement
import UniformTypeIdentifiers
import EventKit
import Speech
import ApplicationServices
import CoreGraphics

@MainActor
public final class AppCoordinator {
    public let state: CoordinatorState
    public let db: DatabaseManager
    public let audioEngine = AudioCaptureEngine()
    public let systemAudio = SystemAudioCapturer()
    public let asrRouter = ASRRouter()
    public let pipeline = PostProcessingPipeline.shared
    public let hotkeyManager = HotkeyManager()
    public let mediaDucking = MediaDuckingService()
    public let hudController = FloatingHUDController()
    public let menuBarController: MenuBarController

    private var eventStore = EKEventStore()
    private var activeContext: AppContextSnapshot = .empty
    private var activeNoteTargetID: UUID?
    private var recordingTimerTask: Task<Void, Never>?
    private var meetingTimerTask: Task<Void, Never>?
    private var permissionWatchTask: Task<Void, Never>?
    private var activeObserver: NSObjectProtocol?
    private var appActivateObserver: NSObjectProtocol?
    private var lastExternalApp: NSRunningApplication?
    private var activeMeetingRecord: MeetingRecord?
    private var isStarted = false
    private var lastInjectedText: String = ""
    private var lastRawSnapshot: String = ""
    private var audioPlayer: AVAudioPlayer?
    private var audioPlaybackMonitor: Task<Void, Never>?
    private var micTestTimeoutTask: Task<Void, Never>?
    // Background pause-chunked streaming state (makes 60-90s dictations paste in ~1s!)
    private var streamChunkCursor: Int = 0
    private var streamCommittedChunks: [String] = []
    private var inFlightChunkTask: Task<Void, Never>?
    private var streamChunkFailed: Bool = false
    private var activeSessionModelPath: String? = nil
    private var activeSessionLanguage: DictationLanguage? = nil
    private var lastPasteTime: CFAbsoluteTime?
    private var lastPasteBundleID: String?
    private var lastPasteWindowTitle: String?
    private var lastPasteEndedWithWhitespace: Bool = false

    public init(state: CoordinatorState? = nil, db: DatabaseManager = .shared) {
        self.state = state ?? CoordinatorState()
        self.db = db
        self.menuBarController = MenuBarController(state: self.state)
        wireCallbacks()
    }

    // MARK: - Lifecycle

    public func start(openDashboard: (() -> Void)? = nil) {
        guard !isStarted else { return }
        isStarted = true

        menuBarController.onOpenDashboard = openDashboard
        menuBarController.start()

        hudController.onStopTapped = { [weak self] in
            self?.stopDictation()
        }
        hudController.onCancelTapped = { [weak self] in
            self?.cancelDictation()
        }
        hudController.onRevertTapped = { [weak self] in
            self?.revertLastToRaw()
        }

        // Wire live audio level & buffer callbacks
        audioEngine.onLevelsUpdate = { [weak self] levels in
            Task { @MainActor in
                guard let self else { return }
                self.state.liveAudioLevels = levels
                if self.state.phase == .recording {
                    self.pushHUDUpdate()
                }
            }
        }
        audioEngine.onAudioBuffer = { [weak self] buffer in
            guard let self else { return }
            self.asrRouter.feedAudioBuffer(buffer)
        }

        systemAudio.onSystemLevels = { [weak self] levels in
            Task { @MainActor in
                self?.state.systemAudioLevels = levels
            }
        }

        // Wire hotkeys
        hotkeyManager.onStart = { [weak self] mode in
            Task { @MainActor in
                self?.startDictation(mode: mode)
            }
        }
        hotkeyManager.onStop = { [weak self] in
            Task { @MainActor in
                self?.stopDictation()
            }
        }
        hotkeyManager.onCancel = { [weak self] in
            Task { @MainActor in
                self?.cancelDictation(silent: false)
            }
        }
        hotkeyManager.onSilentCancel = { [weak self] in
            Task { @MainActor in
                self?.cancelDictation(silent: true)
            }
        }
        hotkeyManager.onLatchHandsFree = { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.state.isLockedHandsFree = true
                self.pushHUDUpdate()
            }
        }
        hotkeyManager.onRevertLast = { [weak self] in
            Task { @MainActor in
                self?.revertLastToRaw()
            }
        }
        hotkeyManager.onUserEditingKey = { [weak self] in
            Task { @MainActor in
                self?.lastPasteTime = nil
            }
        }
        hotkeyManager.onDebugKeyEvent = { [weak self] msg in
            Task { @MainActor in
                self?.state.lastHotkeyDebug = msg
            }
        }

        refreshData()
        refreshPermissions()
        refreshEngineMeta()
        refreshLaunchAtLoginStatus()

        hotkeyManager.start(
            trigger: state.settings.hotkeyTrigger,
            doubleTapEnabled: state.settings.doubleTapHandsFreeEnabled
        )
        state.eventTapActive = hotkeyManager.isUsingEventTap

        // Refresh permissions & Wispr Flow coexistence whenever app becomes active
        activeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.refreshPermissions()
                self?.refreshEngineMeta()
            }
        }

        // Track the last external app so even clicking Start Dictating pastes back into that highlighted text field!
        appActivateObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            if app.bundleIdentifier != Bundle.main.bundleIdentifier {
                Task { @MainActor in
                    guard let self else { return }
                    if self.lastExternalApp?.bundleIdentifier != app.bundleIdentifier {
                        self.lastPasteTime = nil
                    }
                    self.lastExternalApp = app
                }
            }
        }

        // Poll lightly while Accessibility / Input Monitoring are missing so EventTap auto-upgrades with zero restart
        startPermissionWatcher()

        // Warm up Whisper Metal server & Apple Intelligence asynchronously
        Task {
            await warmupEngines()
        }

        // Non-blocking throttled update check (every 6 hours when enabled)
        if state.settings.autoCheckUpdates {
            let nowTs = Date().timeIntervalSince1970
            if nowTs - state.settings.lastUpdateCheckAt >= 21_600 {
                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(4))
                    await self?.checkForUpdates(manual: false)
                }
            }
        }
    }

    public func shutdown() {
        permissionWatchTask?.cancel()
        permissionWatchTask = nil
        if let activeObserver {
            NotificationCenter.default.removeObserver(activeObserver)
            self.activeObserver = nil
        }
        if let appActivateObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(appActivateObserver)
            self.appActivateObserver = nil
        }
        hotkeyManager.stop()
        recordingTimerTask?.cancel()
        meetingTimerTask?.cancel()
        audioEngine.stopPreRoll()
        asrRouter.shutdown()
        menuBarController.stop()
        hudController.update(HUDStateSnapshot(phase: .idle), position: state.settings.hudPosition)
    }

    public func reloadHotkeys() {
        hotkeyManager.start(
            trigger: state.settings.hotkeyTrigger,
            doubleTapEnabled: state.settings.doubleTapHandsFreeEnabled
        )
        state.eventTapActive = hotkeyManager.isGlobalListenerActive
        DiagnosticLog.write("AppCoordinator reloadHotkeys AX=\(AXIsProcessTrusted()) Listen=\(CGPreflightListenEventAccess()) \(hotkeyManager.listenerSummary)")
    }

    private func startPermissionWatcher() {
        permissionWatchTask?.cancel()
        permissionWatchTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { break }
                if self.state.permissions.accessibilityTrusted && self.hotkeyManager.isGlobalListenerActive {
                    break
                }
                try? await Task.sleep(for: .milliseconds(1500))
                let axTrusted = AXIsProcessTrusted()
                let listenTrusted = CGPreflightListenEventAccess()
                let postTrusted = CGPreflightPostEventAccess()
                let hadAX = self.state.permissions.accessibilityTrusted
                self.state.permissions.accessibilityTrusted = axTrusted
                self.state.permissions.listenEventsTrusted = listenTrusted
                self.state.permissions.postEventsTrusted = postTrusted

                if (!hadAX && axTrusted) {
                    // Crucial macOS TCC rule: an event tap created BEFORE Accessibility was granted
                    // receives zero events until destroyed & recreated!
                    self.hotkeyManager.recreateListeners()
                    self.state.eventTapActive = self.hotkeyManager.isGlobalListenerActive
                    DiagnosticLog.write("Permission upgrade recreated AX=\(axTrusted) Listen=\(listenTrusted) \(self.hotkeyManager.listenerSummary)")
                    self.state.showToast("Global fn hotkey & auto-paste active!")
                } else if (!self.hotkeyManager.isGlobalListenerActive && (axTrusted || listenTrusted)) || (!self.hotkeyManager.isHIDActive && listenTrusted) || (!self.hotkeyManager.isUsingEventTap && axTrusted) {
                    let upgraded = self.hotkeyManager.upgradeToEventTapIfPossible()
                    self.state.eventTapActive = self.hotkeyManager.isGlobalListenerActive
                    if upgraded {
                        DiagnosticLog.write("Permission upgrade active AX=\(axTrusted) Listen=\(listenTrusted) \(self.hotkeyManager.listenerSummary)")
                        self.state.showToast("Global fn hotkey & auto-paste active!")
                    }
                }
            }
        }
    }

    // MARK: - Wiring

    private func wireCallbacks() {
        state.onToggleDictation = { [weak self] mode in
            self?.toggleDictation(mode: mode)
        }
        state.onStartDictation = { [weak self] mode in
            self?.startDictation(mode: mode)
        }
        state.onStopDictation = { [weak self] in
            self?.stopDictation()
        }
        state.onCancelDictation = { [weak self] in
            self?.cancelDictation()
        }
        state.onDictateIntoNote = { [weak self] noteID in
            self?.activeNoteTargetID = noteID
            self?.startDictation(mode: .scratchpad)
        }
        state.onRevertLastToRaw = { [weak self] in
            self?.revertLastToRaw()
        }
        state.onPasteLastDictation = { [weak self] in
            guard let self, !self.state.lastCleanedText.isEmpty else { return }
            let text = self.state.lastCleanedText
            Task {
                _ = await TextInjector.insertAtCursor(text, restoreClipboard: self.state.settings.restoreClipboardEnabled)
            }
        }
        state.onShowHUDPreview = { [weak self] in
            guard let self else { return }
            let demoLevels: [Float] = (0..<24).map { i in
                let x = Double(i) / 23.0
                return Float(0.25 + 0.65 * abs(sin(x * .pi * 2.4)))
            }
            let preview = HUDStateSnapshot(
                phase: .recording,
                mode: .dictate,
                activeAppName: self.activeContext.appName.isEmpty ? "Notes" : self.activeContext.appName,
                styleName: self.state.activeStyleName,
                partialTranscript: "WiperFlow running 100% locally on Apple Silicon Metal…",
                statusMessage: "",
                audioLevels: demoLevels,
                elapsedSeconds: 4.2,
                isLockedHandsFree: true,
                lastLatencyMs: self.state.lastLatencyMs,
                lastWordCount: self.state.lastWordCount
            )
            self.hudController.showPreview(preview, position: self.state.settings.hudPosition)
        }
        state.onRunDemoSample = { [weak self] in
            Task { @MainActor in
                await self?.runDemoSampleDictation()
            }
        }

        // Data
        state.onRefreshData = { [weak self] in
            self?.refreshData()
            self?.refreshPermissions()
            self?.refreshEngineMeta()
            self?.reloadHotkeys()
        }
        state.onToggleFavoriteDictation = { [weak self] id in
            guard let self else { return }
            self.db.toggleDictationFavorite(id: id)
            self.refreshData()
        }
        state.onDeleteDictation = { [weak self] id in
            guard let self else { return }
            if let existing = self.state.dictations.first(where: { $0.id == id }),
               let path = existing.audioPath,
               !path.isEmpty {
                if self.state.playingAudioDictationID == id {
                    self.stopAudioPlayback()
                }
                try? FileManager.default.removeItem(atPath: path)
            }
            self.db.deleteDictation(id: id)
            self.refreshData()
        }
        state.onTogglePlayAudio = { [weak self] record in
            self?.togglePlayAudio(record)
        }
        state.onExportAudio = { [weak self] record in
            self?.exportAudio(record)
        }
        state.onRetranscribeDictation = { [weak self] record in
            await self?.retranscribeDictation(record)
        }
        state.onOpenRecordingsFolder = { [weak self] in
            self?.openRecordingsFolder()
        }
        state.onSetLaunchAtLogin = { [weak self] enabled in
            self?.setLaunchAtLogin(enabled)
        }
        state.onToggleMicTest = { [weak self] in
            self?.toggleMicTest()
        }
        state.onDownloadRecommendedModels = { [weak self] in
            await self?.downloadRecommendedModels()
        }
        state.onSaveDictionaryEntry = { [weak self] entry in
            guard let self else { return }
            self.db.upsertDictionaryEntry(entry)
            self.refreshData()
            self.state.showToast("Saved dictionary entry '\(entry.phrase)'")
        }
        state.onDeleteDictionaryEntry = { [weak self] id in
            guard let self else { return }
            self.db.deleteDictionaryEntry(id: id)
            self.refreshData()
        }
        state.onSaveSnippet = { [weak self] snippet in
            guard let self else { return }
            self.db.upsertSnippet(snippet)
            self.refreshData()
            self.state.showToast("Saved snippet '\(snippet.trigger)'")
        }
        state.onDeleteSnippet = { [weak self] id in
            guard let self else { return }
            self.db.deleteSnippet(id: id)
            self.refreshData()
        }
        state.onSaveStyleProfile = { [weak self] profile in
            guard let self else { return }
            self.db.upsertStyleProfile(profile)
            self.refreshData()
            self.state.showToast("Saved style '\(profile.name)'")
        }
        state.onDeleteStyleProfile = { [weak self] id in
            guard let self else { return }
            self.db.deleteStyleProfile(id: id)
            self.refreshData()
        }
        state.onSaveTransformPreset = { [weak self] preset in
            guard let self else { return }
            self.db.upsertTransformPreset(preset)
            self.refreshData()
            self.state.showToast("Saved transform '\(preset.name)'")
        }
        state.onDeleteTransformPreset = { [weak self] id in
            guard let self else { return }
            self.db.deleteTransformPreset(id: id)
            self.refreshData()
        }
        state.onRunTransform = { [weak self] input, preset in
            guard let self else { return input }
            return await self.pipeline.runTransform(input: input, preset: preset, settings: self.state.settings)
        }
        state.onSaveNote = { [weak self] note in
            guard let self else { return }
            var updated = note
            updated.modifiedAt = Date()
            self.db.upsertNote(updated)
            self.refreshData()
        }
        state.onDeleteNote = { [weak self] id in
            guard let self else { return }
            self.db.deleteNote(id: id)
            self.refreshData()
        }
        state.onPolishNote = { [weak self] id in
            guard let self, var note = self.state.notes.first(where: { $0.id == id }) else { return }
            let polished = await self.pipeline.polishNote(note.content, settings: self.state.settings)
            note.content = polished
            note.modifiedAt = Date()
            self.db.upsertNote(note)
            self.refreshData()
            self.state.showToast("Note polished with \(self.state.settings.llmProvider.shortName)")
        }
        state.onExtractNoteTodos = { [weak self] id in
            guard let self, var note = self.state.notes.first(where: { $0.id == id }) else { return }
            let todos = await self.pipeline.extractTodos(from: note.content, settings: self.state.settings)
            if !todos.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                note.content += "\n\n## Action Items\n" + todos
                note.modifiedAt = Date()
                self.db.upsertNote(note)
                self.refreshData()
                self.state.showToast("Extracted action items")
            }
        }

        // Meeting & Calendar
        state.onConnectCalendar = { [weak self] in
            await self?.connectCalendar()
        }
        state.onStartMeeting = { [weak self] title, eventID, participants in
            self?.startMeeting(title: title, calendarEventID: eventID, participants: participants)
        }
        state.onStopMeeting = { [weak self] in
            await self?.stopMeeting()
        }
        state.onRegenerateMeetingSummary = { [weak self] id in
            await self?.regenerateMeetingSummary(id: id)
        }
        state.onAskMeetingQuestion = { [weak self] id, question in
            guard let self else { return "" }
            return await self.askMeetingQuestion(id: id, question: question)
        }
        state.onDeleteMeeting = { [weak self] id in
            guard let self else { return }
            self.db.deleteMeeting(id: id)
            self.refreshData()
        }

        // Voice Profile & System
        state.onGenerateVoiceProfile = { [weak self] in
            await self?.generateVoiceProfile()
        }
        state.onRestartWhisperServer = { [weak self] in
            await self?.restartWhisperServer()
        }
        state.onDownloadModel = { [weak self] model in
            await self?.downloadModel(model)
        }
        state.onImportFromWisprFlow = { [weak self] in
            return await self?.importFromWisprFlow()
        }
        state.onRefreshPermissions = { [weak self] in
            self?.refreshPermissions()
        }
        state.onRequestAccessibility = {
            let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            let opts = [key: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(opts)
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                NSWorkspace.shared.open(url)
            }
        }
        state.onRequestInputMonitoring = {
            _ = CGRequestListenEventAccess()
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") {
                NSWorkspace.shared.open(url)
            }
        }
        state.onToggleSpeedMode = { [weak self] in
            guard let self else { return }
            let switchToMultilingual = self.state.settings.fastModeEnabled
            self.state.settings.applySpeedPreset(multilingual: switchToMultilingual)
            let label = switchToMultilingual ? "Hinglish + EN (Apex Q5, ~500ms)" : "Fast EN (Small Q5, ~170ms)"
            self.state.showToast("Switched to \(label)")
            Task { await self.restartWhisperServer() }
        }
        state.onOpenSystemSettingsPane = { pane in
            let urlStr: String
            switch pane {
            case "accessibility": urlStr = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
            case "microphone": urlStr = "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
            case "input": urlStr = "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"
            case "speech": urlStr = "x-apple.systempreferences:com.apple.preference.security?Privacy_SpeechRecognition"
            case "screen": urlStr = "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
            case "calendar": urlStr = "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars"
            default: urlStr = "x-apple.systempreferences:com.apple.preference.security"
            }
            if let url = URL(string: urlStr) {
                NSWorkspace.shared.open(url)
            }
        }
        state.onSaveAPIKey = { [weak self] key, value in
            _ = KeychainService.shared.set(value, for: key)
            self?.state.showToast("Saved \(key.displayName) to Keychain")
        }
        state.onDeleteAPIKey = { [weak self] key in
            _ = KeychainService.shared.delete(key)
            self?.state.showToast("Removed \(key.displayName)")
        }
        state.onHasAPIKey = { key in
            KeychainService.shared.hasKey(key)
        }
        state.onCheckForUpdates = { [weak self] manual in
            await self?.checkForUpdates(manual: manual)
        }
        state.onInstallUpdate = { [weak self] in
            await self?.installAvailableUpdate()
        }
        state.onQuitApp = {
            NSApp.terminate(nil)
        }
    }

    // MARK: - Data & Health Refresh

    public func refreshData() {
        state.dictations = db.fetchDictations(limit: 300)
        state.dictionaryEntries = db.fetchDictionaryEntries()
        state.snippets = db.fetchSnippets()
        state.styleProfiles = db.fetchStyleProfiles()
        state.transformPresets = db.fetchTransformPresets()
        state.notes = db.fetchNotes()
        state.meetings = db.fetchMeetings()
        state.voiceProfile = db.fetchVoiceProfile()
        state.stats = db.computeStats()
    }

    public func refreshEngineMeta() {
        state.installedModels = WhisperServerManager.discoverModels()
        state.availableMicrophones = AudioCaptureEngine.availableMicrophones()
        state.appleIntelligenceAvailable = AppleIntelligenceBridge.isAvailable
        state.appleSpeechSupported = AppleSpeechBridge.isSupported
        state.wisprFlowRunning = WisprFlowImporter.isWisprFlowRunning()
        state.wisprFlowDatabaseFound = WisprFlowImporter.isDatabasePresent()
    }

    public func refreshPermissions() {
        let micAuth: String
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: micAuth = "authorized"
        case .denied: micAuth = "denied"
        case .restricted: micAuth = "restricted"
        case .notDetermined: micAuth = "not_determined"
        @unknown default: micAuth = "unknown"
        }

        let speechAuth: String
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: speechAuth = "authorized"
        case .denied: speechAuth = "denied"
        case .restricted: speechAuth = "restricted"
        case .notDetermined: speechAuth = "not_determined"
        @unknown default: speechAuth = "unknown"
        }

        let calStatus = EKEventStore.authorizationStatus(for: .event)
        let calAuthorized = (calStatus == .fullAccess || calStatus == .writeOnly)

        state.permissions = PermissionsSnapshot(
            accessibilityTrusted: AXIsProcessTrusted(),
            listenEventsTrusted: CGPreflightListenEventAccess(),
            postEventsTrusted: CGPreflightPostEventAccess(),
            microphoneStatus: micAuth,
            speechStatus: speechAuth,
            calendarAuthorized: calAuthorized,
            appleIntelligenceAvailable: state.appleIntelligenceAvailable
        )
        state.eventTapActive = hotkeyManager.isGlobalListenerActive
        if calAuthorized {
            state.settings.connectedCalendar = true
            fetchUpcomingCalendarEvents()
        }
    }

    public func warmupEngines() async {
        AppleIntelligenceBridge.shared.prewarm()
        state.whisperServerStatus = "Warming Metal…"
        await asrRouter.warmup(settings: state.settings)
        let healthy = await asrRouter.whisperServer.isHealthy()
        state.whisperServerHealthy = healthy
        if healthy {
            let modelName = URL(fileURLWithPath: asrRouter.whisperServer.currentModelPath ?? state.settings.selectedWhisperModelPath).lastPathComponent
            state.whisperServerStatus = "Ready · \(modelName)"
        } else {
            state.whisperServerStatus = "Apple Speech Standby"
        }
    }

    public func restartWhisperServer() async {
        guard let modelPath = WhisperServerManager.resolveDefaultModelPath(preferred: state.settings.selectedWhisperModelPath) else {
            state.whisperServerStatus = "No GGML model found"
            state.whisperServerHealthy = false
            state.showToast("No GGML model found. Download one below.")
            return
        }
        state.whisperServerStatus = "Restarting…"
        do {
            try await asrRouter.whisperServer.restart(modelPath: modelPath, port: state.settings.whisperServerPort)
            state.whisperServerHealthy = true
        let name = URL(fileURLWithPath: modelPath).lastPathComponent
        state.whisperServerStatus = "Ready · \(name)"
        state.showToast("Whisper Metal server restarted (\(name))")
        } catch {
            state.whisperServerHealthy = false
            state.whisperServerStatus = "Error"
            state.showToast("Failed to start whisper-server: \(error.localizedDescription)")
        }
    }

    // MARK: - Smart Consecutive-Dictation Spacing

    /// Prepends a single space when pasting directly after existing text (via AX caret inspection
    /// when available, or recent same-app/window consecutive dictation fallback for Electron/webviews).
    public nonisolated static func formatForCursorInsertion(
        _ text: String,
        context: AppContextSnapshot,
        lastPasteBundleID: String?,
        lastPasteWindowTitle: String?,
        lastPasteTime: CFAbsoluteTime?,
        lastPasteEndedWithWhitespace: Bool,
        now: CFAbsoluteTime
    ) -> String {
        guard !text.isEmpty, let first = text.first else { return text }
        if first.isWhitespace || first.isNewline || ".,!?;:)]}'\"".contains(first) {
            return text
        }

        if let before = context.charBeforeCaret {
            if before.isEmpty {
                return text
            }
            if let ch = before.last, ch.isWhitespace || ch.isNewline || "([{\"'/–—".contains(ch) {
                return text
            }
            return " " + text
        }

        if !context.bundleID.isEmpty,
           lastPasteBundleID == context.bundleID,
           (lastPasteWindowTitle ?? "") == context.windowTitle,
           !lastPasteEndedWithWhitespace,
           let lastTime = lastPasteTime,
           (now - lastTime) >= 0,
           (now - lastTime) <= 45.0 {
            return " " + text
        }

        return text
    }

    // MARK: - Dictation Flow

    public func toggleDictation(mode: DictationMode) {
        if state.phase == .recording || state.phase == .warmingUp {
            stopDictation()
        } else {
            startDictation(mode: mode)
        }
    }

    public func startDictation(mode: DictationMode) {
        guard !state.isMeetingRecording else {
            state.showToast("Stop Meeting Notetaker before starting dictation")
            return
        }
        guard state.phase == .idle || state.phase == .completed || state.phase == .error || state.phase == .cancelled else {
            return
        }
        if state.isTestingMic {
            stopMicTest()
        }

        // Capture foreground app context BEFORE showing anything or recording
        activeContext = state.settings.contextAwareEnabled
            ? AppContextService.shared.captureSnapshot(ocrFallback: state.settings.ocrFallbackEnabled)
            : .empty
        let matchedStyle = DeterministicTextProcessor.resolveStyleProfile(for: activeContext, profiles: state.styleProfiles)
        state.activeTargetAppName = activeContext.appName
        state.activeStyleName = matchedStyle.name

        // Per-app auto-mode override (pre-warms the target model asynchronously while user speaks)
        let resolvedOverride = Self.resolveModelOverride(for: matchedStyle.preferredMode)
        activeSessionModelPath = resolvedOverride?.modelPath
        activeSessionLanguage = resolvedOverride?.language
        if let overrideModel = resolvedOverride?.modelPath,
           state.settings.asrProvider == .localWhisper || state.settings.asrProvider == .hybrid {
            let port = state.settings.whisperServerPort
            Task.detached(priority: .userInitiated) { [weak self] in
                guard let self else { return }
                try? await self.asrRouter.whisperServer.ensureRunning(modelPath: overrideModel, port: port)
            }
        }

        state.currentMode = mode
        state.partialTranscript = ""
        state.recordingElapsedSec = 0
        state.isLockedHandsFree = false
        state.phase = .warmingUp
        DiagnosticLog.write("Dictation start mode=\(mode.rawValue) targetApp=\(activeContext.appName)")
        menuBarController.updateStatus(phase: .warmingUp, mode: mode)
        pushHUDUpdate()

        // Request mic permission only when user initiates dictation
        let micStatus = AVCaptureDevice.authorizationStatus(for: .audio)
        if micStatus == .notDetermined {
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
                Task { @MainActor in
                    guard let self else { return }
                    self.refreshPermissions()
                    if granted {
                        self.beginCaptureSession(mode: mode)
                    } else {
                        self.state.phase = .error
                        self.hudController.update(
                            HUDStateSnapshot(phase: .error, statusMessage: "Microphone permission required"),
                            position: self.state.settings.hudPosition
                        )
                        self.menuBarController.updateStatus(phase: .idle, mode: mode)
                    }
                }
            }
            return
        } else if micStatus != .authorized {
            state.phase = .error
            hudController.update(
                HUDStateSnapshot(phase: .error, statusMessage: "Enable Microphone in System Settings"),
                position: state.settings.hudPosition
            )
            menuBarController.updateStatus(phase: .idle, mode: mode)
            return
        }

        beginCaptureSession(mode: mode)
    }

    private func beginCaptureSession(mode: DictationMode) {
        do {
            try audioEngine.startRecording(preferredMicUID: state.settings.preferredMicUID)
            mediaDucking.duckIfNeeded(enabled: state.settings.mediaDuckingEnabled)
            mediaDucking.playCue(.start, enabled: state.settings.soundCuesEnabled)

            state.phase = .recording
            hotkeyManager.syncRecordingState(isRecording: true, isHandsFree: state.isLockedHandsFree)
            menuBarController.updateStatus(phase: .recording, mode: mode)
            pushHUDUpdate()

            // Reset background pause-chunked streaming state for this session.
            inFlightChunkTask?.cancel()
            inFlightChunkTask = nil
            streamChunkCursor = 0
            streamCommittedChunks = []
            streamChunkFailed = false

            asrRouter.startLivePreview(settings: state.settings) { [weak self] partial in
                Task { @MainActor in
                    guard let self, self.state.phase == .recording else { return }
                    if self.streamCommittedChunks.isEmpty {
                        self.state.partialTranscript = partial
                        self.pushHUDUpdate()
                    }
                }
            }

            let sessionPrompt = DeterministicTextProcessor.buildWhisperPrompt(
                from: state.dictionaryEntries,
                context: activeContext,
                language: activeSessionLanguage ?? state.settings.language
            )
            let canStreamChunks = (mode == .dictate || mode == .scratchpad)
                && (state.settings.asrProvider == .localWhisper || state.settings.asrProvider == .hybrid)

            recordingTimerTask?.cancel()
            recordingTimerTask = Task { @MainActor [weak self] in
                var ticks = 0
                while !Task.isCancelled {
                    guard let self, self.state.phase == .recording else { break }
                    self.state.recordingElapsedSec = self.audioEngine.currentElapsedSeconds()
                    self.pushHUDUpdate()
                    ticks += 1

                    // Check every ~250ms for natural pauses on long dictations (>= 10s).
                    if canStreamChunks && self.state.whisperServerHealthy && !self.streamChunkFailed && self.inFlightChunkTask == nil && ticks % 3 == 0 {
                        let cursor = self.streamChunkCursor
                        let snap = self.audioEngine.snapshotSamples(from: cursor)
                        if let relSplit = AudioCaptureEngine.findQuietSplitOffset(in: snap.samples) {
                            let chunkSamples = Array(snap.samples[0..<relSplit])
                            let nextCursor = cursor + relSplit
                            let lastTail = self.streamCommittedChunks.last.map { String($0.suffix(80)) } ?? ""
                            let chunkPrompt = lastTail.isEmpty ? sessionPrompt : String("\(sessionPrompt) \(lastTail)".suffix(195))
                            let modelForChunk = WhisperServerManager.resolveDefaultModelPath(preferred: self.activeSessionModelPath ?? self.state.settings.selectedWhisperModelPath)
                            let langCode = Self.effectiveWhisperLangCode(modelPath: modelForChunk, language: self.activeSessionLanguage ?? self.state.settings.language)
                            self.inFlightChunkTask = Task { @MainActor [weak self] in
                                guard let self else { return }
                                defer { self.inFlightChunkTask = nil }
                                let tmpURL = FileManager.default.temporaryDirectory
                                    .appendingPathComponent("wiperflow-chunk-\(UUID().uuidString).wav")
                                defer { try? FileManager.default.removeItem(at: tmpURL) }
                                do {
                                    let normalized = AudioCaptureEngine.normalizeSpeechSamples(chunkSamples)
                                    try AudioCaptureEngine.writeWAVFile(samples: normalized, sampleRate: 16_000, to: tmpURL)
                                    let res = try await self.asrRouter.whisperServer.transcribe(
                                        wavURL: tmpURL,
                                        language: langCode,
                                        translateToEnglish: false,
                                        initialPrompt: chunkPrompt
                                    )
                                    guard !Task.isCancelled else { return }
                                    let text = res.text.trimmingCharacters(in: .whitespacesAndNewlines)
                                    if !text.isEmpty {
                                        self.streamCommittedChunks.append(text)
                                    }
                                    self.streamChunkCursor = nextCursor
                                    if !self.streamCommittedChunks.isEmpty {
                                        self.state.partialTranscript = self.streamCommittedChunks.joined(separator: " ")
                                        self.pushHUDUpdate()
                                    }
                                    DiagnosticLog.write("StreamChunk OK cursor=\(nextCursor) ms=\(Int(res.latencyMs)) chars=\(text.count)")
                                } catch {
                                    if !Task.isCancelled {
                                        self.streamChunkFailed = true
                                        DiagnosticLog.write("StreamChunk fallback to full WAV: \(error.localizedDescription)")
                                    }
                                }
                            }
                        }
                    }

                    try? await Task.sleep(for: .milliseconds(100))
                }
            }
        } catch {
            state.phase = .error
            hudController.update(
                HUDStateSnapshot(phase: .error, statusMessage: error.localizedDescription),
                position: state.settings.hudPosition
            )
            menuBarController.updateStatus(phase: .idle, mode: mode)
        }
    }

    public func stopDictation() {
        guard state.phase == .recording || state.phase == .warmingUp else { return }
        recordingTimerTask?.cancel()
        recordingTimerTask = nil

        let mode = state.currentMode
        let context = activeContext
        let noteTargetID = activeNoteTargetID
        activeNoteTargetID = nil

        let totalStart = CFAbsoluteTimeGetCurrent()
        state.phase = .transcribing
        hotkeyManager.syncRecordingState(isRecording: false, isHandsFree: false)
        menuBarController.updateStatus(phase: .transcribing, mode: mode)
        pushHUDUpdate()

        mediaDucking.playCue(.stop, enabled: state.settings.soundCuesEnabled)

        let destinationURL: URL? = state.settings.saveAudioRecordings ? Self.audioArchiveURL() : nil
        let captured: (wavURL: URL, durationSec: Double, samples: [Float])
        do {
            captured = try audioEngine.stopRecording(saveToFile: destinationURL, keepPreRollRunning: false)
        } catch {
            mediaDucking.resumeIfNeeded()
            state.phase = .error
            hudController.update(HUDStateSnapshot(phase: .error, statusMessage: error.localizedDescription), position: state.settings.hudPosition)
            menuBarController.updateStatus(phase: .idle, mode: mode)
            return
        }

        mediaDucking.resumeIfNeeded()

        guard captured.durationSec >= 0.2 else {
            state.phase = .cancelled
            hudController.update(HUDStateSnapshot(phase: .cancelled, statusMessage: "Too short"), position: state.settings.hudPosition)
            menuBarController.updateStatus(phase: .idle, mode: mode)
            if destinationURL == nil { try? FileManager.default.removeItem(at: captured.wavURL) }
            return
        }

        // Instant 0ms voice activity gate: skip ASR completely on brief silence / accidental taps.
        if captured.durationSec < 1.5 && !AudioCaptureEngine.hasVoiceActivity(in: captured.samples) {
            state.phase = .cancelled
            hudController.update(HUDStateSnapshot(phase: .cancelled, statusMessage: "No speech detected"), position: state.settings.hudPosition)
            menuBarController.updateStatus(phase: .idle, mode: mode)
            if destinationURL == nil { try? FileManager.default.removeItem(at: captured.wavURL) }
            return
        }

        let settings = state.settings
        let dictEntries = state.dictionaryEntries
        let snippetEntries = state.snippets
        let styleProfiles = state.styleProfiles
        let overrideModel = activeSessionModelPath
        let overrideLang = activeSessionLanguage
        let pendingChunk = inFlightChunkTask
        let whisperPrompt = DeterministicTextProcessor.buildWhisperPrompt(
            from: dictEntries,
            context: context,
            language: overrideLang ?? settings.language
        )

        Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if destinationURL == nil {
                    try? FileManager.default.removeItem(at: captured.wavURL)
                }
            }

            do {
                if let pendingChunk {
                    await pendingChunk.value
                }

                // Fast tail-stitch path when background chunked streaming already transcribed earlier segments!
                let asrResult: ASRResult
                if !self.streamCommittedChunks.isEmpty && !self.streamChunkFailed && self.streamChunkCursor > 0 && self.streamChunkCursor <= captured.samples.count {
                    let tailStart = CFAbsoluteTimeGetCurrent()
                    let tailSamples = Array(captured.samples[self.streamChunkCursor..<captured.samples.count])
                    var stitched = self.streamCommittedChunks
                    var tailEngine = "Whisper Local (Metal)"
                    var tailLang = (overrideLang ?? settings.language).whisperCode

                    if tailSamples.count >= 4_000 {
                        let tailURL = FileManager.default.temporaryDirectory
                            .appendingPathComponent("wiperflow-tail-\(UUID().uuidString).wav")
                        defer { try? FileManager.default.removeItem(at: tailURL) }
                        do {
                            // captured.samples is already normalized by AudioCaptureEngine.stopRecording!
                            try AudioCaptureEngine.writeWAVFile(samples: tailSamples, sampleRate: 16_000, to: tailURL)
                            let lastTail = self.streamCommittedChunks.last.map { String($0.suffix(80)) } ?? ""
                            let tailPrompt = lastTail.isEmpty ? whisperPrompt : String("\(whisperPrompt) \(lastTail)".suffix(195))
                            let tailRes = try await self.asrRouter.transcribe(
                                wavURL: tailURL,
                                durationSec: Double(tailSamples.count) / 16_000.0,
                                mode: mode,
                                settings: settings,
                                dictionaryPrompt: tailPrompt,
                                modelPathOverride: overrideModel,
                                languageOverride: overrideLang
                            )
                            tailEngine = tailRes.engineUsed
                            tailLang = tailRes.detectedLanguage
                            let trimmedTail = tailRes.text.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !trimmedTail.isEmpty {
                                stitched.append(trimmedTail)
                            }
                        } catch {
                            stitched = []
                            DiagnosticLog.write("StreamTail failed, falling back to full WAV: \(error.localizedDescription)")
                        }
                    }

                    let combined = stitched.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
                    if !combined.isEmpty {
                        let tailMs = (CFAbsoluteTimeGetCurrent() - tailStart) * 1000.0
                        asrResult = ASRResult(text: combined, engineUsed: tailEngine, detectedLanguage: tailLang, latencyMs: tailMs)
                        DiagnosticLog.write("StreamStitch OK chunks=\(self.streamCommittedChunks.count) tailMs=\(Int(tailMs))")
                    } else {
                        asrResult = try await self.asrRouter.transcribe(
                            wavURL: captured.wavURL,
                            durationSec: captured.durationSec,
                            mode: mode,
                            settings: settings,
                            dictionaryPrompt: whisperPrompt,
                            modelPathOverride: overrideModel,
                            languageOverride: overrideLang
                        )
                    }
                } else {
                    asrResult = try await self.asrRouter.transcribe(
                        wavURL: captured.wavURL,
                        durationSec: captured.durationSec,
                        mode: mode,
                        settings: settings,
                        dictionaryPrompt: whisperPrompt,
                        modelPathOverride: overrideModel,
                        languageOverride: overrideLang
                    )
                }

                let rawText = asrResult.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !rawText.isEmpty else {
                    if captured.durationSec >= 1.5 {
                        let savedURL = Self.persistRecoveryAudio(from: captured.wavURL, existingArchive: destinationURL)
                        self.saveRecoveryRecord(
                            audioURL: savedURL,
                            durationSec: captured.durationSec,
                            mode: mode,
                            context: context,
                            styleName: self.state.activeStyleName,
                            engineUsed: asrResult.engineUsed,
                            message: "[Transcription failed — audio saved. Click Retry or Download WAV]"
                        )
                        self.state.showToast("Audio saved safely — click Retry or Download WAV in History")
                    }
                    self.state.phase = .cancelled
                    self.hudController.update(HUDStateSnapshot(phase: .cancelled, statusMessage: "No speech detected"), position: settings.hudPosition)
                    self.menuBarController.updateStatus(phase: .idle, mode: mode)
                    return
                }

                self.state.phase = .polishing
                self.state.partialTranscript = rawText
                self.menuBarController.updateStatus(phase: .polishing, mode: mode)
                self.pushHUDUpdate()

                let pipeResult = await self.pipeline.processDictation(
                    rawText: rawText,
                    mode: mode,
                    context: context,
                    dictionary: dictEntries,
                    snippets: snippetEntries,
                    styleProfiles: styleProfiles,
                    settings: settings
                )

                let finalText = pipeResult.cleanedText.trimmingCharacters(in: .whitespacesAndNewlines)
                let totalLatencyMs = (CFAbsoluteTimeGetCurrent() - totalStart) * 1000.0
                let wordCount = DictationRecord.countWords(in: finalText)

                // Track snippet usage if triggered
                if let snippetTrigger = pipeResult.snippetUsed {
                    self.db.incrementSnippetUsage(trigger: snippetTrigger)
                }

                // Inject into note or active cursor
                self.state.phase = .pasting
                var insertedDirectly = true
                let textToInsert = Self.formatForCursorInsertion(
                    finalText,
                    context: context,
                    lastPasteBundleID: self.lastPasteBundleID,
                    lastPasteWindowTitle: self.lastPasteWindowTitle,
                    lastPasteTime: self.lastPasteTime,
                    lastPasteEndedWithWhitespace: self.lastPasteEndedWithWhitespace,
                    now: CFAbsoluteTimeGetCurrent()
                )
                if mode == .scratchpad, let targetID = noteTargetID, var note = self.state.notes.first(where: { $0.id == targetID }) {
                    if note.content.isEmpty {
                        note.content = finalText
                    } else {
                        note.content += (note.content.hasSuffix("\n") || note.content.hasSuffix(" ") ? "" : " ") + finalText
                    }
                    note.modifiedAt = Date()
                    self.db.upsertNote(note)
                } else {
                    // If WiperFlow is frontmost and no internal text box is focused, refocus the user's previous app before pasting!
                    let isSelfFront = NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Bundle.main.bundleIdentifier
                    let editingInsideApp = isSelfFront && (NSApp.keyWindow?.firstResponder is NSTextView)
                    if isSelfFront && !editingInsideApp, let targetApp = self.lastExternalApp, !targetApp.isTerminated {
                        targetApp.activate(options: [])
                        try? await Task.sleep(for: .milliseconds(100))
                    }
                    insertedDirectly = await TextInjector.insertAtCursor(textToInsert, restoreClipboard: settings.restoreClipboardEnabled)
                    if insertedDirectly {
                        self.lastPasteTime = CFAbsoluteTimeGetCurrent()
                        self.lastPasteBundleID = context.bundleID
                        self.lastPasteWindowTitle = context.windowTitle
                        self.lastPasteEndedWithWhitespace = textToInsert.last.map { $0.isWhitespace || $0.isNewline } ?? false
                    }
                }

                self.lastInjectedText = (mode == .scratchpad && noteTargetID != nil) ? finalText : textToInsert
                self.lastRawSnapshot = rawText
                self.state.lastRawText = rawText
                self.state.lastCleanedText = finalText
                self.state.lastLatencyMs = totalLatencyMs
                self.state.lastWordCount = wordCount
                settings.triedDictation = true

                // Auto-learn simple 1-word correction if detected
                if let learned = DeterministicTextProcessor.suggestCorrection(raw: rawText, edited: finalText),
                   !self.state.dictionaryEntries.contains(where: { $0.phrase.caseInsensitiveCompare(learned.phrase) == .orderedSame }) {
                    self.db.upsertDictionaryEntry(DictionaryEntry(
                        phrase: learned.phrase,
                        replacement: learned.replacement,
                        isAutoLearned: true,
                        source: "auto"
                    ))
                }

                let record = DictationRecord(
                    rawText: rawText,
                    cleanedText: finalText,
                    mode: mode,
                    engineUsed: asrResult.engineUsed,
                    llmUsed: pipeResult.llmUsed,
                    language: asrResult.detectedLanguage,
                    appName: context.appName,
                    appBundleID: context.bundleID,
                    windowTitle: context.windowTitle,
                    styleProfileName: pipeResult.styleProfileName,
                    durationSec: captured.durationSec,
                    asrLatencyMs: asrResult.latencyMs,
                    llmLatencyMs: pipeResult.llmLatencyMs,
                    totalLatencyMs: totalLatencyMs,
                    wordCount: wordCount,
                    fillersRemoved: pipeResult.fillersRemoved,
                    dictionaryHits: pipeResult.dictionaryHits,
                    snippetUsed: pipeResult.snippetUsed,
                    audioPath: destinationURL?.path
                )
                self.db.insertDictation(record)
                if destinationURL != nil {
                    Self.pruneOldRecordingsIfNeeded(maxFiles: 100)
                }
                self.refreshData()

                self.state.phase = .completed
                self.hotkeyManager.syncRecordingState(isRecording: false, isHandsFree: false)
                self.menuBarController.updateStatus(phase: .idle, mode: mode)
                let completionMsg = insertedDirectly
                    ? "✓ \(wordCount) words · \(Int(totalLatencyMs))ms"
                    : "Copied (⌘V) · Enable Accessibility to auto-paste"
                DiagnosticLog.write("Dictation done words=\(wordCount) dur=\(String(format: "%.2f", captured.durationSec))s asrMs=\(Int(asrResult.latencyMs)) totMs=\(Int(totalLatencyMs)) pasted=\(insertedDirectly) engine=\(asrResult.engineUsed)")
                if !insertedDirectly {
                    self.state.showToast("Transcribed \(wordCount) words & copied! Enable Accessibility for auto-paste.")
                }
                self.hudController.update(
                    HUDStateSnapshot(
                        phase: .completed,
                        mode: mode,
                        activeAppName: context.appName,
                        styleName: pipeResult.styleProfileName,
                        partialTranscript: finalText,
                        statusMessage: completionMsg,
                        lastLatencyMs: totalLatencyMs,
                        lastWordCount: wordCount
                    ),
                    position: settings.hudPosition
                )
            } catch {
                if captured.durationSec >= 1.5 {
                    let savedURL = Self.persistRecoveryAudio(from: captured.wavURL, existingArchive: destinationURL)
                    self.saveRecoveryRecord(
                        audioURL: savedURL,
                        durationSec: captured.durationSec,
                        mode: mode,
                        context: context,
                        styleName: self.state.activeStyleName,
                        engineUsed: settings.asrProvider.shortName,
                        message: "[Transcription failed — audio saved. Click Retry or Download WAV]"
                    )
                    self.state.showToast("Audio saved safely — click Retry or Download WAV in History")
                }
                self.mediaDucking.playCue(.error, enabled: settings.soundCuesEnabled)
                self.state.phase = .error
                self.hotkeyManager.syncRecordingState(isRecording: false, isHandsFree: false)
                self.menuBarController.updateStatus(phase: .idle, mode: mode)
                self.hudController.update(
                    HUDStateSnapshot(phase: .error, statusMessage: error.localizedDescription),
                    position: settings.hudPosition
                )
            }
        }
    }

    public func cancelDictation(silent: Bool = false) {
        recordingTimerTask?.cancel()
        recordingTimerTask = nil
        inFlightChunkTask?.cancel()
        inFlightChunkTask = nil
        streamCommittedChunks = []
        streamChunkCursor = 0
        streamChunkFailed = false
        audioEngine.cancelRecording(keepPreRollRunning: false)
        Task { await asrRouter.cancelLivePreview() }
        hotkeyManager.syncRecordingState(isRecording: false, isHandsFree: false)
        activeNoteTargetID = nil
        mediaDucking.resumeIfNeeded()
        if silent {
            state.phase = .idle
            menuBarController.updateStatus(phase: .idle, mode: state.currentMode)
            hudController.hide()
        } else {
            mediaDucking.playCue(.cancel, enabled: state.settings.soundCuesEnabled)
            state.phase = .cancelled
            menuBarController.updateStatus(phase: .idle, mode: state.currentMode)
            hudController.update(HUDStateSnapshot(phase: .cancelled, statusMessage: "Cancelled"), position: state.settings.hudPosition)
        }
    }

    public func revertLastToRaw() {
        guard !lastRawSnapshot.isEmpty else { return }
        let raw = lastRawSnapshot
        let old = lastInjectedText
        Task {
            _ = await TextInjector.replaceLastInsertion(oldText: old, newText: raw, restoreClipboard: state.settings.restoreClipboardEnabled)
            lastInjectedText = raw
            state.lastCleanedText = raw
            state.showToast("Reverted last dictation to raw transcript")
        }
    }

    public func runDemoSampleDictation() async {
        let sampleRaw = "um, hey team so uh I wanted to test wiper flow on my Apple Silicon Mac and honestly it's like super fast, scratch that, blazingly fast with local Metal Whisper."
        let ctx = AppContextSnapshot(appName: "Notes", bundleID: "com.apple.Notes", windowTitle: "WiperFlow Workspace")
        let t0 = CFAbsoluteTimeGetCurrent()
        let result = await pipeline.processDictation(
            rawText: sampleRaw,
            mode: .dictate,
            context: ctx,
            dictionary: state.dictionaryEntries,
            snippets: state.snippets,
            styleProfiles: state.styleProfiles,
            settings: state.settings
        )
        let totalMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0
        let record = DictationRecord(
            rawText: sampleRaw,
            cleanedText: result.cleanedText,
            mode: .dictate,
            engineUsed: state.whisperServerHealthy ? "Whisper Metal" : "Demo Sample",
            llmUsed: result.llmUsed,
            language: "en",
            appName: ctx.appName,
            appBundleID: ctx.bundleID,
            windowTitle: ctx.windowTitle,
            styleProfileName: result.styleProfileName,
            durationSec: 5.2,
            asrLatencyMs: state.whisperServerHealthy ? 140 : 0,
            llmLatencyMs: result.llmLatencyMs,
            totalLatencyMs: totalMs,
            fillersRemoved: result.fillersRemoved,
            dictionaryHits: result.dictionaryHits,
            snippetUsed: result.snippetUsed
        )
        db.insertDictation(record)
        state.lastRawText = sampleRaw
        state.lastCleanedText = result.cleanedText
        state.lastLatencyMs = totalMs
        state.lastWordCount = record.wordCount
        state.settings.triedDictation = true
        refreshData()
        state.showToast("Demo dictation cleaned in \(Int(totalMs))ms via \(result.llmUsed)")
    }

    private func pushHUDUpdate() {
        let snap = HUDStateSnapshot(
            phase: state.phase,
            mode: state.currentMode,
            activeAppName: state.activeTargetAppName,
            styleName: state.activeStyleName,
            partialTranscript: state.partialTranscript,
            statusMessage: "",
            audioLevels: state.liveAudioLevels,
            elapsedSeconds: state.recordingElapsedSec,
            isLockedHandsFree: state.isLockedHandsFree,
            lastLatencyMs: state.lastLatencyMs,
            lastWordCount: state.lastWordCount
        )
        hudController.update(snap, position: state.settings.hudPosition)
    }

    // MARK: - Meeting Notetaker & Calendar

    public func connectCalendar() async {
        do {
            let granted = try await eventStore.requestFullAccessToEvents()
            state.permissions.calendarAuthorized = granted
            state.settings.connectedCalendar = granted
            if granted {
                fetchUpcomingCalendarEvents()
                state.showToast("Calendar connected")
            } else {
                state.showToast("Calendar permission denied")
            }
        } catch {
            state.showToast("Calendar error: \(error.localizedDescription)")
        }
    }

    private func fetchUpcomingCalendarEvents() {
        let now = Date()
        let end = Calendar.current.date(byAdding: .day, value: 2, to: now) ?? now.addingTimeInterval(172800)
        let pred = eventStore.predicateForEvents(withStart: now.addingTimeInterval(-3600), end: end, calendars: nil)
        let events = eventStore.events(matching: pred).prefix(12)
        state.upcomingCalendarEvents = events.map { ev in
            let attendees = ev.attendees?.compactMap { $0.name }.joined(separator: ", ") ?? ""
            return CalendarMeetingItem(
                id: ev.eventIdentifier ?? UUID().uuidString,
                title: ev.title ?? "Meeting",
                startDate: ev.startDate,
                endDate: ev.endDate,
                participants: attendees
            )
        }
    }

    public func startMeeting(title: String, calendarEventID: String?, participants: String) {
        guard !state.isMeetingRecording else { return }
        if state.phase == .recording || state.phase == .warmingUp {
            cancelDictation()
        }
        let record = MeetingRecord(
            title: title.isEmpty ? "Untitled Meeting" : title,
            createdAt: Date(),
            calendarEventID: calendarEventID,
            participants: participants
        )
        activeMeetingRecord = record
        state.activeMeetingID = record.id
        state.isMeetingRecording = true
        state.liveMeetingTranscript = ""
        state.meetingElapsedSec = 0
        db.upsertMeeting(record)
        refreshData()

        // Start mic + optional system audio
        do {
            try audioEngine.startRecording(preferredMicUID: state.settings.preferredMicUID)
            asrRouter.startLivePreview(settings: state.settings) { [weak self] partial in
                Task { @MainActor in
                    self?.state.liveMeetingTranscript = partial
                }
            }
        } catch {
            state.showToast("Meeting mic error: \(error.localizedDescription)")
        }

        Task {
            try? await systemAudio.start()
        }

        meetingTimerTask?.cancel()
        let startedAt = Date()
        meetingTimerTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self, self.state.isMeetingRecording else { break }
                self.state.meetingElapsedSec = Date().timeIntervalSince(startedAt)
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }

    public func stopMeeting() async {
        guard state.isMeetingRecording, var meeting = activeMeetingRecord else { return }
        meetingTimerTask?.cancel()
        meetingTimerTask = nil
        state.isMeetingRecording = false

        let micResult = try? audioEngine.stopRecording(keepPreRollRunning: false)
        let _ = await systemAudio.stop()

        let duration = micResult?.durationSec ?? state.meetingElapsedSec
        meeting.endedAt = Date()
        meeting.durationSec = duration

        var transcript = state.liveMeetingTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        if let wavURL = micResult?.wavURL, duration >= 0.5 {
            if let asr = try? await asrRouter.transcribe(
                wavURL: wavURL,
                durationSec: duration,
                mode: .meeting,
                settings: state.settings,
                dictionaryPrompt: DeterministicTextProcessor.buildWhisperPrompt(from: state.dictionaryEntries, context: .empty)
            ), !asr.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                transcript = asr.text
            }
            try? FileManager.default.removeItem(at: wavURL)
        }

        meeting.transcript = transcript
        db.upsertMeeting(meeting)
        refreshData()

        activeMeetingRecord = nil
        if !transcript.isEmpty {
            let meetingIDToSummarize = meeting.id
            state.isGeneratingSummary = true
            let summaryPack = await pipeline.summarizeMeeting(title: meeting.title, transcript: transcript, settings: state.settings)
            if var latest = db.fetchMeetings().first(where: { $0.id == meetingIDToSummarize }) {
                latest.summary = summaryPack.summary
                latest.keyDecisions = summaryPack.decisions
                latest.actionItems = summaryPack.actionItems
                db.upsertMeeting(latest)
            }
            state.isGeneratingSummary = false
            refreshData()
            state.showToast("Meeting saved & summarized!")
        } else {
            state.showToast("Meeting saved (no speech detected)")
        }
    }

    public func regenerateMeetingSummary(id: UUID) async {
        guard var meeting = state.meetings.first(where: { $0.id == id }), !meeting.transcript.isEmpty else { return }
        state.isGeneratingSummary = true
        let pack = await pipeline.summarizeMeeting(title: meeting.title, transcript: meeting.transcript, settings: state.settings)
        meeting.summary = pack.summary
        meeting.keyDecisions = pack.decisions
        meeting.actionItems = pack.actionItems
        db.upsertMeeting(meeting)
        state.isGeneratingSummary = false
        refreshData()
        state.showToast("Summary regenerated")
    }

    public func askMeetingQuestion(id: UUID, question: String) async -> String {
        guard var meeting = state.meetings.first(where: { $0.id == id }) else { return "" }
        let userMsg = MeetingChatMessage(role: "user", content: question)
        let answer = await pipeline.askMeetingQuestion(
            transcript: meeting.transcript,
            question: question,
            history: meeting.chatHistory,
            settings: state.settings
        )
        meeting.chatHistory.append(userMsg)
        meeting.chatHistory.append(MeetingChatMessage(role: "assistant", content: answer))
        db.upsertMeeting(meeting)
        refreshData()
        return answer
    }

    // MARK: - Voice Profile, Model Hub & Wispr Import

    public func generateVoiceProfile() async {
        state.isGeneratingVoiceProfile = true
        let report = await pipeline.generateVoiceProfile(dictations: state.dictations, stats: state.stats, settings: state.settings)
        db.saveVoiceProfile(report)
        state.voiceProfile = report
        state.isGeneratingVoiceProfile = false
        state.showToast("Voice Profile updated!")
    }

    public func downloadModel(_ model: LocalModelInfo) async {
        state.modelDownloadProgress[model.id] = 0.01
        do {
            let localURL = try await asrRouter.downloadModel(model) { [weak self] progress in
                Task { @MainActor in
                    self?.state.modelDownloadProgress[model.id] = progress
                }
            }
            state.modelDownloadProgress.removeValue(forKey: model.id)
            if !model.isVAD {
                state.settings.selectedWhisperModelPath = localURL.path
            }
            refreshEngineMeta()
            state.showToast("Downloaded \(model.name)")
        } catch {
            state.modelDownloadProgress.removeValue(forKey: model.id)
            state.showToast("Download failed: \(error.localizedDescription)")
        }
    }

    public func importFromWisprFlow() async -> WisprImportReport? {
        do {
            let report = try WisprFlowImporter.importAll(into: db, historyLimit: 250)
            state.settings.importedFromWispr = true
            refreshData()
            state.showToast("Imported \(report.dictionaryImported) words, \(report.snippetsImported) snippets, \(report.notesImported) notes, \(report.historyImported) dictations")
            return report
        } catch {
            state.showToast("Wispr import failed: \(error.localizedDescription)")
            return nil
        }
    }

    // MARK: - Raw Audio Playback, Export & Retry

    private func stopAudioPlayback() {
        audioPlaybackMonitor?.cancel()
        audioPlaybackMonitor = nil
        audioPlayer?.stop()
        audioPlayer = nil
        state.playingAudioDictationID = nil
    }

    public func togglePlayAudio(_ record: DictationRecord) {
        if state.playingAudioDictationID == record.id {
            stopAudioPlayback()
            return
        }
        stopAudioPlayback()
        guard let path = record.audioPath, FileManager.default.fileExists(atPath: path) else {
            state.showToast("Saved audio file not found on disk")
            return
        }
        do {
            let player = try AVAudioPlayer(contentsOf: URL(fileURLWithPath: path))
            player.prepareToPlay()
            player.play()
            audioPlayer = player
            state.playingAudioDictationID = record.id
            let targetID = record.id
            audioPlaybackMonitor = Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    guard let self, let p = self.audioPlayer, self.state.playingAudioDictationID == targetID else { break }
                    if !p.isPlaying {
                        self.stopAudioPlayback()
                        break
                    }
                    try? await Task.sleep(for: .milliseconds(150))
                }
            }
        } catch {
            state.showToast("Playback failed: \(error.localizedDescription)")
        }
    }

    public func exportAudio(_ record: DictationRecord) {
        guard let path = record.audioPath, FileManager.default.fileExists(atPath: path) else {
            state.showToast("Saved audio file not found on disk")
            return
        }
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyyMMdd_HHmmss"
        let panel = NSSavePanel()
        panel.title = "Download Raw Audio Recording"
        panel.nameFieldStringValue = "WiperFlow_\(fmt.string(from: record.createdAt)).wav"
        panel.allowedContentTypes = [.wav]
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let dest = panel.url {
            do {
                if FileManager.default.fileExists(atPath: dest.path) {
                    try FileManager.default.removeItem(at: dest)
                }
                try FileManager.default.copyItem(at: URL(fileURLWithPath: path), to: dest)
                state.showToast("Saved \(dest.lastPathComponent)")
            } catch {
                state.showToast("Export failed: \(error.localizedDescription)")
            }
        }
    }

    public func retranscribeDictation(_ record: DictationRecord) async {
        guard let path = record.audioPath, FileManager.default.fileExists(atPath: path) else {
            state.showToast("Saved audio file not found on disk")
            return
        }
        state.retranscribingDictationID = record.id
        defer { state.retranscribingDictationID = nil }

        let settings = state.settings
        let ctx = AppContextSnapshot(appName: record.appName, bundleID: record.appBundleID, windowTitle: record.windowTitle)
        let prompt = DeterministicTextProcessor.buildWhisperPrompt(from: state.dictionaryEntries, context: ctx, language: settings.language)
        let start = CFAbsoluteTimeGetCurrent()

        do {
            let asrResult = try await asrRouter.transcribe(
                wavURL: URL(fileURLWithPath: path),
                durationSec: record.durationSec,
                mode: record.mode,
                settings: settings,
                dictionaryPrompt: prompt
            )
            let rawText = asrResult.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rawText.isEmpty else {
                state.showToast("Re-transcribe returned empty speech")
                return
            }

            let pipeResult = await pipeline.processDictation(
                rawText: rawText,
                mode: record.mode,
                context: ctx,
                dictionary: state.dictionaryEntries,
                snippets: state.snippets,
                styleProfiles: state.styleProfiles,
                settings: settings
            )
            let finalText = pipeResult.cleanedText.trimmingCharacters(in: .whitespacesAndNewlines)
            let totalMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
            let updated = DictationRecord(
                id: record.id,
                createdAt: record.createdAt,
                rawText: rawText,
                cleanedText: finalText,
                mode: record.mode,
                engineUsed: asrResult.engineUsed,
                llmUsed: pipeResult.llmUsed,
                language: asrResult.detectedLanguage,
                appName: record.appName,
                appBundleID: record.appBundleID,
                windowTitle: record.windowTitle,
                styleProfileName: pipeResult.styleProfileName,
                durationSec: record.durationSec,
                asrLatencyMs: asrResult.latencyMs,
                llmLatencyMs: pipeResult.llmLatencyMs,
                totalLatencyMs: totalMs,
                wordCount: DictationRecord.countWords(in: finalText),
                fillersRemoved: pipeResult.fillersRemoved,
                dictionaryHits: pipeResult.dictionaryHits,
                snippetUsed: pipeResult.snippetUsed,
                audioPath: record.audioPath,
                isFavorite: record.isFavorite
            )
            db.insertDictation(updated)
            TextInjector.copyToClipboard(finalText)
            refreshData()
            state.showToast("Re-transcribed & copied (\(updated.wordCount) words · \(Int(totalMs))ms)")
        } catch {
            state.showToast("Re-transcribe failed: \(error.localizedDescription)")
        }
    }

    public func openRecordingsFolder() {
        let dir = Self.recordingsDirectoryURL()
        NSWorkspace.shared.open(dir)
    }

    // MARK: - Software Updates (GitHub Releases)

    public func checkForUpdates(manual: Bool) async {
        guard !state.isCheckingForUpdates else { return }
        state.isCheckingForUpdates = true
        defer { state.isCheckingForUpdates = false }
        if manual {
            state.updateStatusMessage = "Checking GitHub Releases…"
        }
        do {
            let latest = try await UpdateService.checkLatestRelease()
            state.settings.lastUpdateCheckAt = Date().timeIntervalSince1970
            if let latest, UpdateService.isVersion(latest.version, newerThan: UpdateService.currentVersion) {
                state.availableUpdate = latest
                state.updateStatusMessage = "Update \(latest.tagName) is ready to install."
                if manual {
                    state.showToast("New version \(latest.tagName) available!")
                }
            } else {
                state.availableUpdate = nil
                state.updateStatusMessage = "You're up to date (v\(UpdateService.currentVersion))."
                if manual {
                    state.showToast("WiperFlow v\(UpdateService.currentVersion) is up to date")
                }
            }
        } catch {
            state.updateStatusMessage = "Update check failed: \(error.localizedDescription)"
            if manual {
                state.showToast("Update check failed: \(error.localizedDescription)")
            }
        }
    }

    public func installAvailableUpdate() async {
        guard let release = state.availableUpdate, !state.isInstallingUpdate else { return }
        state.isInstallingUpdate = true
        state.updateDownloadProgress = 0.01
        state.updateStatusMessage = "Downloading \(release.tagName)…"
        do {
            try await UpdateService.downloadAndInstall(release) { [weak self] progress in
                Task { @MainActor in
                    self?.state.updateDownloadProgress = progress
                    if progress >= 0.92 {
                        self?.state.updateStatusMessage = "Verifying signature & installing…"
                    } else if progress >= 0.88 {
                        self?.state.updateStatusMessage = "Verifying SHA-256 checksum…"
                    }
                }
            }
        } catch {
            state.isInstallingUpdate = false
            state.updateDownloadProgress = 0
            state.updateStatusMessage = "Update failed: \(error.localizedDescription)"
            state.showToast("Update failed: \(error.localizedDescription)")
        }
    }

    // MARK: - Launch at Login, Mic Test & Onboarding

    public func refreshLaunchAtLoginStatus() {
        if #available(macOS 13.0, *) {
            if SMAppService.mainApp.status == .enabled {
                state.launchAtLoginEnabled = true
                return
            }
        }
        // Check System Events fallback for ad-hoc signed builds.
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            proc.arguments = ["-e", "tell application \"System Events\" to exists login item \"WiperFlow\""]
            let pipe = Pipe()
            proc.standardOutput = pipe
            proc.standardError = FileHandle.nullDevice
            try? proc.run()
            proc.waitUntilExit()
            let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            Task { @MainActor [weak self] in
                self?.state.launchAtLoginEnabled = (out == "true")
            }
        }
    }

    public func setLaunchAtLogin(_ enabled: Bool) {
        var smWorked = false
        if #available(macOS 13.0, *) {
            do {
                if enabled {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
                smWorked = true
            } catch {
                smWorked = false
            }
        }
        if !smWorked {
            let script: String
            if enabled {
                let appPath = Bundle.main.bundlePath.hasSuffix(".app") ? Bundle.main.bundlePath : "/Applications/WiperFlow.app"
                script = "tell application \"System Events\" to if not (exists login item \"WiperFlow\") then make login item at end with properties {name:\"WiperFlow\", path:\"\(appPath)\", hidden:false}"
            } else {
                script = "tell application \"System Events\" to if exists login item \"WiperFlow\" then delete login item \"WiperFlow\""
            }
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            proc.arguments = ["-e", script]
            proc.standardError = FileHandle.nullDevice
            try? proc.run()
            proc.waitUntilExit()
        }
        state.launchAtLoginEnabled = enabled
        state.showToast(enabled ? "WiperFlow will launch automatically at login" : "Removed WiperFlow from Login Items")
    }

    public func toggleMicTest() {
        if state.isTestingMic {
            stopMicTest()
        } else {
            guard state.phase != .recording && state.phase != .warmingUp else { return }
            do {
                try audioEngine.startRecording(preferredMicUID: state.settings.preferredMicUID)
                state.isTestingMic = true
                micTestTimeoutTask?.cancel()
                micTestTimeoutTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(15))
                    guard !Task.isCancelled else { return }
                    self?.stopMicTest()
                }
            } catch {
                state.showToast("Mic test failed: \(error.localizedDescription)")
            }
        }
    }

    private func stopMicTest() {
        micTestTimeoutTask?.cancel()
        micTestTimeoutTask = nil
        guard state.isTestingMic else { return }
        state.isTestingMic = false
        audioEngine.cancelRecording(keepPreRollRunning: false)
    }

    public func downloadRecommendedModels() async {
        guard !state.isDownloadingOnboardingModels else { return }
        state.isDownloadingOnboardingModels = true
        defer { state.isDownloadingOnboardingModels = false }

        refreshEngineMeta()
        let wanted = ["apex-hinglish-q5_0", "silero-vad-v5.1.2"]
        for modelID in wanted {
            if let model = state.installedModels.first(where: { $0.id == modelID && !$0.isInstalled }) {
                await downloadModel(model)
            }
        }
        refreshEngineMeta()
        await restartWhisperServer()
    }

    private static func resolveModelOverride(for preferred: PreferredSpeedMode) -> (modelPath: String, language: DictationLanguage)? {
        guard preferred != .inherit else { return nil }
        let modelsDir = FileManager.default.homeDirectoryForCurrentUser.path + "/Library/Application Support/WiperFlow/models"
        let fm = FileManager.default
        switch preferred {
        case .inherit:
            return nil
        case .hinglish:
            let cands = [
                "\(modelsDir)/ggml-apex-hinglish-q5_0.bin",
                "\(modelsDir)/ggml-hinglish-swift-q5_1.bin",
                "\(modelsDir)/ggml-small-q5_1.bin"
            ]
            guard let found = cands.first(where: { fm.fileExists(atPath: $0) }) else { return nil }
            return (found, .hinglish)
        case .fastEN:
            let cands = [
                "\(modelsDir)/ggml-small-q5_1.bin",
                "\(modelsDir)/ggml-small.en-q5_1.bin",
                "\(modelsDir)/ggml-base.en.bin"
            ]
            guard let found = cands.first(where: { fm.fileExists(atPath: $0) }) else { return nil }
            return (found, .englishIN)
        }
    }

    private static func effectiveWhisperLangCode(modelPath: String?, language: DictationLanguage) -> String {
        let lower = URL(fileURLWithPath: modelPath ?? "").lastPathComponent.lowercased()
        if (lower.contains("apex-hinglish") || lower.contains("hinglish-swift")) && language == .hinglish {
            return "en"
        }
        return language.whisperCode
    }

    private func saveRecoveryRecord(
        audioURL: URL,
        durationSec: Double,
        mode: DictationMode,
        context: AppContextSnapshot,
        styleName: String,
        engineUsed: String,
        message: String
    ) {
        let rec = DictationRecord(
            rawText: message,
            cleanedText: message,
            mode: mode,
            engineUsed: engineUsed,
            llmUsed: "Recovery",
            language: state.settings.language.rawValue,
            appName: context.appName,
            appBundleID: context.bundleID,
            windowTitle: context.windowTitle,
            styleProfileName: styleName,
            durationSec: durationSec,
            audioPath: audioURL.path
        )
        db.insertDictation(rec)
        Self.pruneOldRecordingsIfNeeded(maxFiles: 100)
        refreshData()
    }

    private static func persistRecoveryAudio(from tempURL: URL, existingArchive: URL?) -> URL {
        if let existingArchive, FileManager.default.fileExists(atPath: existingArchive.path) {
            return existingArchive
        }
        let dest = audioArchiveURL()
        if FileManager.default.fileExists(atPath: tempURL.path) {
            try? FileManager.default.copyItem(at: tempURL, to: dest)
        }
        return dest
    }

    private static func recordingsDirectoryURL() -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = support.appendingPathComponent("WiperFlow/recordings", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func audioArchiveURL() -> URL {
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyyMMdd_HHmmss"
        return recordingsDirectoryURL()
            .appendingPathComponent("dictation_\(fmt.string(from: Date()))_\(UUID().uuidString.prefix(6)).wav")
    }

    private static func pruneOldRecordingsIfNeeded(maxFiles: Int = 100) {
        let fm = FileManager.default
        let dir = recordingsDirectoryURL()
        guard let urls = try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }
        let wavs = urls.filter { $0.pathExtension.lowercased() == "wav" }
        guard wavs.count > maxFiles else { return }
        let sorted = wavs.sorted { a, b in
            let da = (try? a.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let db = (try? b.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return da > db
        }
        for stale in sorted.dropFirst(maxFiles) {
            try? fm.removeItem(at: stale)
        }
    }
}
