import Foundation

// MARK: - Errors

public enum WhisperServerError: LocalizedError, Sendable {
    case binaryNotFound
    case modelNotFound(String)
    case startupTimeout(port: Int, details: String)
    case launchFailed(String)
    case modelLoadFailed(String)
    case invalidResponse(Int, String)
    case decodingFailed(String)

    public var errorDescription: String? {
        switch self {
        case .binaryNotFound:
            return "whisper-server binary not found at /opt/homebrew/bin/whisper-server."
        case .modelNotFound(let path):
            return "Whisper model file not found at \(path)."
        case .startupTimeout(let port, let details):
            return "whisper-server failed to become healthy on port \(port). \(details)"
        case .launchFailed(let reason):
            return "Failed to launch whisper-server: \(reason)"
        case .modelLoadFailed(let reason):
            return "whisper-server failed to load model: \(reason)"
        case .invalidResponse(let code, let body):
            return "whisper-server returned HTTP \(code): \(body)"
        case .decodingFailed(let reason):
            return "Failed to decode whisper-server response: \(reason)"
        }
    }
}

// MARK: - WhisperServerManager

/// Manages a persistent local `/opt/homebrew/bin/whisper-server` Metal process on `127.0.0.1:<port>`.
/// Discovers installed GGML models in `~/Library/Application Support/WiperFlow/models/`,
/// enables Silero VAD automatically when present, and cleans up its spawned child process on shutdown.
public final class WhisperServerManager: @unchecked Sendable {
    public static let binaryPath = "/opt/homebrew/bin/whisper-server"
    public static let defaultPort = 18421

    public let host = "127.0.0.1"

    private let lock = NSLock()
    private var _port: Int
    private var process: Process?
    private var stderrPipe: Pipe?
    private var stderrTail: String = ""
    private var _currentModelPath: String?
    private var isStarting: Bool = false

    private let session: URLSession

    public var port: Int {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _port
        }
        set {
            lock.lock()
            _port = newValue > 0 ? newValue : Self.defaultPort
            lock.unlock()
        }
    }

    public var currentModelPath: String? {
        lock.lock()
        defer { lock.unlock() }
        return _currentModelPath
    }

    public var isRunningOwnedProcess: Bool {
        lock.lock()
        defer { lock.unlock() }
        return process?.isRunning == true
    }

    public var baseURL: URL {
        URL(string: "http://\(host):\(port)")!
    }

    public init(port: Int = WhisperServerManager.defaultPort) {
        self._port = port > 0 ? port : Self.defaultPort
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 120
        self.session = URLSession(configuration: config)
    }

    deinit {
        shutdown()
    }

    // MARK: - Binary & Model Discovery

    public static func resolvedBinaryPath() -> String? {
        let bundled = Bundle.main.bundleURL
            .appendingPathComponent("Contents/Helpers/whisper/whisper-server").path
        let candidates = [bundled, binaryPath, "/usr/local/bin/whisper-server"]
        return candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) })
    }

    public static func modelsDirectories() -> [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let appSupport = home.appendingPathComponent("Library/Application Support/WiperFlow/models", isDirectory: true)
        return [appSupport]
    }

    public static func installedVADModelPath() -> String? {
        let fm = FileManager.default
        for dir in modelsDirectories() {
            let preferred = dir.appendingPathComponent("ggml-silero-v5.1.2.bin").path
            if fm.fileExists(atPath: preferred) { return preferred }
            if let files = try? fm.contentsOfDirectory(atPath: dir.path) {
                if let match = files.first(where: { $0.lowercased().contains("silero") && $0.hasSuffix(".bin") }) {
                    return dir.appendingPathComponent(match).path
                }
            }
        }
        let bundledResources = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources", isDirectory: true)
        let bundledPreferred = bundledResources.appendingPathComponent("ggml-silero-v5.1.2.bin").path
        if fm.fileExists(atPath: bundledPreferred) { return bundledPreferred }
        if let files = try? fm.contentsOfDirectory(atPath: bundledResources.path),
           let match = files.first(where: { $0.lowercased().contains("silero") && $0.hasSuffix(".bin") }) {
            return bundledResources.appendingPathComponent(match).path
        }
        return nil
    }

    /// Returns downloadable catalog models combined with any installed GGML / VAD models discovered on disk.
    public static func discoverModels() -> [LocalModelInfo] {
        let fm = FileManager.default
        let dirs = modelsDirectories()
        let appSupportDir = dirs[0]

        let catalog: [(id: String, name: String, fileName: String, sizeBytes: Int64, summary: String, url: String, isVAD: Bool)] = [
            (
                id: "apex-hinglish-q5_0",
                name: "Whisper Hinglish Apex (Q5_0 · Recommended)",
                fileName: "ggml-apex-hinglish-q5_0.bin",
                sizeBytes: 574_041_195,
                summary: "Hinglish + EN (Roman script) · ~500ms on Apple Silicon Metal",
                url: "https://huggingface.co/Marquestra/Whisper-Hindi2Hinglish-Apex-GGML/resolve/main/ggml-apex-hinglish-q5_0.bin",
                isVAD: false
            ),
            (
                id: "apex-hinglish-q8_0",
                name: "Whisper Hinglish Apex (Q8_0 · Studio)",
                fileName: "ggml-apex-hinglish-q8_0.bin",
                sizeBytes: 874_188_075,
                summary: "Hinglish + EN (Roman script) · Higher-precision 8-bit weights (optional)",
                url: "https://huggingface.co/Marquestra/Whisper-Hindi2Hinglish-Apex-GGML/resolve/main/ggml-apex-hinglish-q8_0.bin",
                isVAD: false
            ),
            (
                id: "hinglish-swift-q5_1",
                name: "Whisper Hinglish Swift (Q5_1 · Ultra-Fast)",
                fileName: "ggml-hinglish-swift-q5_1.bin",
                sizeBytes: 59_700_000,
                summary: "Hinglish (Roman script) · Lightweight 57 MB (~150ms on Apple Silicon)",
                url: "https://huggingface.co/rohitag13/whisper-hindi2hinglish-swift-GGUF/resolve/main/ggml-hinglish-swift-q5_1.bin",
                isVAD: false
            ),
            (
                id: "small-q5_1",
                name: "Whisper Small (Q5_1 · Fast EN)",
                fileName: "ggml-small-q5_1.bin",
                sizeBytes: 190_085_487,
                summary: "99 languages · Blazing pure EN on Apple Silicon (~170ms)",
                url: "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-small-q5_1.bin",
                isVAD: false
            ),
            (
                id: "small.en-q5_1",
                name: "Whisper Small.en (Q5_1)",
                fileName: "ggml-small.en-q5_1.bin",
                sizeBytes: 190_085_487,
                summary: "English only · Fast quantized model (~350ms)",
                url: "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-small.en-q5_1.bin",
                isVAD: false
            ),
            (
                id: "large-v3-turbo-q5_0",
                name: "Whisper Large-v3-Turbo (Q5_0)",
                fileName: "ggml-large-v3-turbo-q5_0.bin",
                sizeBytes: 574_041_195,
                summary: "99 languages · Best Hindi/Punjabi/Multilingual on Metal",
                url: "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-large-v3-turbo-q5_0.bin",
                isVAD: false
            ),
            (
                id: "medium",
                name: "Whisper Medium",
                fileName: "ggml-medium.bin",
                sizeBytes: 1_533_774_781,
                summary: "99 languages · High accuracy multilingual",
                url: "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-medium.bin",
                isVAD: false
            ),
            (
                id: "small",
                name: "Whisper Small",
                fileName: "ggml-small.bin",
                sizeBytes: 487_601_967,
                summary: "99 languages · Balanced footprint",
                url: "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-small.bin",
                isVAD: false
            ),
            (
                id: "base.en",
                name: "Whisper Base (English)",
                fileName: "ggml-base.en.bin",
                sizeBytes: 147_964_211,
                summary: "English only · Ultra-fast lightweight",
                url: "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-base.en.bin",
                isVAD: false
            ),
            (
                id: "silero-vad-v5.1.2",
                name: "Silero VAD (v5.1.2)",
                fileName: "ggml-silero-v5.1.2.bin",
                sizeBytes: 885_000,
                summary: "Voice Activity Detection filter (recommended)",
                url: "https://huggingface.co/ggml-org/whisper-vad/resolve/main/ggml-silero-v5.1.2.bin",
                isVAD: true
            )
        ]

        var knownFileNames = Set<String>()
        var results: [LocalModelInfo] = []

        for item in catalog {
            knownFileNames.insert(item.fileName)
            var foundPath: String?
            var foundSize = item.sizeBytes
            for dir in dirs {
                let candidate = dir.appendingPathComponent(item.fileName).path
                if fm.fileExists(atPath: candidate) {
                    foundPath = candidate
                    if let attrs = try? fm.attributesOfItem(atPath: candidate),
                       let fileSize = attrs[.size] as? Int64 {
                        foundSize = fileSize
                    }
                    break
                }
            }

            results.append(LocalModelInfo(
                id: item.id,
                name: item.name,
                fileName: item.fileName,
                filePath: foundPath ?? appSupportDir.appendingPathComponent(item.fileName).path,
                sizeBytes: foundSize,
                languageSummary: item.summary,
                downloadURL: item.url,
                isInstalled: foundPath != nil,
                isVAD: item.isVAD
            ))
        }

        // Include any extra installed .bin files (such as Silero VAD or custom Whisper weights).
        for dir in dirs {
            guard let files = try? fm.contentsOfDirectory(atPath: dir.path) else { continue }
            for fileName in files.sorted() where fileName.hasSuffix(".bin") && !knownFileNames.contains(fileName) {
                knownFileNames.insert(fileName)
                let fullPath = dir.appendingPathComponent(fileName).path
                let fileSize = (try? fm.attributesOfItem(atPath: fullPath)[.size] as? Int64) ?? 0
                let isVAD = fileName.lowercased().contains("silero") || fileName.lowercased().contains("vad")
                results.append(LocalModelInfo(
                    id: fileName.replacingOccurrences(of: ".bin", with: ""),
                    name: isVAD ? "Silero VAD (\(fileName))" : fileName,
                    fileName: fileName,
                    filePath: fullPath,
                    sizeBytes: fileSize,
                    languageSummary: isVAD ? "Voice Activity Detection filter" : "Custom local GGML model",
                    downloadURL: nil,
                    isInstalled: true,
                    isVAD: isVAD
                ))
            }
        }

        return results
    }

    public static func resolveDefaultModelPath(preferred: String = "") -> String? {
        let fm = FileManager.default
        if !preferred.isEmpty && fm.fileExists(atPath: preferred) {
            return preferred
        }
        let models = discoverModels().filter { $0.isInstalled && !$0.isVAD }
        if let apex = models.first(where: { $0.id == "apex-hinglish-q5_0" }) {
            return apex.filePath
        }
        if let smallQ5 = models.first(where: { $0.id == "small-q5_1" }) {
            return smallQ5.filePath
        }
        if let swiftH = models.first(where: { $0.id == "hinglish-swift-q5_1" }) {
            return swiftH.filePath
        }
        if let smallEnQ5 = models.first(where: { $0.id == "small.en-q5_1" }) {
            return smallEnQ5.filePath
        }
        if let turbo = models.first(where: { $0.id.contains("large-v3-turbo") }) {
            return turbo.filePath
        }
        return models.first?.filePath
    }

    // MARK: - Health & Lifecycle

    /// Checks `GET http://127.0.0.1:<port>/health`. Returns `true` when HTTP 200 OK is received.
    public func isHealthy() async -> Bool {
        let healthURL = baseURL.appendingPathComponent("health")
        var req = URLRequest(url: healthURL)
        req.httpMethod = "GET"
        req.timeoutInterval = 1.5
        do {
            let (_, resp) = try await session.data(for: req)
            if let http = resp as? HTTPURLResponse {
                return http.statusCode == 200
            }
            return false
        } catch {
            return false
        }
    }

    /// Ensures a healthy `whisper-server` is serving `modelPath` on `port`.
    /// Reuses an already-healthy server on the port, swaps models via `/load` if needed, or launches a new process.
    public func ensureRunning(modelPath: String, port: Int? = nil) async throws {
        if let port, port > 0 {
            let portChanged = self.port != port
            self.port = port
            if portChanged {
                shutdown()
            }
        }

        guard FileManager.default.fileExists(atPath: modelPath) else {
            throw WhisperServerError.modelNotFound(modelPath)
        }

        // Wait briefly if another coroutine is already launching the server.
        let waitDeadline = Date().addingTimeInterval(20)
        while isCurrentlyStarting() && Date() < waitDeadline {
            try await Task.sleep(for: .milliseconds(150))
        }

        if await isHealthy() {
            if let loaded = currentModelPath, loaded == modelPath {
                return
            }
            if isRunningOwnedProcess {
                try await loadModel(modelPath: modelPath)
                return
            }
            // External healthy server on port: attempt /load if model path differs, else assume ready.
            do {
                try await loadModel(modelPath: modelPath)
            } catch {
                lock.lock()
                if _currentModelPath == nil {
                    _currentModelPath = modelPath
                }
                lock.unlock()
            }
            return
        }

        // Atomically claim start ownership to prevent duplicate concurrent child spawns.
        let shouldStart: Bool = {
            lock.lock()
            defer { lock.unlock() }
            if isStarting { return false }
            isStarting = true
            return true
        }()
        guard shouldStart else {
            let deadline = Date().addingTimeInterval(20)
            while isCurrentlyStarting() && Date() < deadline {
                try await Task.sleep(for: .milliseconds(150))
            }
            return
        }

        defer {
            lock.lock()
            isStarting = false
            lock.unlock()
        }
        try await launchProcess(modelPath: modelPath, alreadyClaimedStart: true)
    }

    /// Hot-swaps the loaded model via `POST /load`, falling back to a clean restart if unsupported.
    public func loadModel(modelPath: String) async throws {
        guard FileManager.default.fileExists(atPath: modelPath) else {
            throw WhisperServerError.modelNotFound(modelPath)
        }

        let loadURL = baseURL.appendingPathComponent("load")
        var req = URLRequest(url: loadURL)
        req.httpMethod = "POST"
        req.timeoutInterval = 30

        let boundary = "WiperFlowBoundary-\(UUID().uuidString)"
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        var body = Data()
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"model\"\r\n\r\n".data(using: .utf8)!)
        body.append("\(modelPath)\r\n".data(using: .utf8)!)
        body.append("--\(boundary)--\r\n".data(using: .utf8)!)
        req.httpBody = body

        do {
            let (data, response) = try await session.data(for: req)
            if let http = response as? HTTPURLResponse, http.statusCode == 200 {
                lock.lock()
                _currentModelPath = modelPath
                lock.unlock()
                return
            }
            let message = String(data: data, encoding: .utf8) ?? ""
            NSLog("WiperFlow whisper-server /load returned non-200 (%@); restarting server", message)
        } catch {
            NSLog("WiperFlow whisper-server /load failed (%@); restarting server", error.localizedDescription)
        }

        try await restart(modelPath: modelPath)
    }

    /// Terminates any owned process and starts a fresh `whisper-server` instance with `modelPath`.
    public func restart(modelPath: String, port: Int? = nil) async throws {
        if let port, port > 0 {
            self.port = port
        }
        shutdown()
        try await Task.sleep(for: .milliseconds(200))
        try await launchProcess(modelPath: modelPath)
    }

    private func launchProcess(modelPath: String, alreadyClaimedStart: Bool = false) async throws {
        guard let binary = Self.resolvedBinaryPath() else {
            throw WhisperServerError.binaryNotFound
        }
        guard FileManager.default.fileExists(atPath: modelPath) else {
            throw WhisperServerError.modelNotFound(modelPath)
        }

        lock.lock()
        if !alreadyClaimedStart {
            isStarting = true
        }
        stderrTail = ""
        let targetPort = _port
        lock.unlock()

        defer {
            if !alreadyClaimedStart {
                lock.lock()
                isStarting = false
                lock.unlock()
            }
        }

        var args: [String] = [
            "-m", modelPath,
            "--host", host,
            "--port", "\(targetPort)",
            "--inference-path", "/inference",
            "-fa",
            "-sns",
            "-nf",
            "-ac", "640",
            "-bo", "2",
            "-bs", "2",
            "-nt",
            "-t", "8"
        ]

        if let vadPath = Self.installedVADModelPath() {
            args.append(contentsOf: ["--vad", "-vm", vadPath, "-vt", "0.30", "-vspd", "150", "-vsd", "500", "-vp", "180"])
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: binary)
        proc.arguments = args
        if binary.contains(".app/Contents/Helpers/whisper/") {
            var env = ProcessInfo.processInfo.environment
            env["GGML_BACKEND_DIR"] = URL(fileURLWithPath: binary).deletingLastPathComponent().path
            proc.environment = env
        }
        proc.standardOutput = FileHandle.nullDevice

        let errPipe = Pipe()
        proc.standardError = errPipe
        errPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty, let text = String(data: chunk, encoding: .utf8), let self else { return }
            self.lock.lock()
            self.stderrTail = String((self.stderrTail + text).suffix(1200))
            self.lock.unlock()
        }

        proc.terminationHandler = { [weak self] terminated in
            errPipe.fileHandleForReading.readabilityHandler = nil
            guard let self else { return }
            self.lock.lock()
            if self.process === terminated {
                self.process = nil
                self.stderrPipe = nil
                self._currentModelPath = nil
            }
            self.lock.unlock()
        }

        do {
            try proc.run()
        } catch {
            errPipe.fileHandleForReading.readabilityHandler = nil
            throw WhisperServerError.launchFailed(error.localizedDescription)
        }

        lock.lock()
        self.process = proc
        self.stderrPipe = errPipe
        self._currentModelPath = modelPath
        lock.unlock()

        // Poll /health until HTTP 200 OK (up to 30 seconds for Metal shader compilation / model load).
        let deadline = Date().addingTimeInterval(30)
        while Date() < deadline {
            if Task.isCancelled {
                shutdown()
                throw CancellationError()
            }
            if !proc.isRunning {
                let details = currentStderrTail()
                throw WhisperServerError.startupTimeout(port: targetPort, details: "Process exited early. \(details)")
            }
            if await isHealthy() {
                return
            }
            do {
                try await Task.sleep(for: .milliseconds(150))
            } catch {
                shutdown()
                throw error
            }
        }

        let details = currentStderrTail()
        shutdown()
        throw WhisperServerError.startupTimeout(port: targetPort, details: details)
    }

    // MARK: - Inference

    /// Max duration (in seconds) sent to `-ac 640` (12.8s encoder window) in a single call.
    /// Longer recordings are safely split at natural quiet pauses into `<= 10.5s` segments.
    public static let safeSingleChunkMaxSec: Double = 11.2

    /// Transcribes a WAV file using `POST /inference` (multipart/form-data) on the local whisper-server.
    /// Automatically chunks recordings longer than `11.2s` so `-ac 640` never truncates or repeats long clips.
    public func transcribe(
        wavURL: URL,
        language: String = "auto",
        translateToEnglish: Bool = false,
        initialPrompt: String? = nil
    ) async throws -> ASRResult {
        if let decoded = AudioCaptureEngine.readWAVSamples(from: wavURL) {
            let maxSingleSamples = Int(Self.safeSingleChunkMaxSec * Double(decoded.sampleRate))
            if decoded.samples.count > maxSingleSamples {
                return try await transcribeChunked(
                    samples: decoded.samples,
                    sampleRate: decoded.sampleRate,
                    language: language,
                    translateToEnglish: translateToEnglish,
                    initialPrompt: initialPrompt
                )
            }
        }
        return try await transcribeSingleWAV(
            wavURL: wavURL,
            language: language,
            translateToEnglish: translateToEnglish,
            initialPrompt: initialPrompt
        )
    }

    private func transcribeChunked(
        samples: [Float],
        sampleRate: Int,
        language: String,
        translateToEnglish: Bool,
        initialPrompt: String?
    ) async throws -> ASRResult {
        let totalStart = CFAbsoluteTimeGetCurrent()
        let basePrompt = initialPrompt?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let minChunk = Int(6.5 * Double(sampleRate))
        let hardMax = Int(10.5 * Double(sampleRate))
        let maxSingle = Int(Self.safeSingleChunkMaxSec * Double(sampleRate))

        var cursor = 0
        var texts: [String] = []
        var detectedLang = language.isEmpty ? "auto" : language
        var engineLabel = engineDisplayLabel()

        while cursor < samples.count {
            let remaining = samples.count - cursor
            let splitCount: Int
            if remaining <= maxSingle {
                splitCount = remaining
            } else {
                let windowEnd = min(samples.count, cursor + hardMax)
                let slice = Array(samples[cursor..<windowEnd])
                splitCount = AudioCaptureEngine.findQuietSplitOffset(
                    in: slice,
                    minChunkSamples: minChunk,
                    hardMaxSamples: hardMax,
                    sampleRate: sampleRate
                ) ?? min(remaining, hardMax)
            }

            let chunkSamples = Array(samples[cursor..<(cursor + splitCount)])
            cursor += max(1, splitCount)
            guard AudioCaptureEngine.hasVoiceActivity(in: chunkSamples, sampleRate: sampleRate) else {
                continue
            }

            let tmpURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("wiperflow-acchunk-\(UUID().uuidString).wav")
            defer { try? FileManager.default.removeItem(at: tmpURL) }
            try AudioCaptureEngine.writeWAVFile(samples: chunkSamples, sampleRate: sampleRate, to: tmpURL)

            let lastTail = texts.last.map { String($0.suffix(80)) } ?? ""
            let mergedPrompt: String? = {
                if basePrompt.isEmpty && lastTail.isEmpty { return nil }
                if lastTail.isEmpty { return basePrompt }
                if basePrompt.isEmpty { return lastTail }
                return String("\(basePrompt) \(lastTail)".suffix(195))
            }()

            let res = try await transcribeSingleWAV(
                wavURL: tmpURL,
                language: language,
                translateToEnglish: translateToEnglish,
                initialPrompt: mergedPrompt
            )
            let piece = res.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !piece.isEmpty {
                texts.append(piece)
            }
            detectedLang = res.detectedLanguage
            engineLabel = res.engineUsed
        }

        let elapsedMs = (CFAbsoluteTimeGetCurrent() - totalStart) * 1000.0
        return ASRResult(
            text: texts.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines),
            engineUsed: engineLabel,
            detectedLanguage: detectedLang,
            latencyMs: elapsedMs
        )
    }

    private func transcribeSingleWAV(
        wavURL: URL,
        language: String = "auto",
        translateToEnglish: Bool = false,
        initialPrompt: String? = nil
    ) async throws -> ASRResult {
        let start = CFAbsoluteTimeGetCurrent()
        let audioData = try Data(contentsOf: wavURL)
        let boundary = "WiperFlowWhisper-\(UUID().uuidString)"
        let inferenceURL = baseURL.appendingPathComponent("inference")

        var req = URLRequest(url: inferenceURL)
        req.httpMethod = "POST"
        req.timeoutInterval = 90
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

        var body = Data()
        func addField(_ name: String, _ value: String) {
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".data(using: .utf8)!)
            body.append("\(value)\r\n".data(using: .utf8)!)
        }

        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"file\"; filename=\"audio.wav\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: audio/wav\r\n\r\n".data(using: .utf8)!)
        body.append(audioData)
        body.append("\r\n".data(using: .utf8)!)

        addField("temperature", "0.0")
        addField("response_format", "json")

        let lang = language.trimmingCharacters(in: .whitespacesAndNewlines)
        addField("language", lang.isEmpty ? "auto" : lang)

        if translateToEnglish {
            addField("translate", "true")
        }

        if let prompt = initialPrompt?.trimmingCharacters(in: .whitespacesAndNewlines), !prompt.isEmpty {
            addField("prompt", prompt)
        }

        body.append("--\(boundary)--\r\n".data(using: .utf8)!)
        req.httpBody = body

        let (data, response) = try await session.data(for: req)
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard statusCode == 200 else {
            let errBody = String(data: data, encoding: .utf8) ?? ""
            throw WhisperServerError.invalidResponse(statusCode, errBody)
        }

        struct WhisperJSONResponse: Decodable {
            let text: String?
            let language: String?
        }

        let decoded: WhisperJSONResponse
        do {
            decoded = try JSONDecoder().decode(WhisperJSONResponse.self, from: data)
        } catch {
            // Fall back to plain string if server returned non-JSON text.
            let raw = String(data: data, encoding: .utf8) ?? ""
            throw WhisperServerError.decodingFailed(raw.isEmpty ? error.localizedDescription : raw)
        }

        let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
        let cleaned = (decoded.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let detected = decoded.language ?? (lang.isEmpty ? "auto" : lang)

        return ASRResult(
            text: cleaned,
            engineUsed: engineDisplayLabel(),
            detectedLanguage: detected,
            latencyMs: elapsedMs
        )
    }

    // MARK: - Shutdown

    /// Cleanly terminates the spawned `whisper-server` process so no orphaned processes remain.
    public func shutdown() {
        lock.lock()
        let proc = process
        let pipe = stderrPipe
        process = nil
        stderrPipe = nil
        _currentModelPath = nil
        lock.unlock()

        pipe?.fileHandleForReading.readabilityHandler = nil

        guard let proc, proc.isRunning else { return }
        let pid = proc.processIdentifier
        proc.terminate()

        if Thread.isMainThread {
            // Avoid blocking the UI thread for up to 2s during quit/restart.
            DispatchQueue.global(qos: .utility).async {
                let deadline = Date().addingTimeInterval(1.5)
                while proc.isRunning && Date() < deadline {
                    Thread.sleep(forTimeInterval: 0.05)
                }
                if proc.isRunning {
                    kill(pid, SIGKILL)
                }
            }
        } else {
            let waitDeadline = Date().addingTimeInterval(2.0)
            while proc.isRunning && Date() < waitDeadline {
                Thread.sleep(forTimeInterval: 0.05)
            }
            if proc.isRunning {
                kill(pid, SIGKILL)
            }
        }
    }

    // MARK: - Helpers

    private func isCurrentlyStarting() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return isStarting
    }

    private func currentStderrTail() -> String {
        lock.lock()
        defer { lock.unlock() }
        return stderrTail.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func engineDisplayLabel() -> String {
        let modelName = URL(fileURLWithPath: currentModelPath ?? "").lastPathComponent.lowercased()
        if modelName.contains("apex-hinglish") && modelName.contains("q8") {
            return "Whisper Hinglish Apex Q8 (Metal)"
        } else if modelName.contains("apex-hinglish") {
            return "Whisper Hinglish Apex (Metal)"
        } else if modelName.contains("hinglish-swift") {
            return "Whisper Hinglish Swift (Metal)"
        } else if modelName.contains("large-v3-turbo") {
            return "Whisper Large-v3-Turbo (Metal)"
        } else if modelName.contains("medium") {
            return "Whisper Medium (Metal)"
        } else if modelName.contains("small.en-q5") {
            return "Whisper Small.en Q5 (Metal)"
        } else if modelName.contains("small-q5") {
            return "Whisper Small Q5 (Metal)"
        } else if modelName.contains("small") {
            return "Whisper Small (Metal)"
        } else if modelName.contains("base.en") {
            return "Whisper Base.en (Metal)"
        } else if !modelName.isEmpty {
            return "Whisper (\(modelName))"
        }
        return "Whisper Local (Metal)"
    }
}
