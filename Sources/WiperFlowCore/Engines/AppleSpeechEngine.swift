import Foundation
import AVFoundation
import Speech

// MARK: - Errors

public enum AppleSpeechError: LocalizedError, Sendable {
    case unsupportedOS
    case unavailable
    case localeNotSupported(String)
    case audioFormatUnavailable
    case assetInstallFailed(String)

    public var errorDescription: String? {
        switch self {
        case .unsupportedOS:
            return "On-device SpeechAnalyzer requires macOS 26.0 or newer."
        case .unavailable:
            return "Apple SpeechTranscriber is not available on this device."
        case .localeNotSupported(let locale):
            return "Locale '\(locale)' is not supported by Apple SpeechTranscriber."
        case .audioFormatUnavailable:
            return "No compatible audio format was reported by SpeechAnalyzer."
        case .assetInstallFailed(let reason):
            return "Failed to install Apple Speech model assets: \(reason)"
        }
    }
}

// MARK: - AppleSpeechEngine (macOS 26+)

#if canImport(FoundationModels)
@available(macOS 26.0, *)
public final class AppleSpeechEngine: @unchecked Sendable {
    private let lock = NSLock()

    private var analyzer: SpeechAnalyzer?
    private var transcriber: SpeechTranscriber?
    private var analyzerFormat: AVAudioFormat?
    private var converter: AVAudioConverter?
    private var converterSourceFormat: AVAudioFormat?

    private var inputContinuation: AsyncStream<AnalyzerInput>.Continuation?
    private var resultTask: Task<Void, Never>?
    private var analyzerTask: Task<Void, Never>?

    private var finalizedText: String = ""
    private var volatileText: String = ""
    private var _isActive: Bool = false

    public var isActive: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _isActive
    }

    public init() {}

    deinit {
        lock.lock()
        let cont = inputContinuation
        let resTask = resultTask
        let anTask = analyzerTask
        inputContinuation = nil
        resultTask = nil
        analyzerTask = nil
        _isActive = false
        lock.unlock()

        cont?.finish()
        resTask?.cancel()
        anTask?.cancel()
    }

    // MARK: - Capabilities & Locale Discovery

    public static var isAvailable: Bool {
        SpeechTranscriber.isAvailable
    }

    public static func supportedLocaleIdentifiers() async -> [String] {
        let locales = await SpeechTranscriber.supportedLocales
        return locales.map(\.identifier).sorted()
    }

    public static func installedLocaleIdentifiers() async -> [String] {
        let locales = await SpeechTranscriber.installedLocales
        return locales.map(\.identifier).sorted()
    }

    // MARK: - Live Session Management

    public func startLiveSession(
        localeID: String,
        onPartial: @escaping (String, Bool) -> Void
    ) async throws {
        await cancelLiveSession()

        guard SpeechTranscriber.isAvailable else {
            throw AppleSpeechError.unavailable
        }

        let requestedLocale = Locale(identifier: localeID.isEmpty ? "en_IN" : localeID)
        let resolvedLocale: Locale
        if let equiv = await SpeechTranscriber.supportedLocale(equivalentTo: requestedLocale) {
            resolvedLocale = equiv
        } else if let enUS = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "en_US")) {
            resolvedLocale = enUS
        } else {
            throw AppleSpeechError.localeNotSupported(localeID)
        }

        let module = SpeechTranscriber(locale: resolvedLocale, preset: .progressiveTranscription)

        // Ensure on-device language assets are downloaded if supported but not yet installed.
        let status = await AssetInventory.status(forModules: [module])
        if status == .supported {
            do {
                if let installRequest = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
                    try await installRequest.downloadAndInstall()
                }
            } catch {
                throw AppleSpeechError.assetInstallFailed(error.localizedDescription)
            }
        } else if status == .unsupported {
            throw AppleSpeechError.localeNotSupported(resolvedLocale.identifier)
        }

        guard let compatibleFormat = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]) else {
            throw AppleSpeechError.audioFormatUnavailable
        }

        let speechAnalyzer = SpeechAnalyzer(modules: [module])
        try await speechAnalyzer.prepareToAnalyze(in: compatibleFormat)

        var continuationRef: AsyncStream<AnalyzerInput>.Continuation?
        let stream = AsyncStream<AnalyzerInput> { continuation in
            continuationRef = continuation
        }

        lock.lock()
        self.analyzer = speechAnalyzer
        self.transcriber = module
        self.analyzerFormat = compatibleFormat
        self.converter = nil
        self.converterSourceFormat = nil
        self.inputContinuation = continuationRef
        self.finalizedText = ""
        self.volatileText = ""
        self._isActive = true
        lock.unlock()

        // Consume progressive transcription results.
        let resultsConsumer = Task { [weak self] in
            do {
                for try await result in module.results {
                    guard let self else { break }
                    let segment = String(result.text.characters)
                    let combined: String
                    self.lock.lock()
                    if result.isFinal {
                        self.finalizedText = Self.joinSegments(self.finalizedText, segment)
                        self.volatileText = ""
                        combined = self.finalizedText
                    } else {
                        self.volatileText = segment
                        combined = Self.joinSegments(self.finalizedText, segment)
                    }
                    self.lock.unlock()

                    if !combined.isEmpty {
                        onPartial(combined, result.isFinal)
                    }
                }
            } catch is CancellationError {
                // Normal session cancellation.
            } catch {
                NSLog("WiperFlow AppleSpeechEngine results stream error: %@", error.localizedDescription)
            }
        }

        // Drive analyzer with live input stream.
        let analysisRunner = Task {
            do {
                try await speechAnalyzer.start(inputSequence: stream)
            } catch is CancellationError {
                // Normal session cancellation.
            } catch {
                NSLog("WiperFlow AppleSpeechEngine analyzer error: %@", error.localizedDescription)
            }
        }

        lock.lock()
        self.resultTask = resultsConsumer
        self.analyzerTask = analysisRunner
        lock.unlock()
    }

    /// Converts `buffer` to `bestAvailableAudioFormat` via `AVAudioConverter` and submits it to `SpeechAnalyzer`.
    public func appendBuffer(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        guard _isActive, let continuation = inputContinuation, let targetFormat = analyzerFormat else {
            lock.unlock()
            return
        }
        var activeConverter = converter
        let sourceFormat = converterSourceFormat
        lock.unlock()

        let readyBuffer: AVAudioPCMBuffer
        if buffer.format == targetFormat {
            readyBuffer = buffer
        } else {
            if activeConverter == nil || sourceFormat != buffer.format {
                guard let created = AVAudioConverter(from: buffer.format, to: targetFormat) else {
                    return
                }
                lock.lock()
                converter = created
                converterSourceFormat = buffer.format
                lock.unlock()
                activeConverter = created
            }

            guard let activeConverter,
                  let converted = Self.convertBuffer(buffer, using: activeConverter, to: targetFormat) else {
                return
            }
            readyBuffer = converted
        }

        continuation.yield(AnalyzerInput(buffer: readyBuffer))
    }

    /// Finalizes the active live session and returns the complete transcript.
    public func finishLiveSession() async -> String {
        lock.lock()
        let activeAnalyzer = analyzer
        let cont = inputContinuation
        let resTask = resultTask
        let anTask = analyzerTask
        inputContinuation = nil
        _isActive = false
        lock.unlock()

        cont?.finish()

        if let activeAnalyzer {
            await withTaskGroup(of: Void.self) { group in
                group.addTask {
                    try? await activeAnalyzer.finalizeAndFinishThroughEndOfInput()
                }
                group.addTask {
                    try? await Task.sleep(for: .milliseconds(600))
                }
                _ = await group.next()
                group.cancelAll()
            }
        }

        // Allow trailing final results to flush cleanly.
        if let resTask {
            await withTaskGroup(of: Void.self) { group in
                group.addTask { await resTask.value }
                group.addTask { try? await Task.sleep(for: .milliseconds(350)) }
                _ = await group.next()
                group.cancelAll()
            }
            resTask.cancel()
        }
        anTask?.cancel()

        lock.lock()
        let full = Self.joinSegments(finalizedText, volatileText)
        self.analyzer = nil
        self.transcriber = nil
        self.analyzerFormat = nil
        self.converter = nil
        self.converterSourceFormat = nil
        self.resultTask = nil
        self.analyzerTask = nil
        self.finalizedText = ""
        self.volatileText = ""
        lock.unlock()

        return full.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Cancels the active live session immediately.
    public func cancelLiveSession() async {
        lock.lock()
        let activeAnalyzer = analyzer
        let cont = inputContinuation
        let resTask = resultTask
        let anTask = analyzerTask
        analyzer = nil
        transcriber = nil
        analyzerFormat = nil
        converter = nil
        converterSourceFormat = nil
        inputContinuation = nil
        resultTask = nil
        analyzerTask = nil
        finalizedText = ""
        volatileText = ""
        _isActive = false
        lock.unlock()

        cont?.finish()
        resTask?.cancel()
        anTask?.cancel()
        if let activeAnalyzer {
            await activeAnalyzer.cancelAndFinishNow()
        }
    }

    // MARK: - Helpers

    private static func convertBuffer(
        _ input: AVAudioPCMBuffer,
        using converter: AVAudioConverter,
        to targetFormat: AVAudioFormat
    ) -> AVAudioPCMBuffer? {
        let ratio = targetFormat.sampleRate / max(1.0, input.format.sampleRate)
        let capacity = AVAudioFrameCount((Double(input.frameLength) * ratio).rounded(.up)) + 32
        guard capacity > 0,
              let output = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) else {
            return nil
        }

        var error: NSError?
        var consumed = false
        let status = converter.convert(to: output, error: &error) { _, outStatus in
            if consumed {
                outStatus.pointee = .noDataNow
                return nil
            }
            consumed = true
            outStatus.pointee = .haveData
            return input
        }

        guard status != .error, error == nil, output.frameLength > 0 else {
            return nil
        }
        return output
    }

    private static func joinSegments(_ base: String, _ next: String) -> String {
        let a = base.trimmingCharacters(in: .whitespacesAndNewlines)
        let b = next.trimmingCharacters(in: .whitespacesAndNewlines)
        if a.isEmpty { return b }
        if b.isEmpty { return a }
        return "\(a) \(b)"
    }
}
#endif

// MARK: - AppleSpeechBridge (macOS 15+ Safe Wrapper)

/// Non-availability-guarded bridge allowing callers on macOS 15+ to interact with `AppleSpeechEngine`
/// cleanly without repeating `#available(macOS 26.0, *)` checks.
public final class AppleSpeechBridge: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: AnyObject?

    public static var isSupported: Bool {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            return AppleSpeechEngine.isAvailable
        }
        #endif
        return false
    }

    public var isSessionActive: Bool {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            return (engineOrNil() as? AppleSpeechEngine)?.isActive ?? false
        }
        #endif
        return false
    }

    public init() {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            self.storage = AppleSpeechEngine()
        }
        #endif
    }

    public func supportedLocaleIdentifiers() async -> [String] {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            return await AppleSpeechEngine.supportedLocaleIdentifiers()
        }
        #endif
        return []
    }

    public func installedLocaleIdentifiers() async -> [String] {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            return await AppleSpeechEngine.installedLocaleIdentifiers()
        }
        #endif
        return []
    }

    public func startLiveSession(
        localeID: String,
        onPartial: @escaping (String, Bool) -> Void
    ) async throws {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            guard let engine = engineOrNil() as? AppleSpeechEngine else {
                throw AppleSpeechError.unavailable
            }
            try await engine.startLiveSession(localeID: localeID, onPartial: onPartial)
            return
        }
        #endif
        throw AppleSpeechError.unsupportedOS
    }

    public func appendBuffer(_ buffer: AVAudioPCMBuffer) {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            (engineOrNil() as? AppleSpeechEngine)?.appendBuffer(buffer)
        }
        #endif
    }

    public func finishLiveSession() async -> String {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            guard let engine = engineOrNil() as? AppleSpeechEngine else { return "" }
            return await engine.finishLiveSession()
        }
        #endif
        return ""
    }

    public func cancelLiveSession() async {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            guard let engine = engineOrNil() as? AppleSpeechEngine else { return }
            await engine.cancelLiveSession()
        }
        #endif
    }

    private func engineOrNil() -> AnyObject? {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
}
