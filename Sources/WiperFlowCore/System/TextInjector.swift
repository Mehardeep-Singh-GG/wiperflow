import Foundation
import AppKit
import CoreGraphics
import ApplicationServices

/// Multi-strategy cursor text injector that preserves the user's clipboard completely.
public enum TextInjector {
    /// Tag stamped onto synthetic CGEvent keystrokes ("WIPE") so HotkeyManager ignores them.
    public static let syntheticEventTag: Int64 = 0x57495045

    private static let virtualKeyV: CGKeyCode = 9           // kVK_ANSI_V
    private static let virtualKeyBackspace: CGKeyCode = 51  // kVK_Delete

    public struct PasteboardSnapshot: @unchecked Sendable {
        public let items: [[NSPasteboard.PasteboardType: Data]]
        public let changeCount: Int

        public init(items: [[NSPasteboard.PasteboardType: Data]], changeCount: Int) {
            self.items = items
            self.changeCount = changeCount
        }
    }

    /// Captures all NSPasteboardItems and their raw Data payloads for lossless restoration.
    public static func snapshotPasteboard(_ pb: NSPasteboard = .general) -> PasteboardSnapshot {
        var savedItems: [[NSPasteboard.PasteboardType: Data]] = []
        for item in pb.pasteboardItems ?? [] {
            var payload: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                if let data = item.data(forType: type) {
                    payload[type] = data
                }
            }
            if !payload.isEmpty {
                savedItems.append(payload)
            }
        }
        return PasteboardSnapshot(items: savedItems, changeCount: pb.changeCount)
    }

    /// Restores a previously captured PasteboardSnapshot.
    public static func restorePasteboard(_ snapshot: PasteboardSnapshot, to pb: NSPasteboard = .general) {
        pb.clearContents()
        guard !snapshot.items.isEmpty else { return }

        var restoredItems: [NSPasteboardItem] = []
        restoredItems.reserveCapacity(snapshot.items.count)
        for payload in snapshot.items {
            let item = NSPasteboardItem()
            for (type, data) in payload {
                item.setData(data, forType: type)
            }
            restoredItems.append(item)
        }
        pb.writeObjects(restoredItems)
    }

    /// Copies plain text directly to the system pasteboard.
    public static func copyToClipboard(_ text: String) {
        let write = {
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(text, forType: .string)
        }
        if Thread.isMainThread {
            write()
        } else {
            DispatchQueue.main.sync(execute: write)
        }
    }

    private actor InjectionGate {
        private var isBusy = false
        private var waiters: [CheckedContinuation<Void, Never>] = []

        func acquire() async {
            if !isBusy {
                isBusy = true
                return
            }
            await withCheckedContinuation { cont in
                waiters.append(cont)
            }
        }

        func release() {
            if let next = waiters.first {
                waiters.removeFirst()
                next.resume()
            } else {
                isBusy = false
            }
        }
    }

    private static let gate = InjectionGate()

    /// Inserts `text` at the current cursor via tagged Cmd+V, restoring the clipboard if unchanged.
    @discardableResult
    public static func insertAtCursor(
        _ text: String,
        restoreClipboard: Bool = true,
        delayMs: UInt64 = 320
    ) async -> Bool {
        guard !text.isEmpty else { return false }
        await gate.acquire()
        defer { Task { await gate.release() } }
        return await performInsertAtCursor(text, restoreClipboard: restoreClipboard, delayMs: delayMs)
    }

    private static func performInsertAtCursor(
        _ text: String,
        restoreClipboard: Bool,
        delayMs: UInt64
    ) async -> Bool {
        let trusted = AXIsProcessTrusted()
        if !trusted {
            // Do NOT clobber or restore — leave transcribed text on clipboard so user can ⌘V!
            copyToClipboard(text)
            return false
        }

        let (snapshot, ourChangeCount) = await MainActor.run { () -> (PasteboardSnapshot?, Int) in
            let pb = NSPasteboard.general
            let snap = restoreClipboard ? snapshotPasteboard(pb) : nil
            pb.clearContents()
            pb.setString(text, forType: .string)
            return (snap, pb.changeCount)
        }

        // Allow target app / pasteboard server a moment to see the new clipboard value.
        try? await Task.sleep(nanoseconds: 40_000_000)

        simulatePasteKeystroke()

        if restoreClipboard, let snapshot {
            try? await Task.sleep(nanoseconds: delayMs * 1_000_000)
            await MainActor.run {
                let pb = NSPasteboard.general
                // Only restore if nothing external modified the clipboard during our paste window.
                if pb.changeCount == ourChangeCount {
                    restorePasteboard(snapshot, to: pb)
                }
            }
        }

        return true
    }

    /// Replaces the most recently inserted text (used by Revert to Raw).
    /// Posts Backspace count for strings <= 250 characters and pastes `newText`.
    /// For longer strings, copies `newText` to clipboard and returns `false`.
    @discardableResult
    public static func replaceLastInsertion(
        oldText: String,
        newText: String,
        restoreClipboard: Bool = true
    ) async -> Bool {
        guard !newText.isEmpty else { return false }
        await gate.acquire()
        defer { Task { await gate.release() } }

        let charCount = oldText.count
        guard charCount <= 250 else {
            if !restoreClipboard {
                copyToClipboard(newText)
            }
            return false
        }

        if charCount > 0 {
            simulateBackspaces(count: charCount)
            // Wait briefly for target app to drain backspace events before Cmd+V.
            let settleNs = UInt64(min(180, max(50, charCount * 2))) * 1_000_000
            try? await Task.sleep(nanoseconds: settleNs)
        }

        return await performInsertAtCursor(newText, restoreClipboard: restoreClipboard, delayMs: 220)
    }

    /// Posts a tagged synthetic Cmd+V keystroke.
    public static func simulatePasteKeystroke() {
        let source = CGEventSource(stateID: .combinedSessionState)
        guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: virtualKeyV, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: virtualKeyV, keyDown: false) else {
            return
        }
        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand
        keyDown.setIntegerValueField(.eventSourceUserData, value: syntheticEventTag)
        keyUp.setIntegerValueField(.eventSourceUserData, value: syntheticEventTag)

        keyDown.post(tap: .cghidEventTap)
        usleep(12_000)
        keyUp.post(tap: .cghidEventTap)
    }

    /// Posts tagged Backspace keystrokes in gentle micro-batches to avoid drops in Electron/web apps.
    private static func simulateBackspaces(count: Int) {
        guard count > 0 else { return }
        let source = CGEventSource(stateID: .combinedSessionState)
        for index in 0..<count {
            guard let down = CGEvent(keyboardEventSource: source, virtualKey: virtualKeyBackspace, keyDown: true),
                  let up = CGEvent(keyboardEventSource: source, virtualKey: virtualKeyBackspace, keyDown: false) else {
                continue
            }
            down.setIntegerValueField(.eventSourceUserData, value: syntheticEventTag)
            up.setIntegerValueField(.eventSourceUserData, value: syntheticEventTag)
            down.post(tap: .cghidEventTap)
            up.post(tap: .cghidEventTap)
            if (index + 1) % 20 == 0 {
                usleep(6_000)
            } else {
                usleep(1_200)
            }
        }
    }
}
