import Testing
import Foundation
import AppKit
import SQLite3
@testable import WiperFlowCore

// MARK: - 1. DatabaseManager Tests

@Test func databaseCRUDAndAnalytics() {
    let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("wf_db_\(UUID().uuidString).sqlite")
    defer { try? FileManager.default.removeItem(at: url) }
    let db = DatabaseManager(databaseURL: url)

    // Defaults seeded
    #expect(db.fetchStyleProfiles().count >= 4)
    #expect(db.fetchTransformPresets().count >= 5)
    #expect(!db.fetchDictionaryEntries().isEmpty)
    #expect(!db.fetchSnippets().isEmpty)

    // Dictations + Stats
    let now = Date()
    let rec1 = DictationRecord(
        createdAt: now,
        rawText: "um hello wiper flow on my mac",
        cleanedText: "Hello WiperFlow on my Mac.",
        mode: .dictate,
        engineUsed: "Whisper Metal",
        llmUsed: "Apple AI",
        appName: "Code",
        durationSec: 3.0,
        asrLatencyMs: 180,
        llmLatencyMs: 240,
        totalLatencyMs: 420,
        fillersRemoved: 1,
        dictionaryHits: 1
    )
    let rec2 = DictationRecord(
        createdAt: Calendar.current.date(byAdding: .day, value: -1, to: now)!,
        rawText: "second day streak test message",
        cleanedText: "Second day streak test message.",
        mode: .dictate,
        engineUsed: "Apple Speech",
        llmUsed: "Rules",
        appName: "WhatsApp",
        durationSec: 2.5,
        asrLatencyMs: 80,
        llmLatencyMs: 0,
        totalLatencyMs: 80
    )
    db.insertDictation(rec1)
    db.insertDictation(rec2)

    #expect(db.fetchDictations().count == 2)
    #expect(db.fetchDictations(search: "WhatsApp").count == 1)

    db.toggleDictationFavorite(id: rec1.id)
    #expect(db.fetchDictations().first(where: { $0.id == rec1.id })?.isFavorite == true)

    let stats = db.computeStats()
    #expect(stats.totalWords == rec1.wordCount + rec2.wordCount)
    #expect(stats.streakDays == 2)
    #expect(stats.totalFillersRemoved == 1)
    #expect(stats.topApps.count == 2)

    // Notes CRUD
    let note = ScratchpadNote(title: "Release Checklist", content: "Ship native Mac app", isPinned: true)
    db.upsertNote(note)
    #expect(db.fetchNotes().count == 1)
    #expect(db.fetchNotes().first?.isPinned == true)
    db.deleteNote(id: note.id)
    #expect(db.fetchNotes().isEmpty)

    // Meetings CRUD
    let meeting = MeetingRecord(
        title: "Design Sync",
        durationSec: 120,
        transcript: "We decided to launch WiperFlow locally on Apple Silicon.",
        summary: "Launch locally on Apple Silicon.",
        chatHistory: [MeetingChatMessage(role: "user", content: "What did we decide?")]
    )
    db.upsertMeeting(meeting)
    #expect(db.fetchMeetings().count == 1)
    #expect(db.fetchMeetings().first?.chatHistory.count == 1)
    db.deleteMeeting(id: meeting.id)
    #expect(db.fetchMeetings().isEmpty)
}

// MARK: - 2. DeterministicTextProcessor Tests

@Test func deterministicProcessorRulesAndUnicode() {
    let ctx = AppContextSnapshot(
        appName: "WhatsApp",
        bundleID: "net.whatsapp.WhatsApp",
        windowTitle: "Team Chat",
        selectedText: "SELECTED_VALUE"
    )
    let dict = [
        DictionaryEntry(phrase: "wiper flow", replacement: "WiperFlow"),
        DictionaryEntry(phrase: "अ-अ", replacement: ""),
        DictionaryEntry(phrase: "acme india", replacement: "Acme India")
    ]
    let snippets = [
        SnippetEntry(trigger: "quick clip", expansion: "Clip: {clipboard} | Sel: {selected} | App: {app}")
    ]

    // 1. Snippet dynamic variable expansion
    let snipOut = DeterministicTextProcessor.process(
        text: "quick clip",
        dictionary: dict,
        snippets: snippets,
        context: ctx,
        stripFillers: true,
        autoPunctuate: true,
        clipboardText: "MY_CLIP"
    )
    #expect(snipOut.snippetUsed == "quick clip")
    #expect(snipOut.text == "Clip: MY_CLIP | Sel: SELECTED_VALUE | App: WhatsApp")

    // 2. Filler stripping + dictionary hit + Unicode Hindi preservation
    let mixed = "um, uh वही वाला same जी acme india के लिए wiper flow बढ़िया है"
    let mixedOut = DeterministicTextProcessor.process(
        text: mixed,
        dictionary: dict,
        snippets: snippets,
        context: ctx,
        stripFillers: true,
        autoPunctuate: true,
        clipboardText: nil
    )
    #expect(mixedOut.text.contains("Acme India"))
    #expect(mixedOut.text.contains("WiperFlow"))
    #expect(mixedOut.text.contains("वही वाला"))
    #expect(mixedOut.fillersRemoved >= 2)
    #expect(mixedOut.dictionaryHits >= 2)

    // 3. Spoken punctuation
    let punctOut = DeterministicTextProcessor.process(
        text: "hello comma world question mark",
        dictionary: [],
        snippets: [],
        context: ctx,
        stripFillers: false,
        autoPunctuate: true,
        clipboardText: nil
    )
    #expect(punctOut.text.contains(","))
    #expect(punctOut.text.contains("?"))

    // 4. Style profile resolution
    let profiles = [
        StyleProfile(name: "Natural", isDefault: true),
        StyleProfile(name: "Messaging Casual", matchAppKeywords: ["whatsapp"], formality: .casual),
        StyleProfile(name: "Code & Terminal", matchAppKeywords: ["terminal"], formality: .technical)
    ]
    let resolved = DeterministicTextProcessor.resolveStyleProfile(for: ctx, profiles: profiles)
    #expect(resolved.name == "Messaging Casual")

    // 5. Auto-correction suggestion
    let suggestion = DeterministicTextProcessor.suggestCorrection(raw: "I use wiperflow daily", edited: "I use WiperFlow daily")
    #expect(suggestion?.phrase == "wiperflow")
    #expect(suggestion?.replacement == "WiperFlow")
}

// MARK: - 3. Clipboard Snapshot & Restore Test

@Test func pasteboardSnapshotRoundTrip() {
    let pb = NSPasteboard(name: NSPasteboard.Name("com.wiperflow.test.\(UUID().uuidString)"))
    defer { pb.releaseGlobally() }

    pb.clearContents()
    let item = NSPasteboardItem()
    item.setString("Original Secret Text", forType: .string)
    item.setData(Data("<b>bold</b>".utf8), forType: .html)
    pb.writeObjects([item])

    let snap = TextInjector.snapshotPasteboard(pb)

    pb.clearContents()
    pb.setString("Temporary Dictation Paste", forType: .string)
    #expect(pb.string(forType: .string) == "Temporary Dictation Paste")

    TextInjector.restorePasteboard(snap, to: pb)
    #expect(pb.string(forType: .string) == "Original Secret Text")
    let restoredHTML = pb.data(forType: .html).flatMap { String(data: $0, encoding: .utf8) }
    #expect(restoredHTML == "<b>bold</b>")
}

// MARK: - 4. WisprFlowImporter Schema Test (Synthetic Read-Only DB)

@Test func wisprFlowImporterReadsSchemaSafely() throws {
    let srcURL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("wf_mock_wispr_\(UUID().uuidString).sqlite")
    let dstURL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("wf_target_\(UUID().uuidString).sqlite")
    defer {
        try? FileManager.default.removeItem(at: srcURL)
        try? FileManager.default.removeItem(at: dstURL)
    }

    var rawDB: OpaquePointer?
    #expect(sqlite3_open(srcURL.path, &rawDB) == SQLITE_OK)
    let schema = """
    CREATE TABLE Dictionary (id TEXT PRIMARY KEY, phrase TEXT, replacement TEXT, isSnippet INTEGER, isStarred INTEGER, frequencyUsed INTEGER, isDeleted INTEGER);
    INSERT INTO Dictionary VALUES ('1', 'apple silicon', 'Apple Silicon', 0, 1, 7, 0);
    INSERT INTO Dictionary VALUES ('2', 'my sig', 'Best regards, Alex', 1, 0, 3, 0);
    CREATE TABLE Notes (id TEXT PRIMARY KEY, title TEXT, content TEXT, pinned INTEGER, createdAt TEXT, modifiedAt TEXT, isDeleted INTEGER);
    INSERT INTO Notes VALUES ('11111111-1111-1111-1111-111111111111', 'Test Note', 'Imported body', 1, '2026-12-25 10:00:00', '2026-12-25 10:05:00', 0);
    CREATE TABLE History (transcriptEntityId TEXT PRIMARY KEY, asrText TEXT, formattedText TEXT, timestamp TEXT, app TEXT, duration REAL, e2eLatency REAL, numWords INTEGER, language TEXT, isArchived INTEGER);
    INSERT INTO History VALUES ('22222222-2222-2222-2222-222222222222', 'um hi team', 'Hi team.', '2026-12-25 12:00:00', 'Slack', 2.0, 0.45, 2, 'en', 0);
    """
    #expect(sqlite3_exec(rawDB, schema, nil, nil, nil) == SQLITE_OK)
    sqlite3_close(rawDB)

    let targetDB = DatabaseManager(databaseURL: dstURL)
    let report = try WisprFlowImporter.importAll(from: srcURL, into: targetDB, historyLimit: 50)
    #expect(report.dictionaryImported == 1)
    #expect(report.snippetsImported == 1)
    #expect(report.notesImported == 1)
    #expect(report.historyImported == 1)
    #expect(targetDB.fetchDictations().first?.cleanedText == "Hi team.")
}

// MARK: - 5. Live Apple SpeechTranscriber Locales Check

@Test func appleSpeechLocalesAvailable() async {
    #expect(AppleSpeechBridge.isSupported == true)
    let bridge = AppleSpeechBridge()
    let supported = await bridge.supportedLocaleIdentifiers()
    #expect(supported.contains("en_IN"))
    #expect(supported.contains("en_US"))
    #expect(supported.contains("hi_IN"))
    #expect(supported.contains("pa_IN"))
}

// MARK: - 6. Live Apple Intelligence (FoundationModels) Cleanup & Edit Test

@Test func appleIntelligenceCleanupAndEdit() async throws {
    guard AppleIntelligenceBridge.isAvailable else { return }
    let bridge = AppleIntelligenceBridge.shared

    let t0 = CFAbsoluteTimeGetCurrent()
    let cleaned = try await bridge.complete(
        instructions: "Remove filler words and false starts. Keep meaning and names intact. Return ONLY the cleaned text with no quotes or explanation.",
        prompt: "um, hey team so uh I wanted to send the WiperFlow build, scratch that, release build by Friday at 5 PM."
    )
    let ms = Int((CFAbsoluteTimeGetCurrent() - t0) * 1000.0)
    print("[BENCH] Apple Intelligence cleanup: \(ms)ms -> \(cleaned)")
    #expect(!cleaned.isEmpty)
    #expect(cleaned.localizedCaseInsensitiveContains("Friday"))

    let t1 = CFAbsoluteTimeGetCurrent()
    let edited = try await bridge.complete(
        instructions: "Transform the text according to the instruction. Return ONLY the resulting text.",
        prompt: "Instruction: convert into a concise 2-item bullet list.\nText: We need to test the local Whisper Metal server on Apple Silicon and verify Apple Intelligence cleanup speed."
    )
    let ms2 = Int((CFAbsoluteTimeGetCurrent() - t1) * 1000.0)
    print("[BENCH] Apple Intelligence Voice Edit: \(ms2)ms -> \(edited)")
    #expect(!edited.isEmpty)
    #expect(edited.contains("Whisper") || edited.contains("Metal"))
}

// MARK: - 7. Live Whisper Metal Server Speech Transcription Benchmark

@Test func whisperServerMetalTranscribesRealSpeech() async throws {
    guard let modelPath = WhisperServerManager.resolveDefaultModelPath() else {
        Issue.record("No GGML model found on disk")
        return
    }
    let tmpDir = URL(fileURLWithPath: NSTemporaryDirectory())
    let aiffURL = tmpDir.appendingPathComponent("wf_bench_\(UUID().uuidString).aiff")
    let wavURL = tmpDir.appendingPathComponent("wf_bench_\(UUID().uuidString).wav")
    defer {
        try? FileManager.default.removeItem(at: aiffURL)
        try? FileManager.default.removeItem(at: wavURL)
    }

    // Synthesize real spoken audio via macOS `say`
    let say = Process()
    say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
    say.arguments = ["-o", aiffURL.path, "Testing WiperFlow local Metal transcription on Apple Silicon."]
    try say.run()
    say.waitUntilExit()
    #expect(say.terminationStatus == 0)

    // Convert to 16kHz mono PCM WAV via ffmpeg
    let ffmpegPath = ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"].first(where: { FileManager.default.isExecutableFile(atPath: $0) }) ?? "/opt/homebrew/bin/ffmpeg"
    let ffmpeg = Process()
    ffmpeg.executableURL = URL(fileURLWithPath: ffmpegPath)
    ffmpeg.arguments = ["-y", "-i", aiffURL.path, "-ar", "16000", "-ac", "1", "-c:a", "pcm_s16le", wavURL.path]
    ffmpeg.standardOutput = Pipe()
    ffmpeg.standardError = Pipe()
    try ffmpeg.run()
    ffmpeg.waitUntilExit()
    #expect(ffmpeg.terminationStatus == 0)

    // Start whisper-server on isolated test port 18499
    let server = WhisperServerManager(port: 18499)
    defer { server.shutdown() }

    let bootStart = CFAbsoluteTimeGetCurrent()
    try await server.ensureRunning(modelPath: modelPath, port: 18499)
    let bootMs = Int((CFAbsoluteTimeGetCurrent() - bootStart) * 1000.0)
    #expect(await server.isHealthy() == true)

    let res = try await server.transcribe(
        wavURL: wavURL,
        language: "en",
        translateToEnglish: false,
        initialPrompt: "WiperFlow, Apple Silicon, Swift"
    )
    let warmRes = try await server.transcribe(
        wavURL: wavURL,
        language: "en",
        translateToEnglish: false,
        initialPrompt: "WiperFlow, Apple Silicon, Swift"
    )
    print("[BENCH] whisper-server boot (\(URL(fileURLWithPath: modelPath).lastPathComponent)): \(bootMs)ms")
    print("[BENCH] whisper-server cold inference: \(Int(res.latencyMs))ms -> \(res.text)")
    print("[BENCH] whisper-server warm inference: \(Int(warmRes.latencyMs))ms -> \(warmRes.text)")
    #expect(res.text.localizedCaseInsensitiveContains("Apple Silicon") || res.text.localizedCaseInsensitiveContains("WiperFlow") || res.text.localizedCaseInsensitiveContains("transcription"))
    #expect(warmRes.text.localizedCaseInsensitiveContains("Apple Silicon") || warmRes.text.localizedCaseInsensitiveContains("WiperFlow") || warmRes.text.localizedCaseInsensitiveContains("transcription"))
}

// MARK: - 8. Anti-Hallucination Dictation Pipeline Test

@Test func dictationPipelineNeverAnswersQuestions() async {
    let settings = SettingsStore(defaults: UserDefaults(suiteName: "com.wiperflow.test.\(UUID().uuidString)")!)
    settings.llmProvider = .appleIntelligence
    settings.autoCleanupEnabled = true
    settings.aiPolishForDictation = true
    settings.stripFillersEnabled = true

    let ctx = AppContextSnapshot(appName: "Messages", bundleID: "com.apple.MobileSMS")
    let styles = [StyleProfile(name: "Natural", isDefault: true)]

    let q1 = await PostProcessingPipeline.shared.processDictation(
        rawText: "What are you doing?",
        mode: .dictate,
        context: ctx,
        dictionary: [],
        snippets: [],
        styleProfiles: styles,
        settings: settings
    )
    print("[TEST] Q1 (\(q1.llmUsed), \(Int(q1.llmLatencyMs))ms): \(q1.cleanedText)")
    #expect(q1.cleanedText.localizedCaseInsensitiveContains("what are you doing"))
    #expect(q1.llmLatencyMs == 0)

    let q2 = await PostProcessingPipeline.shared.processDictation(
        rawText: "um Can you explain why my Swift build failed on macOS yesterday afternoon?",
        mode: .dictate,
        context: ctx,
        dictionary: [],
        snippets: [],
        styleProfiles: styles,
        settings: settings
    )
    print("[TEST] Q2 (\(q2.llmUsed), \(Int(q2.llmLatencyMs))ms): \(q2.cleanedText)")
    #expect(q2.cleanedText.localizedCaseInsensitiveContains("build") || q2.cleanedText.localizedCaseInsensitiveContains("swift"))
    #expect(!q2.cleanedText.localizedCaseInsensitiveContains("i cannot"))
    #expect(!q2.cleanedText.localizedCaseInsensitiveContains("i am an"))
}

// MARK: - 9. Hotkey Hold-to-Talk & Double-Tap Hands-Free State Machine Tests

@Test func hotkeyHoldAndDoubleTapStateMachine() {
    let hm = HotkeyManager()
    var starts = 0
    var stops = 0
    var latches = 0
    var silentCancels = 0
    hm.onStart = { _ in starts += 1 }
    hm.onStop = { stops += 1 }
    hm.onLatchHandsFree = { latches += 1 }
    hm.onSilentCancel = { silentCancels += 1 }

    // 1. Double-tap Fn -> latches hands-free cleanly, lifting finger keeps recording, next tap stops!
    hm._testSimulateTriggerDown()
    #expect(hm._testState.isPendingHold == true)
    #expect(hm._testState.isRecording == false)
    hm._testSimulateTriggerUp()
    #expect(hm._testState.isRecording == false)
    #expect(hm._testState.isPendingHold == false)

    // Second tap within 420ms window
    hm._testSimulateTriggerDown()
    #expect(hm._testState.isRecording == true)
    #expect(hm._testState.isHandsFree == true)
    // Lifting finger after double-tap MUST keep recording!
    hm._testSimulateTriggerUp()
    #expect(hm._testState.isRecording == true)
    #expect(hm._testState.isHandsFree == true)

    // Single tap Fn stops hands-free recording
    hm._testSimulateTriggerDown()
    #expect(hm._testState.isRecording == false)
    #expect(hm._testState.isHandsFree == false)
    hm._testSimulateTriggerUp()

    // 2. Push-to-talk hold -> starts on hold fire, stops on release
    let hm2 = HotkeyManager()
    hm2._testSimulateTriggerDown()
    hm2._testFirePendingHoldNow()
    #expect(hm2._testState.isRecording == true)
    #expect(hm2._testState.isHandsFree == false)
    // Simulate held >= 0.30s
    Thread.sleep(forTimeInterval: 0.31)
    hm2._testSimulateTriggerUp()
    #expect(hm2._testState.isRecording == false)
    _ = (starts, stops, latches, silentCancels)
}

// MARK: - 10. Instant base.en Metal Latency Benchmark (< 500ms warm)

@Test func whisperBaseEnInstantLatencyBenchmark() async throws {
    let baseEnPath = WhisperServerManager.modelsDirectories()[0].appendingPathComponent("ggml-base.en.bin").path
    guard FileManager.default.fileExists(atPath: baseEnPath) else { return }

    let tmpDir = URL(fileURLWithPath: NSTemporaryDirectory())
    let aiffURL = tmpDir.appendingPathComponent("wf_fast_\(UUID().uuidString).aiff")
    let wavURL = tmpDir.appendingPathComponent("wf_fast_\(UUID().uuidString).wav")
    defer {
        try? FileManager.default.removeItem(at: aiffURL)
        try? FileManager.default.removeItem(at: wavURL)
    }

    let say = Process()
    say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
    say.arguments = ["-o", aiffURL.path, "Hey team let us ship the fast dictation update today."]
    try say.run()
    say.waitUntilExit()

    let ffmpegPath2 = ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"].first(where: { FileManager.default.isExecutableFile(atPath: $0) }) ?? "/opt/homebrew/bin/ffmpeg"
    let ffmpeg = Process()
    ffmpeg.executableURL = URL(fileURLWithPath: ffmpegPath2)
    ffmpeg.arguments = ["-y", "-i", aiffURL.path, "-ar", "16000", "-ac", "1", "-c:a", "pcm_s16le", wavURL.path]
    ffmpeg.standardOutput = Pipe()
    ffmpeg.standardError = Pipe()
    try ffmpeg.run()
    ffmpeg.waitUntilExit()

    let server = WhisperServerManager(port: 18498)
    defer { server.shutdown() }
    try await server.ensureRunning(modelPath: baseEnPath, port: 18498)

    let cold = try await server.transcribe(wavURL: wavURL, language: "en", translateToEnglish: false)
    let warm = try await server.transcribe(wavURL: wavURL, language: "en", translateToEnglish: false)
    print("[BENCH] base.en cold: \(Int(cold.latencyMs))ms -> \(cold.text)")
    print("[BENCH] base.en warm: \(Int(warm.latencyMs))ms -> \(warm.text)")
    #expect(warm.text.localizedCaseInsensitiveContains("ship") || warm.text.localizedCaseInsensitiveContains("dictation"))
    #expect(warm.latencyMs < 500)
}

// MARK: - 11. Triple-Layer IOHID + CGEventTap Deduplication Test

@Test func hotkeyIOHIDAndDeduplication() {
    let hm = HotkeyManager()
    defer { hm.stop() }
    hm.start(trigger: .fn, doubleTapEnabled: true)
    print("[TEST] HotkeyManager live summary: \(hm.listenerSummary)")

    var starts = 0
    var stops = 0
    var latches = 0
    hm.onStart = { _ in starts += 1 }
    hm.onStop = { stops += 1 }
    hm.onLatchHandsFree = { latches += 1 }

    // Simulate BOTH IOHID and CGEventTap firing for the same physical Hold down/up
    hm._testSimulateFnEdge(isDown: true, source: "IOHID")
    hm._testSimulateFnEdge(isDown: true, source: "CGEventTap")
    hm._testFirePendingHoldNow()
    #expect(hm._testState.isRecording == true)
    #expect(hm._testState.isHandsFree == false)
    Thread.sleep(forTimeInterval: 0.30)
    hm._testSimulateFnEdge(isDown: false, source: "IOHID")
    hm._testSimulateFnEdge(isDown: false, source: "CGEventTap")
    #expect(hm._testState.isRecording == false)

    // Simulate Double-Tap with simultaneous IOHID + CGEventTap edges
    hm._testSimulateFnEdge(isDown: true, source: "IOHID")
    hm._testSimulateFnEdge(isDown: true, source: "CGEventTap")
    hm._testSimulateFnEdge(isDown: false, source: "IOHID")
    hm._testSimulateFnEdge(isDown: false, source: "CGEventTap")
    #expect(hm._testState.isRecording == false)

    hm._testSimulateFnEdge(isDown: true, source: "IOHID")
    hm._testSimulateFnEdge(isDown: true, source: "CGEventTap")
    #expect(hm._testState.isRecording == true)
    #expect(hm._testState.isHandsFree == true)
    hm._testSimulateFnEdge(isDown: false, source: "IOHID")
    hm._testSimulateFnEdge(isDown: false, source: "CGEventTap")
    #expect(hm._testState.isRecording == true)

    // Single tap stops hands-free
    hm._testSimulateFnEdge(isDown: true, source: "IOHID")
    hm._testSimulateFnEdge(isDown: false, source: "IOHID")
    #expect(hm._testState.isRecording == false)

    // Drain main queue callbacks deterministically regardless of runner thread
    if Thread.isMainThread {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    } else {
        DispatchQueue.main.sync {}
    }
    print("[TEST] hotkeyIOHIDAndDeduplication counts starts=\(starts) stops=\(stops) latches=\(latches)")
    #expect(starts == 2)
    #expect(stops == 2)
    #expect(latches == 1)
}

// MARK: - 12. Punctuation Spacing & Conversational Filler Cleanup Test

@Test func punctuationSpacingAndFillerCleanupPreservesTechnicalTokens() {
    let ctx = AppContextSnapshot(appName: "Messages", bundleID: "com.apple.MobileSMS")
    let dict = [
        DictionaryEntry(phrase: "whisper flow", replacement: "Wispr Flow"),
        DictionaryEntry(phrase: "this puflo", replacement: "Wispr Flow"),
        DictionaryEntry(phrase: "function key", replacement: "fn key")
    ]

    let sample = "When you know.There's a bug, like, you know, with the function key so.Yeah fix this puflo on v3.0 at 127.0.0.1 and pi 3.14 in app.swift via github.com."
    let out = DeterministicTextProcessor.process(
        text: sample,
        dictionary: dict,
        snippets: [],
        context: ctx,
        stripFillers: true,
        autoPunctuate: false,
        clipboardText: nil
    )

    #expect(out.text.contains("know. There's"))
    #expect(out.text.contains("so. Yeah"))
    #expect(!out.text.lowercased().contains("like, you know"))
    #expect(out.text.contains("fn key"))
    #expect(out.text.contains("Wispr Flow"))
    #expect(out.text.contains("v3.0"))
    #expect(out.text.contains("127.0.0.1"))
    #expect(out.text.contains("3.14"))
    #expect(out.text.contains("app.swift"))
    #expect(out.text.contains("github.com"))

    let prompt = DeterministicTextProcessor.buildWhisperPrompt(from: [], context: .empty)
    #expect(prompt.contains("Wispr Flow"))
    #expect(prompt.contains("fn key"))
    #expect(prompt.contains("Apple Silicon"))
}

// MARK: - 13. Smart Consecutive-Dictation Spacing Test

@Test func cursorInsertionSmartSpacing() {
    let now: CFAbsoluteTime = 1_000.0

    // 1. AX reports '.' immediately before caret -> prepend single space
    let axPeriod = AppContextSnapshot(appName: "Notes", bundleID: "com.apple.Notes", charBeforeCaret: ".")
    #expect(AppCoordinator.formatForCursorInsertion(
        "You will be fine.",
        context: axPeriod,
        lastPasteBundleID: nil,
        lastPasteWindowTitle: nil,
        lastPasteTime: nil,
        lastPasteEndedWithWhitespace: false,
        now: now
    ) == " You will be fine.")

    // 2. AX confirms caret at start of field ("") -> no space
    let axStart = AppContextSnapshot(appName: "Notes", bundleID: "com.apple.Notes", charBeforeCaret: "")
    #expect(AppCoordinator.formatForCursorInsertion(
        "Hello.",
        context: axStart,
        lastPasteBundleID: "com.apple.Notes",
        lastPasteWindowTitle: "",
        lastPasteTime: now - 2,
        lastPasteEndedWithWhitespace: false,
        now: now
    ) == "Hello.")

    // 3. AX confirms space already before caret -> no double space
    let axSpace = AppContextSnapshot(appName: "Notes", bundleID: "com.apple.Notes", charBeforeCaret: " ")
    #expect(AppCoordinator.formatForCursorInsertion(
        "Hello.",
        context: axSpace,
        lastPasteBundleID: "com.apple.Notes",
        lastPasteWindowTitle: "",
        lastPasteTime: now - 2,
        lastPasteEndedWithWhitespace: false,
        now: now
    ) == "Hello.")

    // 4. Electron/webview (charBeforeCaret == nil) + recent same-app/window paste -> prepend space
    let electronCtx = AppContextSnapshot(appName: "Code", bundleID: "com.example.code", windowTitle: "Chat")
    #expect(AppCoordinator.formatForCursorInsertion(
        "Can you fix it?",
        context: electronCtx,
        lastPasteBundleID: "com.example.code",
        lastPasteWindowTitle: "Chat",
        lastPasteTime: now - 8.0,
        lastPasteEndedWithWhitespace: false,
        now: now
    ) == " Can you fix it?")

    // 5. After >45s or different app/window -> no space
    #expect(AppCoordinator.formatForCursorInsertion(
        "Fresh start.",
        context: electronCtx,
        lastPasteBundleID: "com.example.code",
        lastPasteWindowTitle: "Chat",
        lastPasteTime: now - 60.0,
        lastPasteEndedWithWhitespace: false,
        now: now
    ) == "Fresh start.")
    #expect(AppCoordinator.formatForCursorInsertion(
        "Other window.",
        context: electronCtx,
        lastPasteBundleID: "com.example.code",
        lastPasteWindowTitle: "Other",
        lastPasteTime: now - 2.0,
        lastPasteEndedWithWhitespace: false,
        now: now
    ) == "Other window.")

    // 6. Leading attached punctuation -> no space
    #expect(AppCoordinator.formatForCursorInsertion(
        ", right?",
        context: axPeriod,
        lastPasteBundleID: "com.apple.Notes",
        lastPasteWindowTitle: "",
        lastPasteTime: now - 2.0,
        lastPasteEndedWithWhitespace: false,
        now: now
    ) == ", right?")
}

// MARK: - 14. Hinglish Prompt Cue & Bounds Test

@Test func hinglishPromptIncludesRomanCueAndBoundsLength() {
    let prompt = DeterministicTextProcessor.buildWhisperPrompt(from: [], context: .empty, language: .hinglish)
    #expect(prompt.contains("Hinglish"))
    #expect(prompt.count <= 195)
}

// MARK: - 15. Quiet Mic Speech Normalization Test

@Test func audioNormalizationBoostsQuietSpeechWithoutClipping() {
    // 1. Quiet 0.03-amplitude sine wave should be boosted cleanly without clipping
    let quietSamples = (0..<1600).map { i -> Float in
        0.03 * sin(Float(i) * 2.0 * .pi * 220.0 / 16000.0)
    }
    let normalized = AudioCaptureEngine.normalizeSpeechSamples(quietSamples)
    let origRMS = sqrt(quietSamples.reduce(0) { $0 + $1 * $1 } / Float(quietSamples.count))
    let newRMS = sqrt(normalized.reduce(0) { $0 + $1 * $1 } / Float(normalized.count))
    let maxPeak = normalized.map { abs($0) }.max() ?? 0
    #expect(newRMS > origRMS * 2.5)
    #expect(maxPeak <= 0.95)

    // 2. Digital silence / floor hiss (< 0.002 peak) must remain untouched
    let silenceSamples = (0..<1600).map { i -> Float in
        0.0005 * sin(Float(i) * 2.0 * .pi * 100.0 / 16000.0)
    }
    let untouched = AudioCaptureEngine.normalizeSpeechSamples(silenceSamples)
    #expect(untouched == silenceSamples)
}

// MARK: - 16. Dynamic Liquid Waveform Visualizer Test

@Test func audioVisualizerRespondsDynamicallyToQuietSpeech() {
    // Quiet -30 dBFS speech (~0.0316 RMS) should animate visibly with strong center bounce
    let quietSpeech = (0..<1024).map { i -> Float in
        0.045 * sin(Float(i) * 2.0 * .pi * 250.0 / 16000.0)
    }
    var levels = Array(repeating: Float(0), count: AudioCaptureEngine.levelBandCount)
    for _ in 0..<4 {
        levels = AudioCaptureEngine.compute24BandLevels(from: quietSpeech, previous: levels)
    }
    let speechMax = levels.max() ?? 0
    #expect(speechMax > 0.45)

    // Silence should decay cleanly back down
    let silence = Array(repeating: Float(0), count: 1024)
    for _ in 0..<8 {
        levels = AudioCaptureEngine.compute24BandLevels(from: silence, previous: levels)
    }
    let silenceMax = levels.max() ?? 0
    #expect(silenceMax < 0.15)
}

// MARK: - 17. Pause-Chunked Streaming Split Offset Test

@Test func quietSplitOffsetFindsPauseAndRespectsHardCap() {
    // 1. Short clip (< 6.5s / 104,000 samples) -> nil (zero overhead on short dictations)
    let shortClip = [Float](repeating: 0.08, count: 96_000)
    #expect(AudioCaptureEngine.findQuietSplitOffset(in: shortClip) == nil)

    // 2. 9s clip with a quiet pause between 7.5s and 8.2s -> splits cleanly inside pause
    var pausedClip = (0..<144_000).map { i -> Float in
        0.10 * sin(Float(i) * 2.0 * .pi * 220.0 / 16_000.0)
    }
    for i in 120_000..<131_200 {
        pausedClip[i] = 0.001
    }
    let split = AudioCaptureEngine.findQuietSplitOffset(in: pausedClip)
    #expect(split != nil)
    if let split {
        #expect(split >= 118_000 && split <= 133_000)
    }

    // 3. 11.5s non-stop loud speech with one slight dip -> still splits cleanly at hard cap (10.5s)
    var nonstop = (0..<184_000).map { i -> Float in
        0.14 * sin(Float(i) * 2.0 * .pi * 240.0 / 16_000.0)
    }
    for i in 156_000..<162_000 {
        nonstop[i] = 0.04
    }
    let hardSplit = AudioCaptureEngine.findQuietSplitOffset(in: nonstop)
    #expect(hardSplit != nil)
    if let hardSplit {
        #expect(hardSplit >= 144_000 && hardSplit <= 184_000)
    }
}

// MARK: - 18. Screen-Aware Vocabulary & Comma-Less Hinglish Filler Cleanup Test

@Test func screenAwareVocabularyAndCommaLessHinglishFillers() {
    let ctx = AppContextSnapshot(
        appName: "Code",
        bundleID: "com.example.code",
        windowTitle: "AudioCaptureEngine.swift — Helium",
        surroundingText: "Working on whisper-server and WiperFlow bundle_app.sh"
    )
    let terms = DeterministicTextProcessor.extractContextTerms(from: ctx, maxTerms: 6)
    #expect(terms.contains("AudioCaptureEngine.swift"))
    #expect(terms.contains("Helium"))
    #expect(terms.contains("whisper-server"))
    #expect(terms.contains("WiperFlow"))

    let prompt = DeterministicTextProcessor.buildWhisperPrompt(from: [], context: ctx, language: .hinglish)
    #expect(prompt.contains("Hinglish"))
    #expect(prompt.count <= 195)

    let dict = [
        DictionaryEntry(phrase: "wispflow", replacement: "WiperFlow"),
        DictionaryEntry(phrase: "wisp flow", replacement: "WiperFlow"),
        DictionaryEntry(phrase: "wipe a flow", replacement: "WiperFlow")
    ]
    let sample = "Na bro like you know WispFlow is crazy, you know do you know where the file is?"
    let out = DeterministicTextProcessor.process(
        text: sample,
        dictionary: dict,
        snippets: [],
        context: ctx,
        stripFillers: true,
        autoPunctuate: false
    )
    #expect(!out.text.lowercased().contains("like you know"))
    #expect(out.text.contains("WiperFlow"))
    #expect(out.text.lowercased().contains("do you know"))
}

// MARK: - 19. StyleProfile Preferred Mode SQLite Persistence Test

@Test func styleProfilePreferredModePersistsInSQLite() {
    let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("wf_mode_\(UUID().uuidString).sqlite")
    defer { try? FileManager.default.removeItem(at: url) }
    let db = DatabaseManager(databaseURL: url)

    let custom = StyleProfile(
        name: "Chat Hinglish",
        matchAppKeywords: ["whatsapp"],
        formality: .casual,
        preferredMode: .hinglish
    )
    let dev = StyleProfile(
        name: "Terminal Fast",
        matchAppKeywords: ["terminal"],
        formality: .technical,
        preferredMode: .fastEN
    )
    db.upsertStyleProfile(custom)
    db.upsertStyleProfile(dev)

    let fetched = db.fetchStyleProfiles()
    #expect(fetched.first(where: { $0.name == "Chat Hinglish" })?.preferredMode == .hinglish)
    #expect(fetched.first(where: { $0.name == "Terminal Fast" })?.preferredMode == .fastEN)
    #expect(fetched.first(where: { $0.isDefault })?.preferredMode == .inherit)
}

// MARK: - 20. Hinglish Voice Edit & Rule Compatibility Test

@Test func hinglishVoiceEditInstructionsAllowHinglishCommands() async {
    let settings = SettingsStore(defaults: UserDefaults(suiteName: "com.wiperflow.test.\(UUID().uuidString)")!)
    settings.llmProvider = .none
    let ctx = AppContextSnapshot(appName: "Notes", bundleID: "com.apple.Notes", selectedText: "Hello team, meeting moved to 5pm.")
    let styles = [StyleProfile(name: "Natural", isDefault: true)]
    let out = await PostProcessingPipeline.shared.processDictation(
        rawText: "isko short formal email bana de",
        mode: .edit,
        context: ctx,
        dictionary: [],
        snippets: [],
        styleProfiles: styles,
        settings: settings
    )
    #expect(out.cleanedText.localizedCaseInsensitiveContains("formal email"))
    #expect(out.cleanedText.localizedCaseInsensitiveContains("bana de"))
}

// MARK: - 21. Voice Activity Gate Test

@Test func voiceActivityGateRejectsSilenceAndAcceptsSpeech() {
    let silence = [Float](repeating: 0, count: 16_000)
    #expect(AudioCaptureEngine.hasVoiceActivity(in: silence) == false)

    let roomHiss = (0..<16_000).map { i -> Float in
        0.002 * sin(Float(i) * 0.7)
    }
    #expect(AudioCaptureEngine.hasVoiceActivity(in: roomHiss) == false)

    let speech = (0..<16_000).map { i -> Float in
        0.08 * sin(Float(i) * 2.0 * .pi * 220.0 / 16_000.0)
    }
    #expect(AudioCaptureEngine.hasVoiceActivity(in: speech) == true)

    // Brief 120ms burst inside 1.5s quiet clip (> 2% active frames) should pass
    var shortBurst = [Float](repeating: 0, count: 24_000)
    for i in 4_000..<6_000 {
        shortBurst[i] = 0.06 * sin(Float(i) * 2.0 * .pi * 250.0 / 16_000.0)
    }
    #expect(AudioCaptureEngine.hasVoiceActivity(in: shortBurst) == true)
}

// MARK: - 22. Whisper Auto-Chunking Long Audio Test (> 11.2s without truncation)

@Test func whisperServerAutoChunksLongAudioWithoutTruncation() async throws {
    guard let modelPath = WhisperServerManager.resolveDefaultModelPath() else {
        Issue.record("No GGML model found on disk")
        return
    }

    let tmpDir = URL(fileURLWithPath: NSTemporaryDirectory())
    let aiffURL = tmpDir.appendingPathComponent("wf_long_\(UUID().uuidString).aiff")
    let wavURL = tmpDir.appendingPathComponent("wf_long_\(UUID().uuidString).wav")
    defer {
        try? FileManager.default.removeItem(at: aiffURL)
        try? FileManager.default.removeItem(at: wavURL)
    }

    // Generate a ~20-24s spoken recording with an anchor word near the end to prove zero truncation.
    let longText = "Alpha testing WiperFlow local Metal transcription across long multi sentence dictation recordings. We want fast latency and high accuracy without cutting off the middle of a paragraph or losing context. Wait one moment while we continue speaking clearly into the microphone so the audio exceeds eleven seconds by a wide margin. Finally, remember the closing verification keyword lighthouse."
    let say = Process()
    say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
    say.arguments = ["-r", "165", "-o", aiffURL.path, longText]
    try say.run()
    say.waitUntilExit()
    #expect(say.terminationStatus == 0)

    let ffmpegPath = ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"].first(where: { FileManager.default.isExecutableFile(atPath: $0) }) ?? "/opt/homebrew/bin/ffmpeg"
    let ffmpeg = Process()
    ffmpeg.executableURL = URL(fileURLWithPath: ffmpegPath)
    ffmpeg.arguments = ["-y", "-i", aiffURL.path, "-ar", "16000", "-ac", "1", "-c:a", "pcm_s16le", wavURL.path]
    ffmpeg.standardOutput = Pipe()
    ffmpeg.standardError = Pipe()
    try ffmpeg.run()
    ffmpeg.waitUntilExit()
    #expect(ffmpeg.terminationStatus == 0)

    let decoded = AudioCaptureEngine.readWAVSamples(from: wavURL)
    #expect(decoded != nil)
    let durSec = Double(decoded?.samples.count ?? 0) / Double(decoded?.sampleRate ?? 16_000)
    #expect(durSec > 12.0)

    let server = WhisperServerManager(port: 18496)
    defer { server.shutdown() }
    try await server.ensureRunning(modelPath: modelPath, port: 18496)

    let res = try await server.transcribe(
        wavURL: wavURL,
        language: "en",
        translateToEnglish: false,
        initialPrompt: "WiperFlow, lighthouse, latency, accuracy"
    )
    print("[BENCH] long-clip (\(String(format: "%.1f", durSec))s) auto-chunked in \(Int(res.latencyMs))ms -> \(res.text)")
    #expect(res.text.localizedCaseInsensitiveContains("alpha"))
    #expect(res.text.localizedCaseInsensitiveContains("lighthouse"))
}

// MARK: - 23. UpdateService SemVer Comparison Test

@Test func updateServiceSemVerComparison() {
    #expect(UpdateService.isVersion("v1.1.0", newerThan: "1.0.0") == true)
    #expect(UpdateService.isVersion("1.2", newerThan: "1.1.9") == true)
    #expect(UpdateService.isVersion("v1.10.0", newerThan: "v1.9.9") == true)
    #expect(UpdateService.isVersion("v1.1.0", newerThan: "1.1.0") == false)
    #expect(UpdateService.isVersion("1.0.9", newerThan: "1.1.0") == false)
    #expect(UpdateService.isVersion("v2.0.0-beta.1", newerThan: "1.9.0") == true)
}

// MARK: - 24. UpdateService SHA-256 Checksum Parsing Test

@Test func updateServiceChecksumParsing() {
    let sample = """
    # WiperFlow v1.1.0 checksums
    0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef  WiperFlow-v1.1.0-arm64.dmg
    fedcba9876543210fedcba9876543210fedcba9876543210fedcba9876543210 *WiperFlow-Setup-v1.1.0-x64.exe
    invalidhash  WiperFlow-bad.dmg
    """
    #expect(UpdateService.parseChecksum(for: "WiperFlow-v1.1.0-arm64.dmg", from: sample) == "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef")
    #expect(UpdateService.parseChecksum(for: "WiperFlow-Setup-v1.1.0-x64.exe", from: sample) == "fedcba9876543210fedcba9876543210fedcba9876543210fedcba9876543210")
    #expect(UpdateService.parseChecksum(for: "WiperFlow-bad.dmg", from: sample) == nil)
    #expect(UpdateService.parseChecksum(for: "missing.dmg", from: sample) == nil)
}
