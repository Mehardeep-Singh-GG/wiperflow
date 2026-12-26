import SwiftUI
import AppKit
import WiperFlowCore

@MainActor
final class WiperFlowAppDelegate: NSObject, NSApplicationDelegate {
    let coordinator = AppCoordinator()
    private var mainWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)

        coordinator.start { [weak self] in
            self?.showMainWindow()
        }

        // Auto-apply saved appearance
        applyAppearance(coordinator.state.settings.appearance)

        // Open dashboard immediately on launch
        showMainWindow()

        // Optional: --demo-seed CLI arg to showcase populated UI during QA
        if CommandLine.arguments.contains("--hud-preview") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                self?.coordinator.state.onShowHUDPreview?()
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showMainWindow()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        coordinator.shutdown()
    }

    func showMainWindow() {
        if mainWindow == nil {
            let rootView = MainWindowView(state: coordinator.state)
                .frame(minWidth: 1080, minHeight: 680)
            let hosting = NSHostingController(rootView: rootView)
            let win = NSWindow(contentViewController: hosting)
            win.title = "WiperFlow"
            win.setContentSize(NSSize(width: 1240, height: 790))
            win.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            win.titlebarAppearsTransparent = true
            win.titleVisibility = .hidden
            win.isReleasedWhenClosed = false
            win.backgroundColor = windowBackgroundColor(for: coordinator.state.settings.appearance)
            win.center()
            win.setFrameAutosaveName("WiperFlowMainWindow")
            self.mainWindow = win
        }

        mainWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func windowBackgroundColor(for pref: AppearancePreference) -> NSColor {
        switch pref {
        case .dark:
            return NSColor(srgbRed: 0x0B / 255.0, green: 0x0B / 255.0, blue: 0x0D / 255.0, alpha: 1.0)
        case .light:
            return NSColor.white
        case .system:
            return NSColor.windowBackgroundColor
        }
    }

    private func applyAppearance(_ pref: AppearancePreference) {
        switch pref {
        case .dark:
            NSApp.appearance = NSAppearance(named: .darkAqua)
        case .light:
            NSApp.appearance = NSAppearance(named: .aqua)
        case .system:
            NSApp.appearance = nil
        }
        mainWindow?.backgroundColor = windowBackgroundColor(for: pref)
    }
}

@main
struct WiperFlowLauncher {
    static func main() {
        if CommandLine.arguments.contains("--self-test") {
            runSelfTestAndExit()
        }

        let app = NSApplication.shared
        let delegate = WiperFlowAppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) {
            app.run()
        }
    }

    private static func runSelfTestAndExit() -> Never {
        let semaphore = DispatchSemaphore(value: 0)
        var exitCode: Int32 = 0
        Task {
            print("=== WiperFlow Self-Test ===")
            let models = WhisperServerManager.discoverModels()
            print("Models discovered: \(models.filter(\.isInstalled).map(\.fileName))")
            print("VAD model: \(WhisperServerManager.installedVADModelPath() ?? "none")")
            print("Apple Intelligence available: \(AppleIntelligenceBridge.isAvailable)")
            print("Apple Speech supported: \(AppleSpeechBridge.isSupported)")

            if AppleSpeechBridge.isSupported {
                let bridge = AppleSpeechBridge()
                let locales = await bridge.supportedLocaleIdentifiers()
                let indic = locales.filter { $0.hasPrefix("en") || $0.hasPrefix("hi") || $0.hasPrefix("pa") }
                print("SpeechTranscriber en/hi/pa locales: \(indic.sorted())")
            }

            if AppleIntelligenceBridge.isAvailable {
                do {
                    let t0 = CFAbsoluteTimeGetCurrent()
                    let cleaned = try await AppleIntelligenceBridge.shared.complete(
                        instructions: "Clean filler words and false starts. Return only the cleaned sentence.",
                        prompt: "um, hey so uh I wanted to ship wiper flow today, scratch that, tonight on my Mac."
                    )
                    let ms = Int((CFAbsoluteTimeGetCurrent() - t0) * 1000.0)
                    print("Apple Intelligence OK (\(ms)ms): \(cleaned)")
                } catch {
                    print("Apple Intelligence ERROR: \(error)")
                    exitCode = 1
                }
            }

            let tempDBURL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("wf_selftest_\(UUID().uuidString).sqlite")
            defer { try? FileManager.default.removeItem(at: tempDBURL) }
            let tempDB = DatabaseManager(databaseURL: tempDBURL)
            tempDB.insertDictation(DictationRecord(rawText: "test", cleanedText: "Test.", engineUsed: "self", llmUsed: "none"))
            print("SQLite round-trip count: \(tempDB.fetchDictations().count)")
            print("=== Self-Test Complete ===")
            semaphore.signal()
        }
        semaphore.wait()
        exit(exitCode)
    }
}
