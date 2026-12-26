import Foundation
import AppKit

/// Native macOS NSStatusItem menu bar controller with dynamic waveform status icon and quick engine controls.
@MainActor
public final class MenuBarController: NSObject, NSMenuDelegate {
    public var onOpenDashboard: (() -> Void)?

    private let state: CoordinatorState
    private var statusItem: NSStatusItem?
    private let menu = NSMenu()
    private var currentPhase: RecordingPhase = .idle
    private var currentMode: DictationMode = .dictate

    public init(state: CoordinatorState) {
        self.state = state
        super.init()
        self.menu.delegate = self
    }

    public func start() {
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.menu = menu
        statusItem = item
        updateStatus(phase: state.phase, mode: state.currentMode)
        refreshMenu()
    }

    public func stop() {
        if let statusItem {
            NSStatusBar.system.removeStatusItem(statusItem)
            self.statusItem = nil
        }
    }

    public func updateStatus(phase: RecordingPhase, mode: DictationMode) {
        currentPhase = phase
        currentMode = mode
        guard let button = statusItem?.button else { return }

        let amber = NSColor(calibratedRed: 0.961, green: 0.651, blue: 0.137, alpha: 1.0)
        let coral = NSColor(calibratedRed: 1.0, green: 0.353, blue: 0.373, alpha: 1.0)

        switch phase {
        case .warmingUp, .recording:
            let cfg = NSImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
                .applying(.init(paletteColors: [phase == .recording ? coral : amber]))
            if let img = NSImage(systemSymbolName: "waveform.circle.fill", accessibilityDescription: "Recording")?
                .withSymbolConfiguration(cfg) {
                img.isTemplate = false
                button.image = img
            }
            button.toolTip = "WiperFlow — Recording (\(mode.rawValue))"

        case .transcribing, .polishing, .pasting:
            let cfg = NSImage.SymbolConfiguration(pointSize: 15, weight: .medium)
                .applying(.init(paletteColors: [amber]))
            if let img = NSImage(systemSymbolName: "waveform.badge.magnifyingglass", accessibilityDescription: "Processing")?
                .withSymbolConfiguration(cfg) {
                img.isTemplate = false
                button.image = img
            }
            button.toolTip = "WiperFlow — Processing..."

        default:
            let cfg = NSImage.SymbolConfiguration(pointSize: 15, weight: .medium)
            if let img = NSImage(systemSymbolName: "waveform", accessibilityDescription: "WiperFlow")?
                .withSymbolConfiguration(cfg) {
                img.isTemplate = true
                button.image = img
            }
            button.toolTip = "WiperFlow · \(state.settings.asrProvider.shortName)"
        }
    }

    public func menuNeedsUpdate(_ menu: NSMenu) {
        refreshMenu()
    }

    public func refreshMenu() {
        menu.removeAllItems()

        // Status header
        let statusText: String = {
            switch currentPhase {
            case .warmingUp, .recording:
                return "WiperFlow · Recording (\(currentMode.rawValue))"
            case .transcribing:
                return "WiperFlow · Transcribing..."
            case .polishing:
                return "WiperFlow · Polishing..."
            case .pasting:
                return "WiperFlow · Inserting..."
            default:
                let engineLabel = state.settings.asrProvider.isLocal ? "Local Metal" : state.settings.asrProvider.shortName
                return "WiperFlow · \(engineLabel)"
            }
        }()
        let header = NSMenuItem(title: statusText, action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())

        // Dictation mode actions
        if currentPhase == .recording || currentPhase == .warmingUp {
            let stopItem = makeItem("Stop & Paste Dictation", action: #selector(handleStopDictation))
            menu.addItem(stopItem)
            let cancelItem = makeItem("Cancel Recording (Esc)", action: #selector(handleCancelDictation))
            menu.addItem(cancelItem)
        } else {
            let triggerLabel = state.settings.hotkeyTrigger.symbolLabel
            menu.addItem(makeItem("Start Dictation (\(triggerLabel))", action: #selector(handleStartDictate)))
            menu.addItem(makeItem("Voice Edit (⌥fn)", action: #selector(handleStartEdit)))
            menu.addItem(makeItem("Translate → EN (⇧fn)", action: #selector(handleStartTranslate)))
        }
        menu.addItem(.separator())

        // Quick ASR Engine submenu
        let asrMenu = NSMenu()
        for provider in ASRProvider.allCases {
            let item = makeItem(provider.displayName, action: #selector(handleSelectASR(_:)))
            item.representedObject = provider.rawValue
            item.state = (state.settings.asrProvider == provider) ? .on : .off
            asrMenu.addItem(item)
        }
        let asrRoot = NSMenuItem(title: "ASR Engine", action: nil, keyEquivalent: "")
        asrRoot.submenu = asrMenu
        menu.addItem(asrRoot)

        // Quick AI Cleanup submenu
        let llmMenu = NSMenu()
        for provider in LLMProvider.allCases {
            let item = makeItem(provider.displayName, action: #selector(handleSelectLLM(_:)))
            item.representedObject = provider.rawValue
            item.state = (state.settings.llmProvider == provider) ? .on : .off
            llmMenu.addItem(item)
        }
        let llmRoot = NSMenuItem(title: "AI Cleanup", action: nil, keyEquivalent: "")
        llmRoot.submenu = llmMenu
        menu.addItem(llmRoot)

        let aiPolishItem = makeItem("AI Polish (Apple Intelligence)", action: #selector(handleToggleAIPolish))
        aiPolishItem.state = state.settings.aiPolishForDictation ? .on : .off
        menu.addItem(aiPolishItem)

        // Language submenu
        let langMenu = NSMenu()
        for lang in DictationLanguage.allCases {
            let item = makeItem(lang.displayName, action: #selector(handleSelectLanguage(_:)))
            item.representedObject = lang.rawValue
            item.state = (state.settings.language == lang) ? .on : .off
            langMenu.addItem(item)
        }
        let langRoot = NSMenuItem(title: "Language", action: nil, keyEquivalent: "")
        langRoot.submenu = langMenu
        menu.addItem(langRoot)

        menu.addItem(.separator())

        // Utility actions
        let pasteLast = makeItem("Paste Last Dictation", action: #selector(handlePasteLast))
        pasteLast.isEnabled = !state.lastCleanedText.isEmpty
        menu.addItem(pasteLast)

        let revertLast = makeItem("Revert Last to Raw", action: #selector(handleRevertLast))
        revertLast.isEnabled = !state.lastRawText.isEmpty && state.lastRawText != state.lastCleanedText
        menu.addItem(revertLast)

        menu.addItem(makeItem("Show Floating HUD Preview", action: #selector(handleShowHUDPreview)))
        menu.addItem(.separator())

        menu.addItem(makeItem("Open WiperFlow Dashboard", action: #selector(handleOpenDashboard)))
        let updateTitle = state.availableUpdate.map { "Install Update (\($0.tagName))…" } ?? "Check for Updates…"
        menu.addItem(makeItem(updateTitle, action: #selector(handleCheckUpdates)))
        menu.addItem(makeItem("Quit WiperFlow", action: #selector(handleQuit), keyEquivalent: "q"))
    }

    private func makeItem(_ title: String, action: Selector, keyEquivalent: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: keyEquivalent)
        item.target = self
        return item
    }

    // MARK: - Actions

    @objc private func handleStartDictate() {
        state.onStartDictation?(.dictate)
    }

    @objc private func handleStartEdit() {
        state.onStartDictation?(.edit)
    }

    @objc private func handleStartTranslate() {
        state.onStartDictation?(.translate)
    }

    @objc private func handleStopDictation() {
        state.onStopDictation?()
    }

    @objc private func handleCancelDictation() {
        state.onCancelDictation?()
    }

    @objc private func handleSelectASR(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let provider = ASRProvider(rawValue: raw) else { return }
        state.settings.asrProvider = provider
        updateStatus(phase: currentPhase, mode: currentMode)
    }

    @objc private func handleSelectLLM(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let provider = LLMProvider(rawValue: raw) else { return }
        state.settings.llmProvider = provider
    }

    @objc private func handleToggleAIPolish() {
        state.settings.aiPolishForDictation.toggle()
    }

    @objc private func handleSelectLanguage(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let lang = DictationLanguage(rawValue: raw) else { return }
        state.settings.language = lang
    }

    @objc private func handlePasteLast() {
        state.onPasteLastDictation?()
    }

    @objc private func handleRevertLast() {
        state.onRevertLastToRaw?()
    }

    @objc private func handleShowHUDPreview() {
        state.onShowHUDPreview?()
    }

    @objc private func handleOpenDashboard() {
        NSApp.activate(ignoringOtherApps: true)
        onOpenDashboard?()
    }

    @objc private func handleCheckUpdates() {
        Task { @MainActor in
            if state.availableUpdate != nil {
                NSApp.activate(ignoringOtherApps: true)
                state.selectedTab = .settings
                onOpenDashboard?()
            } else {
                await state.onCheckForUpdates?(true)
            }
        }
    }

    @objc private func handleQuit() {
        if let onQuit = state.onQuitApp {
            onQuit()
        } else {
            NSApp.terminate(nil)
        }
    }
}
