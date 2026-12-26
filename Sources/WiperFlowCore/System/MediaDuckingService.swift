import Foundation
import AppKit

/// Optional smart media ducking (pauses Spotify / Apple Music ONLY if already running & playing)
/// plus subtle macOS system sound cues for dictation lifecycle feedback.
public final class MediaDuckingService: @unchecked Sendable {
    public enum SoundCue: String, Sendable {
        case start
        case stop
        case latch
        case cancel
        case complete
        case error
    }

    private static let supportedPlayers: [String] = [
        "com.spotify.client",
        "com.apple.Music"
    ]

    private let queue = DispatchQueue(label: "com.wiperflow.mediaducking", qos: .userInitiated)
    private let lock = NSLock()
    private var pausedBundleIDs: Set<String> = []
    private var soundCache: [String: NSSound] = [:]

    public init() {}

    /// Pauses Spotify or Apple Music if currently running and playing. Never launches either app.
    public func duckIfNeeded(enabled: Bool) {
        guard enabled else { return }
        let runningIDs = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier })
        let targets = Self.supportedPlayers.filter { runningIDs.contains($0) }
        guard !targets.isEmpty else { return }

        queue.async { [weak self] in
            guard let self else { return }
            var newlyPaused: Set<String> = []
            for bundleID in targets {
                let scriptSource = """
                tell application id "\(bundleID)"
                    if player state is playing then
                        pause
                        return "paused"
                    end if
                end tell
                return "idle"
                """
                if self.runAppleScript(scriptSource) == "paused" {
                    newlyPaused.insert(bundleID)
                }
            }
            if !newlyPaused.isEmpty {
                self.lock.lock()
                self.pausedBundleIDs.formUnion(newlyPaused)
                self.lock.unlock()
            }
        }
    }

    /// Resumes any player that this service paused during the most recent dictation session.
    public func resumeIfNeeded() {
        lock.lock()
        let toResume = pausedBundleIDs
        pausedBundleIDs.removeAll()
        lock.unlock()

        guard !toResume.isEmpty else { return }
        let runningIDs = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier })
        let targets = toResume.filter { runningIDs.contains($0) }
        guard !targets.isEmpty else { return }

        queue.async { [weak self] in
            guard let self else { return }
            for bundleID in targets {
                let scriptSource = """
                tell application id "\(bundleID)"
                    if player state is paused then
                        play
                    end if
                end tell
                """
                _ = self.runAppleScript(scriptSource)
            }
        }
    }

    /// Plays a gentle system sound cue when `enabled` is true.
    public func playCue(_ cue: SoundCue, enabled: Bool) {
        guard enabled else { return }

        let (soundName, volume): (String, Float) = {
            switch cue {
            case .start:    return ("Tink", 0.25)
            case .stop:     return ("Pop", 0.24)
            case .latch:    return ("Purr", 0.25)
            case .cancel:   return ("Basso", 0.18)
            case .complete: return ("Tink", 0.18)
            case .error:    return ("Basso", 0.26)
            }
        }()

        let playBlock = { [weak self] in
            guard let self else { return }
            let sound: NSSound?
            if let cached = self.soundCache[soundName] {
                cached.stop()
                cached.currentTime = 0
                sound = cached
            } else if let loaded = NSSound(named: NSSound.Name(soundName)) {
                self.soundCache[soundName] = loaded
                sound = loaded
            } else {
                sound = nil
            }
            guard let sound else { return }
            sound.volume = volume
            sound.play()
        }

        if Thread.isMainThread {
            playBlock()
        } else {
            DispatchQueue.main.async(execute: playBlock)
        }
    }

    private func runAppleScript(_ source: String) -> String? {
        guard let script = NSAppleScript(source: source) else { return nil }
        var errorInfo: NSDictionary?
        let descriptor = script.executeAndReturnError(&errorInfo)
        if errorInfo != nil {
            return nil
        }
        return descriptor.stringValue
    }
}
