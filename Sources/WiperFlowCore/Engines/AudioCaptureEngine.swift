import Foundation
import AVFoundation
import CoreAudio
import AudioToolbox
import CoreMedia
import ScreenCaptureKit

// MARK: - Errors

public enum AudioCaptureError: LocalizedError, Sendable {
    case invalidInputFormat
    case converterCreationFailed
    case deviceNotFound(String)
    case deviceSelectionFailed(OSStatus)
    case engineStartFailed(String)
    case wavWriteFailed(String)
    case systemAudioUnavailable(String)

    public var errorDescription: String? {
        switch self {
        case .invalidInputFormat:
            return "The selected microphone returned an invalid audio format."
        case .converterCreationFailed:
            return "Unable to initialize the 16 kHz mono audio converter."
        case .deviceNotFound(let uid):
            return "Preferred microphone (\(uid)) could not be found."
        case .deviceSelectionFailed(let status):
            return "Failed to select the requested microphone (OSStatus \(status))."
        case .engineStartFailed(let reason):
            return "Audio capture engine failed to start: \(reason)"
        case .wavWriteFailed(let reason):
            return "Failed to write captured WAV audio: \(reason)"
        case .systemAudioUnavailable(let reason):
            return "System audio capture unavailable: \(reason)"
        }
    }
}

// MARK: - AudioCaptureEngine

/// Captures microphone audio via `AVAudioEngine`, maintains a 250 ms circular pre-roll ring buffer
/// so the first syllable is never clipped when the hotkey is pressed, streams raw `AVAudioPCMBuffer`
/// chunks for live transcription, emits 24-band smoothed amplitude levels, and writes 16 kHz mono
/// 16-bit PCM WAV files for Whisper and cloud ASR engines.
public final class AudioCaptureEngine: @unchecked Sendable {
    public static let targetSampleRate: Double = 16_000.0
    public static let preRollDurationSec: Double = 0.25
    public static let levelBandCount: Int = 24

    public var onLevelsUpdate: (([Float]) -> Void)?
    public var onAudioBuffer: ((AVAudioPCMBuffer) -> Void)?

    private let stateLock = NSLock()
    private let preRollCapacity: Int

    private var engine: AVAudioEngine?
    private var converter: AVAudioConverter?
    private var converterSourceFormat: AVAudioFormat?
    private var configObserver: NSObjectProtocol?
    private let targetFormat: AVAudioFormat

    private var preRollRing: [Float]
    private var preRollWriteIndex: Int = 0
    private var preRollCount: Int = 0

    private var capturedSamples: [Float] = []
    private var smoothedLevels: [Float] = Array(repeating: 0, count: levelBandCount)
    private var recordingStartDate: Date?
    private var activeMicUID: String = ""

    private var _isRecording: Bool = false
    private var _isPreRollActive: Bool = false

    public var isRecording: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _isRecording
    }

    public var isPreRollActive: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _isPreRollActive
    }

    public init() {
        self.preRollCapacity = Int(Self.targetSampleRate * Self.preRollDurationSec)
        self.preRollRing = Array(repeating: 0, count: self.preRollCapacity)
        self.targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: Self.targetSampleRate,
            channels: 1,
            interleaved: false
        )!
    }

    deinit {
        teardownEngine()
    }

    // MARK: - Microphone Enumeration & Selection

    /// Returns all available audio input devices on macOS as `(uid, name)` tuples.
    public static func availableMicrophones() -> [(uid: String, name: String)] {
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(
            AudioObjectID(kAudioObjectSystemObject),
            &propertyAddress,
            0,
            nil,
            &dataSize
        ) == noErr else {
            return []
        }

        let deviceCount = Int(dataSize) / MemoryLayout<AudioDeviceID>.size
        guard deviceCount > 0 else { return [] }

        var deviceIDs = [AudioDeviceID](repeating: 0, count: deviceCount)
        guard AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &propertyAddress,
            0,
            nil,
            &dataSize,
            &deviceIDs
        ) == noErr else {
            return []
        }

        var results: [(uid: String, name: String)] = []
        for id in deviceIDs where hasInputChannels(deviceID: id) {
            if let uid = stringProperty(deviceID: id, selector: kAudioDevicePropertyDeviceUID),
               let name = stringProperty(deviceID: id, selector: kAudioObjectPropertyName) {
                results.append((uid: uid, name: name))
            }
        }
        return results
    }

    private static func hasInputChannels(deviceID: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioObjectPropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &size) == noErr,
              size > 0 else {
            return false
        }

        let rawPtr = UnsafeMutableRawPointer.allocate(
            byteCount: Int(size),
            alignment: MemoryLayout<AudioBufferList>.alignment
        )
        defer { rawPtr.deallocate() }

        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, rawPtr) == noErr else {
            return false
        }

        let bufferListPtr = UnsafeMutableAudioBufferListPointer(rawPtr.assumingMemoryBound(to: AudioBufferList.self))
        let channels = bufferListPtr.reduce(0) { $0 + Int($1.mNumberChannels) }
        return channels > 0
    }

    private static func stringProperty(deviceID: AudioDeviceID, selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var value: Unmanaged<CFString>?
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &value)
        guard status == noErr, let cfString = value?.takeUnretainedValue() else {
            return nil
        }
        return cfString as String
    }

    private static func deviceID(forUID uid: String) -> AudioDeviceID? {
        guard !uid.isEmpty else { return nil }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &dataSize
        ) == noErr else {
            return nil
        }

        let count = Int(dataSize) / MemoryLayout<AudioDeviceID>.size
        var devices = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &dataSize,
            &devices
        ) == noErr else {
            return nil
        }

        for id in devices where hasInputChannels(deviceID: id) {
            if stringProperty(deviceID: id, selector: kAudioDevicePropertyDeviceUID) == uid {
                return id
            }
        }
        return nil
    }

    // MARK: - Engine Lifecycle & Pre-Roll

    /// Starts the `AVAudioEngine` tap and populates the 250 ms circular pre-roll ring buffer.
    public func startPreRoll(preferredMicUID: String = "") throws {
        stateLock.lock()
        let alreadyRunning = _isPreRollActive && engine?.isRunning == true && activeMicUID == preferredMicUID
        stateLock.unlock()

        if alreadyRunning { return }

        teardownEngine()

        let newEngine = AVAudioEngine()
        let inputNode = newEngine.inputNode

        var resolvedMicUID = preferredMicUID
        if !preferredMicUID.isEmpty {
            if let targetID = Self.deviceID(forUID: preferredMicUID),
               let audioUnit = inputNode.audioUnit {
                var mutableID = targetID
                let status = AudioUnitSetProperty(
                    audioUnit,
                    kAudioOutputUnitProperty_CurrentDevice,
                    kAudioUnitScope_Global,
                    0,
                    &mutableID,
                    UInt32(MemoryLayout<AudioDeviceID>.size)
                )
                if status != noErr {
                    NSLog("WiperFlow AudioCaptureEngine failed to select mic %@ (status %d); falling back to default input.", preferredMicUID, status)
                    resolvedMicUID = ""
                }
            } else {
                NSLog("WiperFlow AudioCaptureEngine preferred mic %@ disconnected; falling back to default input.", preferredMicUID)
                resolvedMicUID = ""
            }
        }

        let inputFormat = inputNode.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
            throw AudioCaptureError.invalidInputFormat
        }

        guard let newConverter = AVAudioConverter(from: inputFormat, to: targetFormat) else {
            throw AudioCaptureError.converterCreationFailed
        }

        stateLock.lock()
        self.converter = newConverter
        self.converterSourceFormat = inputFormat
        self.activeMicUID = resolvedMicUID
        self.preRollWriteIndex = 0
        self.preRollCount = 0
        stateLock.unlock()

        let observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: newEngine,
            queue: nil
        ) { [weak self] _ in
            guard let self else { return }
            self.stateLock.lock()
            let recording = self._isRecording
            self.stateLock.unlock()
            guard !recording else {
                NSLog("WiperFlow AudioCaptureEngine configuration change ignored during active recording.")
                return
            }
            NSLog("WiperFlow AudioCaptureEngine detected idle audio configuration change; resetting engine cleanly.")
            self.teardownEngine()
        }
        stateLock.lock()
        self.configObserver = observer
        stateLock.unlock()

        inputNode.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { [weak self] buffer, _ in
            self?.handleIncomingBuffer(buffer)
        }

        newEngine.prepare()
        do {
            try newEngine.start()
        } catch {
            inputNode.removeTap(onBus: 0)
            throw AudioCaptureError.engineStartFailed(error.localizedDescription)
        }

        stateLock.lock()
        self.engine = newEngine
        self._isPreRollActive = true
        stateLock.unlock()
    }

    /// Stops pre-roll capture if not actively recording.
    public func stopPreRoll() {
        stateLock.lock()
        let recording = _isRecording
        stateLock.unlock()
        guard !recording else { return }
        teardownEngine()
    }

    private func teardownEngine() {
        stateLock.lock()
        let activeEngine = engine
        let observer = configObserver
        engine = nil
        configObserver = nil
        converter = nil
        converterSourceFormat = nil
        _isPreRollActive = false
        stateLock.unlock()

        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
        if let activeEngine {
            activeEngine.inputNode.removeTap(onBus: 0)
            if activeEngine.isRunning {
                activeEngine.stop()
            }
        }
    }

    // MARK: - Recording Control

    /// Begins recording, prepending the buffered 250 ms pre-roll ring so the first syllable is preserved.
    public func startRecording(preferredMicUID: String = "") throws {
        stateLock.lock()
        let needsEngine = !_isPreRollActive || engine?.isRunning != true || activeMicUID != preferredMicUID
        stateLock.unlock()

        if needsEngine {
            try startPreRoll(preferredMicUID: preferredMicUID)
        }

        stateLock.lock()
        let preRoll = drainPreRollLocked()
        capturedSamples = preRoll
        smoothedLevels = Array(repeating: 0, count: Self.levelBandCount)
        recordingStartDate = Date()
        _isRecording = true
        stateLock.unlock()
    }

    /// Stops recording, writes captured audio to a 16 kHz mono 16-bit PCM WAV file, and returns metadata.
    public func stopRecording(
        saveToFile destinationURL: URL? = nil,
        keepPreRollRunning: Bool = false
    ) throws -> (wavURL: URL, durationSec: Double, samples: [Float]) {
        stateLock.lock()
        let samples = capturedSamples
        capturedSamples.removeAll(keepingCapacity: true)
        _isRecording = false
        recordingStartDate = nil
        smoothedLevels = Array(repeating: 0, count: Self.levelBandCount)
        let levelCallback = onLevelsUpdate
        stateLock.unlock()

        if !keepPreRollRunning {
            teardownEngine()
        }

        if let levelCallback {
            let zeros = Array(repeating: Float(0), count: Self.levelBandCount)
            DispatchQueue.main.async {
                levelCallback(zeros)
            }
        }

        let durationSec = Double(samples.count) / Self.targetSampleRate
        let normalizedSamples = Self.normalizeSpeechSamples(samples)
        let wavURL = destinationURL ?? FileManager.default.temporaryDirectory
            .appendingPathComponent("wiperflow-\(UUID().uuidString).wav")

        try Self.writeWAVFile(samples: normalizedSamples, sampleRate: Int(Self.targetSampleRate), to: wavURL)
        return (wavURL: wavURL, durationSec: durationSec, samples: normalizedSamples)
    }

    /// Cancels the active recording without writing a WAV file.
    public func cancelRecording(keepPreRollRunning: Bool = false) {
        stateLock.lock()
        capturedSamples.removeAll(keepingCapacity: false)
        _isRecording = false
        recordingStartDate = nil
        smoothedLevels = Array(repeating: 0, count: Self.levelBandCount)
        let levelCallback = onLevelsUpdate
        stateLock.unlock()

        if !keepPreRollRunning {
            teardownEngine()
        }

        if let levelCallback {
            let zeros = Array(repeating: Float(0), count: Self.levelBandCount)
            DispatchQueue.main.async {
                levelCallback(zeros)
            }
        }
    }

    public func currentElapsedSeconds() -> Double {
        stateLock.lock()
        defer { stateLock.unlock() }
        guard _isRecording, let start = recordingStartDate else { return 0 }
        return Date().timeIntervalSince(start)
    }

    /// Returns a non-destructive copy of captured 16 kHz mono samples starting at `sampleOffset`
    /// while recording continues, keeping the full lossless recording intact for final backup.
    public func snapshotSamples(from sampleOffset: Int) -> (samples: [Float], totalCount: Int) {
        stateLock.lock()
        defer { stateLock.unlock() }
        let total = capturedSamples.count
        let clamped = max(0, min(sampleOffset, total))
        guard _isRecording, clamped < total else {
            return ([], total)
        }
        return (Array(capturedSamples[clamped..<total]), total)
    }

    /// Finds a natural quiet pause offset to split long recordings for safe `-ac 640` chunking & streaming.
    /// Returns `nil` when shorter than `minChunkSamples` (zero overhead on short dictations).
    public static func findQuietSplitOffset(
        in samples: [Float],
        minChunkSamples: Int = 104_000,
        hardMaxSamples: Int = 168_000,
        sampleRate: Int = 16_000
    ) -> Int? {
        let count = samples.count
        guard count >= minChunkSamples else { return nil }

        // 1. Scan backwards across the trailing 2.5s in 0.35s windows for a natural quiet pause (RMS < 0.014).
        let pauseWin = max(1, Int(Double(sampleRate) * 0.35))
        let searchSpan = min(count - minChunkSamples / 2, Int(Double(sampleRate) * 2.5))
        let searchStart = max(0, count - searchSpan)
        if count - pauseWin >= searchStart {
            var pos = count - pauseWin
            while pos >= searchStart {
                var sumSq: Double = 0
                for i in pos..<(pos + pauseWin) {
                    let s = Double(samples[i])
                    sumSq += s * s
                }
                let rms = sqrt(sumSq / Double(pauseWin))
                if rms < 0.014 {
                    return pos + (pauseWin / 2)
                }
                pos -= pauseWin / 2
            }
        }

        // 2. If user talks non-stop past hardMaxSamples (10.5s), split at the quietest 0.25s dip in the trailing 2.5s.
        if count >= hardMaxSamples {
            let dipWin = max(1, Int(Double(sampleRate) * 0.25))
            let dipStart = max(0, count - Int(Double(sampleRate) * 2.5))
            var bestOffset = count - (dipWin / 2)
            var bestRMS = Double.greatestFiniteMagnitude
            var pos = dipStart
            while pos + dipWin <= count {
                var sumSq: Double = 0
                for i in pos..<(pos + dipWin) {
                    let s = Double(samples[i])
                    sumSq += s * s
                }
                let rms = sqrt(sumSq / Double(dipWin))
                if rms < bestRMS {
                    bestRMS = rms
                    bestOffset = pos + (dipWin / 2)
                }
                pos += dipWin / 2
            }
            return bestOffset
        }

        return nil
    }

    /// Fast 0ms local energy gate that rejects pure silence or low room hiss before invoking ASR.
    public static func hasVoiceActivity(in samples: [Float], sampleRate: Int = 16_000) -> Bool {
        guard !samples.isEmpty else { return false }
        var peak: Float = 0
        for s in samples {
            let a = abs(s)
            if a > peak { peak = a }
        }
        guard peak >= 0.008 else { return false }

        let frameLen = max(1, sampleRate / 50) // 20ms frames
        let frameCount = samples.count / frameLen
        guard frameCount > 0 else { return peak >= 0.015 }

        var activeFrames = 0
        for f in 0..<frameCount {
            let start = f * frameLen
            var sumSq: Double = 0
            for i in start..<(start + frameLen) {
                let s = Double(samples[i])
                sumSq += s * s
            }
            let rms = sqrt(sumSq / Double(frameLen))
            if rms > 0.006 {
                activeFrames += 1
            }
        }
        return Double(activeFrames) / Double(frameCount) >= 0.02
    }

    /// Decodes a 16-bit PCM RIFF/WAVE file into Float32 mono samples (`-1.0...1.0`) and its sample rate.
    public static func readWAVSamples(from url: URL) -> (samples: [Float], sampleRate: Int)? {
        guard let data = try? Data(contentsOf: url), data.count >= 44 else { return nil }
        let bytes = [UInt8](data)
        guard String(bytes: bytes[0..<4], encoding: .ascii) == "RIFF",
              String(bytes: bytes[8..<12], encoding: .ascii) == "WAVE" else {
            return nil
        }

        func readU16(_ offset: Int) -> UInt16 {
            UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
        }
        func readU32(_ offset: Int) -> UInt32 {
            UInt32(bytes[offset])
                | (UInt32(bytes[offset + 1]) << 8)
                | (UInt32(bytes[offset + 2]) << 16)
                | (UInt32(bytes[offset + 3]) << 24)
        }

        var sampleRate = 16_000
        var channels = 1
        var bitsPerSample = 16
        var audioFormat: UInt16 = 1
        var dataOffset = 0
        var dataSize = 0

        var cursor = 12
        while cursor + 8 <= bytes.count {
            let chunkID = String(bytes: bytes[cursor..<(cursor + 4)], encoding: .ascii) ?? ""
            let chunkSize = Int(readU32(cursor + 4))
            let payloadStart = cursor + 8
            if payloadStart + chunkSize > bytes.count && chunkID != "data" {
                break
            }
            if chunkID == "fmt " && chunkSize >= 16 {
                audioFormat = readU16(payloadStart)
                channels = max(1, Int(readU16(payloadStart + 2)))
                sampleRate = max(1, Int(readU32(payloadStart + 4)))
                bitsPerSample = Int(readU16(payloadStart + 14))
            } else if chunkID == "data" {
                dataOffset = payloadStart
                dataSize = min(chunkSize, bytes.count - payloadStart)
                break
            }
            cursor = payloadStart + chunkSize + (chunkSize % 2)
        }

        guard audioFormat == 1, bitsPerSample == 16, dataOffset > 0, dataSize >= 2 * channels else {
            return nil
        }

        let frameCount = dataSize / (2 * channels)
        var samples = [Float](repeating: 0, count: frameCount)
        for i in 0..<frameCount {
            var acc: Float = 0
            for ch in 0..<channels {
                let off = dataOffset + (i * channels + ch) * 2
                let raw = Int16(bitPattern: readU16(off))
                acc += Float(raw) / 32768.0
            }
            samples[i] = acc / Float(channels)
        }
        return (samples: samples, sampleRate: sampleRate)
    }

    // MARK: - Buffer Processing

    private func handleIncomingBuffer(_ buffer: AVAudioPCMBuffer) {
        stateLock.lock()
        let recording = _isRecording
        let rawCallback = onAudioBuffer
        let levelCallback = onLevelsUpdate
        var activeConverter = converter
        let sourceFormat = converterSourceFormat
        stateLock.unlock()

        if activeConverter == nil || sourceFormat != buffer.format {
            if let recreated = AVAudioConverter(from: buffer.format, to: targetFormat) {
                stateLock.lock()
                converter = recreated
                converterSourceFormat = buffer.format
                stateLock.unlock()
                activeConverter = recreated
            }
        }

        guard let activeConverter,
              let monoSamples = Self.convertToMono16k(buffer: buffer, converter: activeConverter, targetFormat: targetFormat),
              !monoSamples.isEmpty else {
            return
        }

        var updatedLevels: [Float]?

        stateLock.lock()
        if _isRecording {
            capturedSamples.append(contentsOf: monoSamples)
            updatedLevels = Self.compute24BandLevels(from: monoSamples, previous: smoothedLevels)
            if let levels = updatedLevels {
                smoothedLevels = levels
            }
        } else {
            appendPreRollLocked(monoSamples)
        }
        stateLock.unlock()

        if recording, let rawCallback, let copy = Self.copyPCMBuffer(buffer) {
            rawCallback(copy)
        }

        if let updatedLevels, let levelCallback {
            DispatchQueue.main.async {
                levelCallback(updatedLevels)
            }
        }
    }

    private func appendPreRollLocked(_ samples: [Float]) {
        guard preRollCapacity > 0 else { return }
        if samples.count >= preRollCapacity {
            let tail = samples.suffix(preRollCapacity)
            for (offset, sample) in tail.enumerated() {
                preRollRing[offset] = sample
            }
            preRollWriteIndex = 0
            preRollCount = preRollCapacity
            return
        }

        for sample in samples {
            preRollRing[preRollWriteIndex] = sample
            preRollWriteIndex = (preRollWriteIndex + 1) % preRollCapacity
            if preRollCount < preRollCapacity {
                preRollCount += 1
            }
        }
    }

    private func drainPreRollLocked() -> [Float] {
        guard preRollCount > 0 else { return [] }
        var out: [Float] = []
        out.reserveCapacity(preRollCount)
        let startIndex = (preRollWriteIndex - preRollCount + preRollCapacity) % preRollCapacity
        for i in 0..<preRollCount {
            out.append(preRollRing[(startIndex + i) % preRollCapacity])
        }
        preRollWriteIndex = 0
        preRollCount = 0
        return out
    }

    private static func convertToMono16k(
        buffer: AVAudioPCMBuffer,
        converter: AVAudioConverter,
        targetFormat: AVAudioFormat
    ) -> [Float]? {
        guard buffer.format.sampleRate > 0, targetFormat.sampleRate > 0, buffer.frameLength > 0 else {
            return nil
        }
        let ratio = targetFormat.sampleRate / buffer.format.sampleRate
        let outCapacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 32
        guard outCapacity > 0,
              let converted = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outCapacity) else {
            return nil
        }

        var error: NSError?
        var providedInput = false
        let status = converter.convert(to: converted, error: &error) { _, outStatus in
            if providedInput {
                outStatus.pointee = .noDataNow
                return nil
            }
            providedInput = true
            outStatus.pointee = .haveData
            return buffer
        }

        if status == .error || error != nil || converted.frameLength == 0 {
            return nil
        }

        guard let channelData = converted.floatChannelData?[0] else { return nil }
        return Array(UnsafeBufferPointer(start: channelData, count: Int(converted.frameLength)))
    }

    private static func copyPCMBuffer(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let copy = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: buffer.frameLength) else {
            return nil
        }
        copy.frameLength = buffer.frameLength
        let bufferList = UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList)
        let destList = UnsafeMutableAudioBufferListPointer(copy.mutableAudioBufferList)
        guard bufferList.count == destList.count else { return nil }
        for i in 0..<bufferList.count {
            guard let src = bufferList[i].mData, let dst = destList[i].mData else { continue }
            let bytes = min(Int(bufferList[i].mDataByteSize), Int(destList[i].mDataByteSize))
            memcpy(dst, src, bytes)
            destList[i].mDataByteSize = UInt32(bytes)
        }
        return copy
    }

    // MARK: - Speech Normalization, 24-Band Visualizer & WAV Writer

    /// Boosts quiet microphone speech toward a healthy -19 dBFS target RMS (up to +18 dB gain)
    /// with a soft-knee limiter above 0.78 (ceiling 0.94), while leaving digital silence untouched.
    public static func normalizeSpeechSamples(_ samples: [Float]) -> [Float] {
        guard !samples.isEmpty else { return samples }

        var sumSq: Double = 0
        var peak: Float = 0
        for s in samples {
            let ds = Double(s)
            sumSq += ds * ds
            let absVal = abs(s)
            if absVal > peak { peak = absVal }
        }

        // Never amplify digital silence or room-floor hiss.
        guard peak >= 0.002 else { return samples }

        let rms = Float(sqrt(sumSq / Double(samples.count)))
        let gain = min(8.0, max(1.0, 0.11 / max(rms, 0.005)))
        guard gain > 1.01 || peak > 0.94 else { return samples }

        let knee: Float = 0.78
        let headroom: Float = 0.16 // ceiling = 0.94
        var out = [Float](repeating: 0, count: samples.count)
        for i in 0..<samples.count {
            let scaled = samples[i] * gain
            let absVal = abs(scaled)
            if absVal <= knee {
                out[i] = scaled
            } else {
                let sign: Float = scaled >= 0 ? 1.0 : -1.0
                out[i] = sign * (knee + headroom * Float(tanh(Double((absVal - knee) / headroom))))
            }
        }
        return out
    }

    /// Computes 24 normalized (0...1) amplitude bands using a dBFS speech curve and a lively
    /// center-outward traveling wave envelope so quiet laptop mics animate clearly on every syllable.
    public static func compute24BandLevels(from samples: [Float], previous: [Float]) -> [Float] {
        let bands = Self.levelBandCount
        let prev = previous.count == bands ? previous : Array(repeating: Float(0), count: bands)
        guard !samples.isEmpty else {
            return prev.map { $0 * 0.62 }
        }

        // Frame RMS & peak -> dBFS mapped cleanly across -52 dBFS ... -14 dBFS
        var sumSq: Float = 0
        var peak: Float = 0
        for s in samples {
            sumSq += s * s
            let a = abs(s)
            if a > peak { peak = a }
        }
        let rms = sqrt(sumSq / Float(samples.count))
        let energy = max(0.65 * rms + 0.35 * peak, 1e-5)
        let db = 20.0 * log10(energy)
        let norm = max(0.0, min(1.0, (db + 52.0) / 38.0))
        let frameEnergy = pow(norm, 0.78)

        // Sub-slice micro-variation (8 bins mirrored/spread across center)
        let subCount = 8
        var subEnergies = [Float](repeating: 0, count: subCount)
        let count = samples.count
        for k in 0..<subCount {
            let start = (k * count) / subCount
            let end = max(start + 1, min(count, ((k + 1) * count) / subCount))
            var sq: Float = 0
            var pk: Float = 0
            for i in start..<end {
                let s = samples[i]
                sq += s * s
                let a = abs(s)
                if a > pk { pk = a }
            }
            let r = sqrt(sq / Float(max(1, end - start)))
            let e = max(0.65 * r + 0.35 * pk, 1e-5)
            let sdb = 20.0 * log10(e)
            let sn = max(0.0, min(1.0, (sdb + 52.0) / 38.0))
            subEnergies[k] = pow(sn, 0.78)
        }

        var output = [Float](repeating: 0, count: bands)
        let centerLeft = (bands / 2) - 1  // 11
        let centerRight = bands / 2       // 12

        // Propagate previous levels outward from center for a smooth liquid traveling wave
        for i in 0..<bands {
            let arch = Float(0.38 + 0.62 * sin(Double.pi * (Double(i) + 0.5) / Double(bands)))
            let dist = min(abs(i - centerLeft), abs(i - centerRight))
            let target: Float
            if dist == 0 {
                let micro = (subEnergies[i % subCount] * 0.45) + (frameEnergy * 0.55)
                target = micro * arch
            } else {
                let sourceIdx = (i < centerLeft) ? (i + 1) : (i - 1)
                let neighbor = frameEnergy < 0.05 ? 0 : prev[sourceIdx]
                let micro = subEnergies[dist % subCount] * arch * 0.58
                target = max(neighbor * 0.80, micro)
            }

            let oldVal = prev[i]
            if target >= oldVal {
                // Fast attack (0.84) so syllables snap upward instantaneously
                output[i] = min(1.0, oldVal + (target - oldVal) * 0.84)
            } else {
                // Lively decay (0.58) settling cleanly below 0.08 on silence
                let decayed = oldVal * 0.58 + target * 0.42
                output[i] = decayed < 0.015 ? 0 : min(1.0, max(0.0, decayed))
            }
        }
        return output
    }

    /// Writes normalized Float32 mono PCM samples as a standard 16-bit PCM RIFF/WAVE file.
    public static func writeWAVFile(samples: [Float], sampleRate: Int = 16_000, to url: URL) throws {
        let numChannels: UInt16 = 1
        let bitsPerSample: UInt16 = 16
        let byteRate = UInt32(sampleRate) * UInt32(numChannels) * UInt32(bitsPerSample / 8)
        let blockAlign = numChannels * (bitsPerSample / 8)
        let dataSize = UInt32(samples.count * 2)
        let chunkSize = 36 &+ dataSize

        var data = Data()
        data.reserveCapacity(44 + Int(dataSize))

        func appendASCII(_ str: String) {
            data.append(contentsOf: str.utf8)
        }
        func appendLE<T: FixedWidthInteger>(_ value: T) {
            var le = value.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }

        appendASCII("RIFF")
        appendLE(chunkSize)
        appendASCII("WAVE")
        appendASCII("fmt ")
        appendLE(UInt32(16))               // Subchunk1Size (PCM)
        appendLE(UInt16(1))                // AudioFormat (PCM = 1)
        appendLE(numChannels)
        appendLE(UInt32(sampleRate))
        appendLE(byteRate)
        appendLE(blockAlign)
        appendLE(bitsPerSample)
        appendASCII("data")
        appendLE(dataSize)

        var pcm16 = [Int16](repeating: 0, count: samples.count)
        for i in 0..<samples.count {
            let clamped = max(-1.0, min(1.0, samples[i]))
            pcm16[i] = Int16((clamped * 32767.0).rounded()).littleEndian
        }
        pcm16.withUnsafeBytes { bytes in
            data.append(bytes.bindMemory(to: UInt8.self))
        }

        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try data.write(to: url, options: .atomic)
        } catch {
            throw AudioCaptureError.wavWriteFailed(error.localizedDescription)
        }
    }
}

// MARK: - SystemAudioCapturer (ScreenCaptureKit)

/// Captures system playback audio via ScreenCaptureKit `SCStream` for dual Mic + System
/// meeting transcription in Notetaker. Gracefully fails without crashing if screen recording
/// permission has not been granted.
public final class SystemAudioCapturer: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    public var onSystemLevels: (([Float]) -> Void)?
    public var onSystemSamples: (([Float]) -> Void)?

    private let lock = NSLock()
    private let sampleQueue = DispatchQueue(label: "com.wiperflow.systemaudio", qos: .userInitiated)
    private var stream: SCStream?
    private var accumulatedSamples: [Float] = []
    private var smoothedLevels: [Float] = Array(repeating: 0, count: AudioCaptureEngine.levelBandCount)
    private var _isCapturing: Bool = false

    public var isCapturing: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _isCapturing
    }

    public override init() {
        super.init()
    }

    public func start() async throws {
        lock.lock()
        let already = _isCapturing
        lock.unlock()
        if already { return }

        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let display = content.displays.first else {
                throw AudioCaptureError.systemAudioUnavailable("No display found for audio capture.")
            }

            let filter = SCContentFilter(display: display, excludingWindows: [])
            let config = SCStreamConfiguration()
            config.capturesAudio = true
            config.excludesCurrentProcessAudio = true
            config.sampleRate = Int(AudioCaptureEngine.targetSampleRate)
            config.channelCount = 1
            // Minimize video overhead while ScreenCaptureKit runs an audio-only capture session.
            config.width = 2
            config.height = 2
            config.minimumFrameInterval = CMTime(value: 1, timescale: 1)

            let scStream = SCStream(filter: filter, configuration: config, delegate: self)
            try scStream.addStreamOutput(self, type: .audio, sampleHandlerQueue: sampleQueue)
            try await scStream.startCapture()

            lock.lock()
            self.stream = scStream
            self.accumulatedSamples.removeAll(keepingCapacity: true)
            self.smoothedLevels = Array(repeating: 0, count: AudioCaptureEngine.levelBandCount)
            self._isCapturing = true
            lock.unlock()
        } catch let err as AudioCaptureError {
            throw err
        } catch {
            throw AudioCaptureError.systemAudioUnavailable(error.localizedDescription)
        }
    }

    public func stop() async -> [Float] {
        lock.lock()
        let activeStream = stream
        stream = nil
        _isCapturing = false
        let samples = accumulatedSamples
        accumulatedSamples.removeAll(keepingCapacity: false)
        smoothedLevels = Array(repeating: 0, count: AudioCaptureEngine.levelBandCount)
        let levelCallback = onSystemLevels
        lock.unlock()

        if let activeStream {
            try? await activeStream.stopCapture()
        }

        if let levelCallback {
            let zeros = Array(repeating: Float(0), count: AudioCaptureEngine.levelBandCount)
            DispatchQueue.main.async {
                levelCallback(zeros)
            }
        }
        return samples
    }

    public func snapshotSamples() -> [Float] {
        lock.lock()
        defer { lock.unlock() }
        return accumulatedSamples
    }

    public func drainSamples() -> [Float] {
        lock.lock()
        defer { lock.unlock() }
        let out = accumulatedSamples
        accumulatedSamples.removeAll(keepingCapacity: true)
        return out
    }

    // MARK: - SCStreamOutput & SCStreamDelegate

    public func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, sampleBuffer.isValid else { return }
        guard let mono16k = Self.extractMonoFloatSamples(from: sampleBuffer), !mono16k.isEmpty else {
            return
        }

        lock.lock()
        accumulatedSamples.append(contentsOf: mono16k)
        let levels = AudioCaptureEngine.compute24BandLevels(from: mono16k, previous: smoothedLevels)
        smoothedLevels = levels
        let levelCallback = onSystemLevels
        let sampleCallback = onSystemSamples
        lock.unlock()

        sampleCallback?(mono16k)
        if let levelCallback {
            DispatchQueue.main.async {
                levelCallback(levels)
            }
        }
    }

    public func stream(_ stream: SCStream, didStopWithError error: Error) {
        lock.lock()
        self.stream = nil
        self._isCapturing = false
        self.smoothedLevels = Array(repeating: 0, count: AudioCaptureEngine.levelBandCount)
        let levelCallback = onSystemLevels
        lock.unlock()

        if let levelCallback {
            let zeros = Array(repeating: Float(0), count: AudioCaptureEngine.levelBandCount)
            DispatchQueue.main.async {
                levelCallback(zeros)
            }
        }
        NSLog("WiperFlow SystemAudioCapturer stopped with error: %@", error.localizedDescription)
    }

    private static func extractMonoFloatSamples(from sampleBuffer: CMSampleBuffer) -> [Float]? {
        guard let formatDesc = CMSampleBufferGetFormatDescription(sampleBuffer),
              let asbdPtr = CMAudioFormatDescriptionGetStreamBasicDescription(formatDesc) else {
            return nil
        }
        let asbd = asbdPtr.pointee
        let channels = max(1, Int(asbd.mChannelsPerFrame))
        let isFloat = (asbd.mFormatFlags & kAudioFormatFlagIsFloat) != 0
        let isNonInterleaved = (asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0
        let bits = asbd.mBitsPerChannel

        guard let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { return nil }
        var totalLength = 0
        var dataPointer: UnsafeMutablePointer<CChar>?
        guard CMBlockBufferGetDataPointer(
            blockBuffer,
            atOffset: 0,
            lengthAtOffsetOut: nil,
            totalLengthOut: &totalLength,
            dataPointerOut: &dataPointer
        ) == kCMBlockBufferNoErr,
              let rawBase = dataPointer,
              totalLength > 0 else {
            return nil
        }

        var mono: [Float] = []
        let rawPtr = UnsafeRawPointer(rawBase)

        if isFloat && bits == 32 {
            let totalFloats = totalLength / MemoryLayout<Float>.size
            let floats = rawPtr.bindMemory(to: Float.self, capacity: totalFloats)
            let frameCount = totalFloats / channels
            mono.reserveCapacity(frameCount)
            if channels == 1 {
                for i in 0..<frameCount { mono.append(floats[i]) }
            } else if isNonInterleaved {
                for i in 0..<frameCount {
                    var sum: Float = 0
                    for c in 0..<channels {
                        sum += floats[c * frameCount + i]
                    }
                    mono.append(sum / Float(channels))
                }
            } else {
                for i in 0..<frameCount {
                    var sum: Float = 0
                    for c in 0..<channels {
                        sum += floats[i * channels + c]
                    }
                    mono.append(sum / Float(channels))
                }
            }
        } else if !isFloat && bits == 16 {
            let totalInts = totalLength / MemoryLayout<Int16>.size
            let ints = rawPtr.bindMemory(to: Int16.self, capacity: totalInts)
            let frameCount = totalInts / channels
            mono.reserveCapacity(frameCount)
            if channels == 1 {
                for i in 0..<frameCount { mono.append(Float(ints[i]) / 32768.0) }
            } else if isNonInterleaved {
                for i in 0..<frameCount {
                    var sum: Float = 0
                    for c in 0..<channels {
                        sum += Float(ints[c * frameCount + i]) / 32768.0
                    }
                    mono.append(sum / Float(channels))
                }
            } else {
                for i in 0..<frameCount {
                    var sum: Float = 0
                    for c in 0..<channels {
                        sum += Float(ints[i * channels + c]) / 32768.0
                    }
                    mono.append(sum / Float(channels))
                }
            }
        } else {
            return nil
        }

        // Linear resample if ScreenCaptureKit delivered a different sample rate (e.g. 48 kHz).
        let sourceRate = asbd.mSampleRate
        let targetRate = AudioCaptureEngine.targetSampleRate
        guard sourceRate > 0, abs(sourceRate - targetRate) > 1.0, mono.count > 1 else {
            return mono
        }

        let outCount = Int((Double(mono.count) * (targetRate / sourceRate)).rounded())
        guard outCount > 0 else { return [] }
        var resampled = [Float](repeating: 0, count: outCount)
        let ratio = Double(mono.count - 1) / Double(max(1, outCount - 1))
        for i in 0..<outCount {
            let pos = Double(i) * ratio
            let idx = Int(pos)
            let frac = Float(pos - Double(idx))
            let a = mono[idx]
            let b = idx + 1 < mono.count ? mono[idx + 1] : a
            resampled[i] = a + (b - a) * frac
        }
        return resampled
    }
}
