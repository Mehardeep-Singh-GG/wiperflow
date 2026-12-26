import Foundation
import AVFoundation
import Speech

// MARK: - Errors

public enum ASRRouterError: LocalizedError, Sendable {
    case invalidDownloadURL(String)
    case downloadFailed(String)
    case noEngineAvailable(String)

    public var errorDescription: String? {
        switch self {
        case .invalidDownloadURL(let url):
            return "Invalid model download URL: \(url)"
        case .downloadFailed(let reason):
            return "Model download failed: \(reason)"
        case .noEngineAvailable(let reason):
            return "No ASR engine available to transcribe audio: \(reason)"
        }
    }
}

// MARK: - ASRRouter

/// Unified speech recognition orchestrator coordinating local Metal `whisper-server`,
/// live on-device `AppleSpeechBridge` (macOS 26+), and cloud BYOK providers with seamless fallback.
public final class ASRRouter: @unchecked Sendable {
    public let whisperServer: WhisperServerManager
    public let appleSpeech: AppleSpeechBridge
    public let cloudASR: CloudASREngine

    private let lock = NSLock()
    private var lastLiveStartTime: CFAbsoluteTime?
    private var activeDownloadDelegates: [UUID: ModelDownloadDelegate] = [:]

    public init(
        whisperServer: WhisperServerManager = WhisperServerManager(),
        appleSpeech: AppleSpeechBridge = AppleSpeechBridge(),
        cloudASR: CloudASREngine = CloudASREngine()
    ) {
        self.whisperServer = whisperServer
        self.appleSpeech = appleSpeech
        self.cloudASR = cloudASR
    }

    // MARK: - Warmup & Live Preview

    /// Warms up the local Whisper Metal server so first dictation is instantaneous.
    public func warmup(settings: SettingsStore) async {
        whisperServer.port = settings.whisperServerPort
        let shouldWarmWhisper = settings.asrProvider == .hybrid
            || settings.asrProvider == .localWhisper
            || settings.offlineFallbackEnabled

        guard shouldWarmWhisper,
              let modelPath = WhisperServerManager.resolveDefaultModelPath(preferred: settings.selectedWhisperModelPath) else {
            return
        }

        do {
            try await whisperServer.ensureRunning(modelPath: modelPath, port: settings.whisperServerPort)
        } catch {
            NSLog("WiperFlow ASRRouter warmup failed: %@", error.localizedDescription)
        }
    }

    /// Begins on-device Apple Speech live preview streaming for real-time HUD captions.
    public func startLivePreview(settings: SettingsStore, onPartial: @escaping (String) -> Void) {
        guard AppleSpeechBridge.isSupported else { return }
        // In Hybrid mode, Whisper Metal handles final transcription; only stream Apple Speech
        // when Speech Recognition is already authorized to avoid XPC stalls/permission spam.
        let speechStatus = SFSpeechRecognizer.authorizationStatus()
        if settings.asrProvider != .appleSpeech && speechStatus != .authorized {
            return
        }
        let shouldStream = settings.asrProvider == .hybrid
            || settings.asrProvider == .appleSpeech
            || settings.asrProvider == .localWhisper
            || settings.offlineFallbackEnabled
        guard shouldStream else { return }

        lock.lock()
        lastLiveStartTime = CFAbsoluteTimeGetCurrent()
        lock.unlock()

        let localeID = settings.language.appleLocaleID
        Task { [weak self] in
            guard let self else { return }
            do {
                try await self.appleSpeech.startLiveSession(localeID: localeID) { text, _ in
                    DispatchQueue.main.async {
                        onPartial(text)
                    }
                }
            } catch {
                NSLog("WiperFlow Apple Speech live preview unavailable: %@", error.localizedDescription)
            }
        }
    }

    /// Forwards a raw microphone `AVAudioPCMBuffer` to the live Apple Speech session.
    public func feedAudioBuffer(_ buffer: AVAudioPCMBuffer) {
        guard appleSpeech.isSessionActive else { return }
        appleSpeech.appendBuffer(buffer)
    }

    /// Cancels any active live preview stream immediately.
    public func cancelLivePreview() async {
        lock.lock()
        lastLiveStartTime = nil
        lock.unlock()
        await appleSpeech.cancelLiveSession()
    }

    // MARK: - Unified Transcription

    /// Transcribes `wavURL` using the active provider with automatic offline fallback when enabled.
    public func transcribe(
        wavURL: URL,
        durationSec: Double,
        mode: DictationMode,
        settings: SettingsStore,
        dictionaryPrompt: String? = nil,
        modelPathOverride: String? = nil,
        languageOverride: DictationLanguage? = nil
    ) async throws -> ASRResult {
        whisperServer.port = settings.whisperServerPort
        let translateToEnglish = (mode == .translate)
        let activeLanguage = languageOverride ?? settings.language
        let preferredModel = (modelPathOverride?.isEmpty == false) ? modelPathOverride! : settings.selectedWhisperModelPath
        let modelPath = WhisperServerManager.resolveDefaultModelPath(preferred: preferredModel)
        let modelFileLower = URL(fileURLWithPath: modelPath ?? "").lastPathComponent.lowercased()
        let isHinglishFineTune = modelFileLower.contains("apex-hinglish") || modelFileLower.contains("hinglish-swift")
        // Benchmark verified: Oriserve Hindi2Hinglish fine-tunes match -l hi accuracy at -l en
        // and run 2x faster than -l auto (1.1s vs 2.2s) with zero Devanagari drift.
        let whisperLang: String = {
            if isHinglishFineTune && (mode == .dictate || mode == .scratchpad || activeLanguage == .hinglish) {
                return "en"
            }
            return activeLanguage.whisperCode
        }()

        switch settings.asrProvider {
        case .hybrid:
            let finishStart = CFAbsoluteTimeGetCurrent()
            let appleText = await finishLiveTextIfActive()
            let appleLatencyMs = (CFAbsoluteTimeGetCurrent() - finishStart) * 1000.0

            guard let modelPath else {
                if !appleText.isEmpty {
                    return ASRResult(
                        text: appleText,
                        engineUsed: "Apple Speech (On-Device)",
                        detectedLanguage: settings.language.appleLocaleID,
                        latencyMs: appleLatencyMs
                    )
                }
                throw ASRRouterError.noEngineAvailable("No Whisper model installed and Apple Speech returned no text.")
            }

            do {
                try await whisperServer.ensureRunning(modelPath: modelPath, port: settings.whisperServerPort)
                let whisperResult = try await whisperServer.transcribe(
                    wavURL: wavURL,
                    language: whisperLang,
                    translateToEnglish: translateToEnglish,
                    initialPrompt: dictionaryPrompt
                )
                if !whisperResult.text.isEmpty || appleText.isEmpty {
                    return whisperResult
                }
                return ASRResult(
                    text: appleText,
                    engineUsed: "Apple Speech (Hybrid Fallback)",
                    detectedLanguage: settings.language.appleLocaleID,
                    latencyMs: whisperResult.latencyMs + appleLatencyMs
                )
            } catch {
                if !appleText.isEmpty {
                    NSLog("WiperFlow Hybrid Whisper failed (%@); falling back to Apple Speech", error.localizedDescription)
                    return ASRResult(
                        text: appleText,
                        engineUsed: "Apple Speech (Fallback)",
                        detectedLanguage: settings.language.appleLocaleID,
                        latencyMs: appleLatencyMs
                    )
                }
                throw error
            }

        case .localWhisper:
            let appleFallbackText = await finishLiveTextIfActive()

            do {
                guard let modelPath else {
                    throw WhisperServerError.modelNotFound(settings.selectedWhisperModelPath)
                }
                try await whisperServer.ensureRunning(modelPath: modelPath, port: settings.whisperServerPort)
                return try await whisperServer.transcribe(
                    wavURL: wavURL,
                    language: whisperLang,
                    translateToEnglish: translateToEnglish,
                    initialPrompt: dictionaryPrompt
                )
            } catch {
                if settings.offlineFallbackEnabled && !appleFallbackText.isEmpty {
                    NSLog("WiperFlow Local Whisper failed (%@); using Apple Speech fallback", error.localizedDescription)
                    return ASRResult(
                        text: appleFallbackText,
                        engineUsed: "Apple Speech (Fallback)",
                        detectedLanguage: settings.language.appleLocaleID,
                        latencyMs: 0
                    )
                }
                throw error
            }

        case .appleSpeech:
            let start = CFAbsoluteTimeGetCurrent()
            let appleText = await finishLiveTextIfActive()
            let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0

            if !appleText.isEmpty {
                return ASRResult(
                    text: appleText,
                    engineUsed: "Apple Speech (On-Device)",
                    detectedLanguage: settings.language.appleLocaleID,
                    latencyMs: elapsedMs
                )
            }

            if settings.offlineFallbackEnabled, let modelPath {
                try await whisperServer.ensureRunning(modelPath: modelPath, port: settings.whisperServerPort)
                return try await whisperServer.transcribe(
                    wavURL: wavURL,
                    language: whisperLang,
                    translateToEnglish: translateToEnglish,
                    initialPrompt: dictionaryPrompt
                )
            }

            return ASRResult(
                text: "",
                engineUsed: "Apple Speech (On-Device)",
                detectedLanguage: settings.language.appleLocaleID,
                latencyMs: elapsedMs
            )

        case .groq, .openai, .sarvam, .deepgram, .custom:
            let appleFallbackText = await finishLiveTextIfActive()

            do {
                return try await cloudASR.transcribe(
                    provider: settings.asrProvider,
                    wavURL: wavURL,
                    language: settings.language,
                    translateToEnglish: translateToEnglish,
                    settings: settings,
                    initialPrompt: dictionaryPrompt
                )
            } catch {
                guard settings.offlineFallbackEnabled else {
                    throw error
                }
                NSLog("WiperFlow Cloud ASR (%@) failed (%@); attempting offline fallback",
                      settings.asrProvider.shortName,
                      error.localizedDescription)

                if let modelPath {
                    do {
                        try await whisperServer.ensureRunning(modelPath: modelPath, port: settings.whisperServerPort)
                        var fallback = try await whisperServer.transcribe(
                            wavURL: wavURL,
                            language: whisperLang,
                            translateToEnglish: translateToEnglish,
                            initialPrompt: dictionaryPrompt
                        )
                        fallback.engineUsed = "\(fallback.engineUsed) (Offline Fallback)"
                        return fallback
                    } catch {
                        NSLog("WiperFlow Whisper offline fallback failed: %@", error.localizedDescription)
                    }
                }

                if !appleFallbackText.isEmpty {
                    return ASRResult(
                        text: appleFallbackText,
                        engineUsed: "Apple Speech (Offline Fallback)",
                        detectedLanguage: settings.language.appleLocaleID,
                        latencyMs: 0
                    )
                }

                throw error
            }
        }
    }

    // MARK: - Model Downloads

    /// Downloads a GGML model to `~/Library/Application Support/WiperFlow/models/<fileName>` with live progress updates.
    public func downloadModel(
        _ info: LocalModelInfo,
        onProgress: @escaping (Double) -> Void
    ) async throws -> URL {
        guard let urlString = info.downloadURL, let url = URL(string: urlString) else {
            throw ASRRouterError.invalidDownloadURL(info.downloadURL ?? "")
        }

        let modelsDir = WhisperServerManager.modelsDirectories()[0]
        try FileManager.default.createDirectory(at: modelsDir, withIntermediateDirectories: true)
        let destinationURL = modelsDir.appendingPathComponent(info.fileName)

        let taskID = UUID()
        return try await withCheckedThrowingContinuation { continuation in
            let delegate = ModelDownloadDelegate(
                destinationURL: destinationURL,
                expectedBytes: info.sizeBytes,
                onProgress: { progress in
                    DispatchQueue.main.async {
                        onProgress(progress)
                    }
                },
                onComplete: { [weak self] result in
                    self?.lock.lock()
                    self?.activeDownloadDelegates.removeValue(forKey: taskID)
                    self?.lock.unlock()
                    continuation.resume(with: result)
                }
            )

            lock.lock()
            activeDownloadDelegates[taskID] = delegate
            lock.unlock()

            let config = URLSessionConfiguration.default
            config.timeoutIntervalForRequest = 60
            config.timeoutIntervalForResource = 3600
            let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
            delegate.session = session
            let task = session.downloadTask(with: url)
            task.resume()
        }
    }

    // MARK: - Shutdown

    public func shutdown() {
        Task {
            await appleSpeech.cancelLiveSession()
        }
        whisperServer.shutdown()
    }

    // MARK: - Helpers

    private func finishLiveTextIfActive() async -> String {
        guard appleSpeech.isSessionActive else { return "" }
        lock.lock()
        lastLiveStartTime = nil
        lock.unlock()
        return await appleSpeech.finishLiveSession()
    }
}

// MARK: - ModelDownloadDelegate

private final class ModelDownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let destinationURL: URL
    let expectedBytes: Int64
    let onProgress: (Double) -> Void
    let onComplete: (Result<URL, Error>) -> Void

    var session: URLSession?
    private var completed = false
    private var lastProgressEmit: Double = -1
    private let lock = NSLock()

    init(
        destinationURL: URL,
        expectedBytes: Int64,
        onProgress: @escaping (Double) -> Void,
        onComplete: @escaping (Result<URL, Error>) -> Void
    ) {
        self.destinationURL = destinationURL
        self.expectedBytes = expectedBytes
        self.onProgress = onProgress
        self.onComplete = onComplete
        super.init()
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        let denom = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : expectedBytes
        guard denom > 0 else { return }
        let ratio = min(1.0, max(0.0, Double(totalBytesWritten) / Double(denom)))
        lock.lock()
        let shouldEmit = ratio - lastProgressEmit >= 0.005 || ratio >= 1.0
        if shouldEmit {
            lastProgressEmit = ratio
        }
        lock.unlock()
        if shouldEmit {
            onProgress(ratio)
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        if let http = downloadTask.response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            finish(with: .failure(ASRRouterError.downloadFailed("HTTP \(http.statusCode)")))
            return
        }

        do {
            let fm = FileManager.default
            if fm.fileExists(atPath: destinationURL.path) {
                try fm.removeItem(at: destinationURL)
            }
            try fm.moveItem(at: location, to: destinationURL)
            onProgress(1.0)
            finish(with: .success(destinationURL))
        } catch {
            finish(with: .failure(ASRRouterError.downloadFailed(error.localizedDescription)))
        }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        if let error {
            finish(with: .failure(ASRRouterError.downloadFailed(error.localizedDescription)))
        }
    }

    private func finish(with result: Result<URL, Error>) {
        lock.lock()
        guard !completed else {
            lock.unlock()
            return
        }
        completed = true
        let activeSession = session
        session = nil
        lock.unlock()

        activeSession?.finishTasksAndInvalidate()
        onComplete(result)
    }
}
