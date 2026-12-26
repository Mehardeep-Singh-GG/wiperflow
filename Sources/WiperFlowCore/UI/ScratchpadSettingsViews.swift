import SwiftUI

// MARK: - Scratchpad View

public struct ScratchpadView: View {
    @Bindable public var state: CoordinatorState
    @Environment(\.colorScheme) private var systemScheme

    @State private var selectedNoteID: UUID? = nil
    @State private var isWorkingAI = false

    public init(state: CoordinatorState) {
        self.state = state
    }

    private var theme: WFTheme {
        WFTheme.resolve(state.settings.appearance, systemScheme: systemScheme)
    }

    private var sortedNotes: [ScratchpadNote] {
        state.notes.sorted { lhs, rhs in
            if lhs.isPinned != rhs.isPinned { return lhs.isPinned && !rhs.isPinned }
            return lhs.modifiedAt > rhs.modifiedAt
        }
    }

    private var currentNoteIndex: Int? {
        if let id = selectedNoteID, let idx = state.notes.firstIndex(where: { $0.id == id }) {
            return idx
        }
        guard let firstID = sortedNotes.first?.id else { return nil }
        return state.notes.firstIndex(where: { $0.id == firstID })
    }

    public var body: some View {
        HStack(spacing: 0) {
            // Left Notes List
            VStack(spacing: 0) {
                HStack {
                    Text("Scratchpad")
                        .font(WFTheme.editorialSerif(size: 20, weight: .medium))
                        .foregroundStyle(theme.textPrimary)
                    Spacer()
                    Button {
                        createNewNote()
                    } label: {
                        Image(systemName: "square.and.pencil")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(theme.accentText)
                            .frame(width: 28, height: 28)
                            .background(RoundedRectangle(cornerRadius: 7).fill(theme.accent))
                    }
                    .buttonStyle(.plain)
                    .help("New Scratchpad Note")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 14)
                .overlay(alignment: .bottom) { Rectangle().fill(theme.border).frame(height: 1) }

                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(sortedNotes) { note in
                            let isSelected = currentNoteIndex.map { state.notes[$0].id == note.id } ?? false
                            Button {
                                selectedNoteID = note.id
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 5) {
                                        if note.isPinned {
                                            Image(systemName: "pin.fill")
                                                .font(.system(size: 9.5))
                                                .foregroundStyle(theme.accent)
                                        }
                                        Text(note.title.isEmpty ? "Untitled Note" : note.title)
                                            .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                                            .foregroundStyle(theme.textPrimary)
                                            .lineLimit(1)
                                        Spacer()
                                    }
                                    Text(note.preview)
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(theme.textMuted)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                    Text(WFFormat.shortDate(note.modifiedAt))
                                        .font(WFTheme.mono(size: 9.5))
                                        .foregroundStyle(theme.textMuted)
                                }
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .fill(isSelected ? theme.elevated : Color.clear)
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                                .strokeBorder(isSelected ? theme.borderStrong : theme.border.opacity(0.55), lineWidth: 1)
                                        )
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(12)
                }
            }
            .frame(width: 268)
            .background(theme.surface.opacity(theme.isDark ? 0.55 : 0.7))
            .overlay(alignment: .trailing) { Rectangle().fill(theme.border).frame(width: 1) }

            // Right Editor
            if let idx = currentNoteIndex {
                noteEditor(at: idx)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(theme.canvas)
            } else {
                VStack(spacing: 16) {
                    WFEmptyStateView(
                        icon: "note.text",
                        title: "Think out loud",
                        subtitle: "Voice-first notes you can dictate into directly, polish with AI, or turn into clean action items.",
                        theme: theme
                    )
                    Button("Create First Note") {
                        createNewNote()
                    }
                    .buttonStyle(WFAmberButtonStyle(theme: theme, compact: true))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(theme.canvas)
            }
        }
    }

    private func noteEditor(at index: Int) -> some View {
        let note = state.notes[index]

        return VStack(spacing: 0) {
            // Toolbar
            HStack(spacing: 8) {
                Button {
                    state.onDictateIntoNote?(note.id)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: state.phase == .recording && state.currentMode == .scratchpad ? "stop.fill" : "mic.fill")
                            .font(.system(size: 11))
                        Text(state.phase == .recording && state.currentMode == .scratchpad ? "Stop" : "Dictate into Note")
                    }
                }
                .buttonStyle(WFAmberButtonStyle(theme: theme, compact: true))

                Button {
                    guard !isWorkingAI else { return }
                    isWorkingAI = true
                    Task {
                        await state.onPolishNote?(note.id)
                        isWorkingAI = false
                    }
                } label: {
                    HStack(spacing: 5) {
                        if isWorkingAI {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "sparkles").font(.system(size: 11))
                        }
                        Text("AI Polish")
                    }
                }
                .buttonStyle(WFGhostButtonStyle(theme: theme, compact: true))
                .disabled(isWorkingAI || note.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                Button {
                    guard !isWorkingAI else { return }
                    isWorkingAI = true
                    Task {
                        await state.onExtractNoteTodos?(note.id)
                        isWorkingAI = false
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "checklist").font(.system(size: 11))
                        Text("Extract Todos")
                    }
                }
                .buttonStyle(WFGhostButtonStyle(theme: theme, compact: true))
                .disabled(isWorkingAI || note.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                Spacer()

                Button {
                    var updated = state.notes[index]
                    updated.isPinned.toggle()
                    updated.modifiedAt = Date()
                    state.notes[index] = updated
                    state.onSaveNote?(updated)
                } label: {
                    Image(systemName: note.isPinned ? "pin.fill" : "pin")
                        .font(.system(size: 12))
                        .foregroundStyle(note.isPinned ? theme.accent : theme.textMuted)
                        .frame(width: 28, height: 28)
                        .background(RoundedRectangle(cornerRadius: 7).fill(theme.elevated).overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(theme.border)))
                }
                .buttonStyle(.plain)

                Button {
                    WFClipboard.copy("\(note.title)\n\n\(note.content)")
                    state.showToast("Copied note to clipboard")
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.textMuted)
                        .frame(width: 28, height: 28)
                        .background(RoundedRectangle(cornerRadius: 7).fill(theme.elevated).overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(theme.border)))
                }
                .buttonStyle(.plain)

                Button {
                    let id = note.id
                    state.onDeleteNote?(id)
                    if selectedNoteID == id { selectedNoteID = nil }
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.textMuted)
                        .frame(width: 28, height: 28)
                        .background(RoundedRectangle(cornerRadius: 7).fill(theme.elevated).overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(theme.border)))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 12)
            .background(theme.surface)
            .overlay(alignment: .bottom) { Rectangle().fill(theme.border).frame(height: 1) }

            VStack(alignment: .leading, spacing: 10) {
                TextField("Note title…", text: Binding(
                    get: { state.notes.indices.contains(index) ? state.notes[index].title : "" },
                    set: { newTitle in
                        guard state.notes.indices.contains(index) else { return }
                        state.notes[index].title = newTitle
                        state.notes[index].modifiedAt = Date()
                        state.onSaveNote?(state.notes[index])
                    }
                ))
                .textFieldStyle(.plain)
                .font(WFTheme.editorialSerif(size: 26, weight: .medium))
                .foregroundStyle(theme.textPrimary)

                Text("\(DictationRecord.countWords(in: note.content)) words · Updated \(WFFormat.time(note.modifiedAt))")
                    .font(WFTheme.mono(size: 10.5))
                    .foregroundStyle(theme.textMuted)

                Rectangle().fill(theme.border).frame(height: 1)

                TextEditor(text: Binding(
                    get: { state.notes.indices.contains(index) ? state.notes[index].content : "" },
                    set: { newContent in
                        guard state.notes.indices.contains(index) else { return }
                        state.notes[index].content = newContent
                        state.notes[index].modifiedAt = Date()
                        state.onSaveNote?(state.notes[index])
                    }
                ))
                .font(.system(size: 14))
                .lineSpacing(4)
                .foregroundStyle(theme.textPrimary)
                .scrollContentBackground(.hidden)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(.horizontal, 26)
            .padding(.vertical, 20)
        }
    }

    private func createNewNote() {
        let note = ScratchpadNote(title: "Untitled Note", content: "")
        state.notes.insert(note, at: 0)
        state.onSaveNote?(note)
        selectedNoteID = note.id
    }
}

// MARK: - Settings View

public struct SettingsView: View {
    @Bindable public var state: CoordinatorState
    @Environment(\.colorScheme) private var systemScheme

    @State private var keyDrafts: [KeychainService.KeyName: String] = [:]
    @State private var savedKeys: Set<KeychainService.KeyName> = []
    @State private var isImportingWispr = false
    @State private var lastImportReport: WisprImportReport? = nil
    @State private var isRestartingServer = false

    public init(state: CoordinatorState) {
        self.state = state
    }

    private var theme: WFTheme {
        WFTheme.resolve(state.settings.appearance, systemScheme: systemScheme)
    }

    public var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Settings")
                        .font(WFTheme.editorialSerif(size: 30, weight: .medium))
                        .foregroundStyle(theme.textPrimary)
                    Text("Configure local Metal engines, BYOK cloud keys, hotkeys, permissions, and Wispr Flow migration.")
                        .font(.system(size: 13))
                        .foregroundStyle(theme.textMuted)
                }

                speechEngineSection
                llmCleanupSection
                apiKeysSection
                hotkeysSection
                audioAppearanceSection
                permissionsDiagnosticsSection
                updatesSection
                migrationSection
            }
            .padding(.horizontal, 26)
            .padding(.vertical, 24)
            .frame(maxWidth: 920, alignment: .leading)
        }
        .onAppear(perform: refreshKeychainStatus)
    }

    // MARK: - 1. Speech Engine & Local GGML Model Hub

    private var speechEngineSection: some View {
        settingsCard(title: "Speech Engine (ASR)", subtitle: "Choose your primary transcription backend and local Whisper GGML model.") {
            VStack(alignment: .leading, spacing: 14) {
                settingsRow("Primary ASR Engine") {
                    Picker("", selection: $state.settings.asrProvider) {
                        ForEach(ASRProvider.allCases) { provider in
                            Text(provider.displayName).tag(provider)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 260)
                }

                settingsRow("Dictation Language") {
                    Picker("", selection: $state.settings.language) {
                        ForEach(DictationLanguage.allCases) { lang in
                            Text(lang.displayName).tag(lang)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 260)
                }

                if state.settings.asrProvider == .custom {
                    settingsRow("Custom ASR Endpoint") {
                        TextField("http://127.0.0.1:8080/v1/audio/transcriptions", text: $state.settings.customASRURL)
                            .textFieldStyle(.plain)
                            .foregroundStyle(theme.textPrimary)
                            .padding(7)
                            .frame(width: 300)
                            .background(RoundedRectangle(cornerRadius: 7).fill(theme.elevated).overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(theme.border)))
                    }
                    settingsRow("Custom ASR Model") {
                        TextField("whisper-1", text: $state.settings.customASRModel)
                            .textFieldStyle(.plain)
                            .foregroundStyle(theme.textPrimary)
                            .padding(7)
                            .frame(width: 220)
                            .background(RoundedRectangle(cornerRadius: 7).fill(theme.elevated).overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(theme.border)))
                    }
                }

                Rectangle().fill(theme.border).frame(height: 1)

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        WFSectionLabel("Local GGML Model Hub", theme: theme)
                        Spacer()
                        Text("~/Library/Application Support/WiperFlow/models")
                            .font(WFTheme.mono(size: 10))
                            .foregroundStyle(theme.textMuted)
                    }

                    if state.installedModels.isEmpty {
                        Text("No local GGML models discovered yet. Restart whisper-server or inspect model directory.")
                            .font(.system(size: 12))
                            .foregroundStyle(theme.textMuted)
                    } else {
                        ForEach(state.installedModels) { model in
                            let isActive = state.settings.selectedWhisperModelPath == model.filePath
                            let progress = state.modelDownloadProgress[model.id]

                            HStack(spacing: 12) {
                                Image(systemName: model.isInstalled ? (isActive ? "checkmark.circle.fill" : "internaldrive") : "arrow.down.circle")
                                    .font(.system(size: 13.5))
                                    .foregroundStyle(isActive ? theme.emerald : (model.isInstalled ? theme.textSecondary : theme.accent))
                                    .frame(width: 20)

                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(model.name)
                                            .font(.system(size: 12.5, weight: .semibold))
                                            .foregroundStyle(theme.textPrimary)
                                        if model.isVAD {
                                            WFEngineBadge("VAD", theme: theme)
                                        }
                                        if isActive {
                                            WFEngineBadge("ACTIVE", theme: theme, tint: theme.emerald)
                                        }
                                    }
                                    Text("\(model.fileName) · \(model.formattedSize) · \(model.languageSummary)")
                                        .font(WFTheme.mono(size: 10))
                                        .foregroundStyle(theme.textMuted)
                                }

                                Spacer()

                                if let progress {
                                    ProgressView(value: progress)
                                        .frame(width: 90)
                                    Text("\(Int((progress * 100).rounded()))%")
                                        .font(WFTheme.mono(size: 10.5))
                                        .foregroundStyle(theme.accent)
                                        .frame(width: 34, alignment: .trailing)
                                } else if model.isInstalled {
                                    if !isActive && !model.isVAD {
                                        Button("Use Model") {
                                            state.settings.selectedWhisperModelPath = model.filePath
                                            Task { await state.onRestartWhisperServer?() }
                                        }
                                        .buttonStyle(WFGhostButtonStyle(theme: theme, compact: true))
                                    }
                                } else if model.downloadURL != nil {
                                    Button("Download") {
                                        Task { await state.onDownloadModel?(model) }
                                    }
                                    .buttonStyle(WFAmberButtonStyle(theme: theme, compact: true))
                                }
                            }
                            .padding(10)
                            .background(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(theme.elevated)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                                            .strokeBorder(isActive ? theme.emerald.opacity(0.4) : theme.border, lineWidth: 1)
                                    )
                            )
                        }
                    }
                }
            }
        }
    }

    // MARK: - 2. AI Cleanup & Polish (LLM)

    private var llmCleanupSection: some View {
        settingsCard(title: "AI Cleanup & Polish (LLM)", subtitle: "Refine transcripts, apply app tone styles, power Voice Edit, and summarize meetings.") {
            VStack(alignment: .leading, spacing: 12) {
                settingsRow("Primary Cleanup LLM") {
                    Picker("", selection: $state.settings.llmProvider) {
                        ForEach(LLMProvider.allCases) { provider in
                            Text(provider.displayName).tag(provider)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 260)
                }

                if state.settings.llmProvider == .ollama {
                    settingsRow("Ollama Base URL") {
                        TextField("http://127.0.0.1:11434", text: $state.settings.ollamaBaseURL)
                            .textFieldStyle(.plain)
                            .foregroundStyle(theme.textPrimary)
                            .padding(7).frame(width: 240)
                            .background(RoundedRectangle(cornerRadius: 7).fill(theme.elevated).overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(theme.border)))
                    }
                    settingsRow("Ollama Model") {
                        TextField("llama3.2", text: $state.settings.ollamaModel)
                            .textFieldStyle(.plain)
                            .foregroundStyle(theme.textPrimary)
                            .padding(7).frame(width: 200)
                            .background(RoundedRectangle(cornerRadius: 7).fill(theme.elevated).overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(theme.border)))
                    }
                } else if state.settings.llmProvider == .llamaServer {
                    settingsRow("llama.cpp Server URL") {
                        TextField("http://127.0.0.1:8081", text: $state.settings.llamaServerURL)
                            .textFieldStyle(.plain)
                            .foregroundStyle(theme.textPrimary)
                            .padding(7).frame(width: 240)
                            .background(RoundedRectangle(cornerRadius: 7).fill(theme.elevated).overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(theme.border)))
                    }
                } else if state.settings.llmProvider == .custom {
                    settingsRow("Custom LLM Endpoint") {
                        TextField("http://127.0.0.1:1234/v1/chat/completions", text: $state.settings.customLLMURL)
                            .textFieldStyle(.plain)
                            .foregroundStyle(theme.textPrimary)
                            .padding(7).frame(width: 280)
                            .background(RoundedRectangle(cornerRadius: 7).fill(theme.elevated).overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(theme.border)))
                    }
                    settingsRow("Custom LLM Model") {
                        TextField("local-model", text: $state.settings.customLLMModel)
                            .textFieldStyle(.plain)
                            .foregroundStyle(theme.textPrimary)
                            .padding(7).frame(width: 200)
                            .background(RoundedRectangle(cornerRadius: 7).fill(theme.elevated).overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(theme.border)))
                    }
                }

                Rectangle().fill(theme.border).frame(height: 1)

                toggleRow("Auto-Cleanup Dictation", detail: "Run deterministic rules automatically on release (0ms).", isOn: $state.settings.autoCleanupEnabled)
                toggleRow("AI Polish (Apple Intelligence)", detail: "Run on-device FoundationModels copy-editing on longer dictations (~250–500ms).", isOn: $state.settings.aiPolishForDictation)
                toggleRow("Strip Filler Words", detail: "Remove um, uh, like, you know, and false starts.", isOn: $state.settings.stripFillersEnabled)
                toggleRow("Context-Aware Polishing", detail: "Read active app, window title, and selected text via Accessibility.", isOn: $state.settings.contextAwareEnabled)
                toggleRow("OCR Context Fallback", detail: "Capture local screen text context when Accessibility returns empty.", isOn: $state.settings.ocrFallbackEnabled)
            }
        }
    }

    // MARK: - 3. API Keys (macOS Keychain)

    private var apiKeysSection: some View {
        settingsCard(title: "API Keys (macOS Keychain)", subtitle: "Stored strictly in your encrypted macOS Keychain. Never written to SQLite or UserDefaults.") {
            VStack(spacing: 10) {
                ForEach(KeychainService.KeyName.allCases) { keyName in
                    let hasSaved = savedKeys.contains(keyName)
                    let draftBinding = Binding<String>(
                        get: { keyDrafts[keyName] ?? "" },
                        set: { keyDrafts[keyName] = $0 }
                    )

                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(keyName.displayName)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(theme.textPrimary)
                                if hasSaved {
                                    WFEngineBadge("Saved", theme: theme, tint: theme.emerald, dotColor: theme.emerald)
                                }
                            }
                        }
                        .frame(width: 215, alignment: .leading)

                        SecureField(hasSaved ? "•••••••••••• (saved)" : "Paste key…", text: draftBinding)
                            .textFieldStyle(.plain)
                            .font(WFTheme.mono(size: 11.5))
                            .foregroundStyle(theme.textPrimary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6.5)
                            .background(RoundedRectangle(cornerRadius: 7).fill(theme.elevated).overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(theme.border)))

                        Button("Save") {
                            let val = (keyDrafts[keyName] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !val.isEmpty else { return }
                            state.onSaveAPIKey?(keyName, val)
                            keyDrafts[keyName] = ""
                            savedKeys.insert(keyName)
                            state.showToast("Saved \(keyName.displayName) in Keychain")
                        }
                        .buttonStyle(WFAmberButtonStyle(theme: theme, compact: true))
                        .disabled((keyDrafts[keyName] ?? "").trimmingCharacters(in: .whitespaces).isEmpty)

                        if hasSaved {
                            Button("Remove") {
                                state.onDeleteAPIKey?(keyName)
                                savedKeys.remove(keyName)
                                state.showToast("Removed \(keyName.displayName)")
                            }
                            .buttonStyle(WFGhostButtonStyle(theme: theme, compact: true))
                        }
                    }
                }
            }
        }
    }

    // MARK: - 4. Hotkeys & Triggers

    private var hotkeysSection: some View {
        let k = state.settings.hotkeyTrigger.symbolLabel
        return settingsCard(title: "Hotkeys & Triggers", subtitle: "Hold your primary trigger anywhere on macOS to dictate, edit, or translate.") {
            VStack(alignment: .leading, spacing: 12) {
                settingsRow("Primary Trigger Key") {
                    Picker("", selection: $state.settings.hotkeyTrigger) {
                        ForEach(HotkeyTrigger.allCases) { trigger in
                            Text(trigger.displayName).tag(trigger)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 240)
                }

                toggleRow("Double-Tap Hands-Free Lock", detail: "Double-tap \(k) to lock recording until you tap again.", isOn: $state.settings.doubleTapHandsFreeEnabled)

                HStack {
                    let fnMode = Self.currentAppleFnUsageType()
                    VStack(alignment: .leading, spacing: 2) {
                        Text("macOS Globe Key Popup")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(theme.textPrimary)
                        Text(fnMode == 0 ? "Disabled (fn won't open language switcher)" : "Currently active — click to stop fn opening language switcher")
                            .font(.system(size: 11.5))
                            .foregroundStyle(theme.textMuted)
                    }
                    Spacer()
                    if fnMode == 0 {
                        WFEngineBadge("Off", theme: theme, tint: theme.emerald)
                    } else {
                        Button("Disable Popup") {
                            Self.disableGlobeKeyPopup()
                            state.showToast("Disabled macOS Globe/fn language popup")
                        }
                        .buttonStyle(WFGhostButtonStyle(theme: theme, compact: true))
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 8).fill(theme.elevated).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(theme.border)))

                Rectangle().fill(theme.border).frame(height: 1)

                HStack(spacing: 12) {
                    shortcutPill(keys: [k], label: "Hold: Dictate")
                    shortcutPill(keys: ["⌥", k], label: "Voice Edit")
                    shortcutPill(keys: ["⇧", k], label: "Translate → EN")
                    shortcutPill(keys: [k, "␣"], label: "Lock")
                    shortcutPill(keys: ["Esc"], label: "Cancel")
                }
            }
        }
    }

    private func shortcutPill(keys: [String], label: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 3) {
                ForEach(keys, id: \.self) { key in
                    WFKeyCap(key, theme: theme, compact: true)
                }
            }
            Text(label)
                .font(.system(size: 10.5))
                .foregroundStyle(theme.textMuted)
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(theme.elevated).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(theme.border)))
    }

    // MARK: - 5. Audio, HUD & Appearance

    private var audioAppearanceSection: some View {
        settingsCard(title: "Audio, HUD & Appearance", subtitle: "Fine-tune microphone capture, floating dictation HUD, and interface theme.") {
            VStack(alignment: .leading, spacing: 12) {
                settingsRow("Microphone Input") {
                    HStack(spacing: 10) {
                        if state.isTestingMic {
                            WFLiveMiniMeter(levels: state.liveAudioLevels, color: theme.emerald, trackColor: theme.recessed, barCount: 12, height: 18)
                                .frame(width: 64)
                        }
                        Picker("", selection: $state.settings.preferredMicUID) {
                            Text("System Default").tag("")
                            ForEach(state.availableMicrophones, id: \.uid) { mic in
                                Text(mic.name).tag(mic.uid)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 210)
                        Button(state.isTestingMic ? "Stop" : "Test Mic") {
                            state.onToggleMicTest?()
                        }
                        .buttonStyle(WFGhostButtonStyle(theme: theme, compact: true))
                    }
                }

                settingsRow("Floating HUD Position") {
                    HStack(spacing: 8) {
                        Picker("", selection: $state.settings.hudPosition) {
                            ForEach(HUDPosition.allCases) { pos in
                                Text(pos.displayName).tag(pos)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 200)

                        Button("Preview Floating HUD") {
                            state.onShowHUDPreview?()
                        }
                        .buttonStyle(WFGhostButtonStyle(theme: theme, compact: true))
                    }
                }

                settingsRow("Theme Appearance") {
                    Picker("", selection: $state.settings.appearance) {
                        ForEach(AppearancePreference.allCases) { pref in
                            Text(pref.displayName).tag(pref)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 280)
                }

                Rectangle().fill(theme.border).frame(height: 1)

                toggleRow("Media Ducking", detail: "Quietly duck music/video volume while speaking.", isOn: $state.settings.mediaDuckingEnabled)
                toggleRow("Launch WiperFlow at Login", detail: "Automatically open WiperFlow when you log into macOS.", isOn: Binding(
                    get: { state.launchAtLoginEnabled },
                    set: { state.onSetLaunchAtLogin?($0) }
                ))
                toggleRow("Sound Cues", detail: "Play subtle start, stop, and completion audio feedback.", isOn: $state.settings.soundCuesEnabled)
                toggleRow("Restore Clipboard After Paste", detail: "Keep your previous clipboard contents untouched.", isOn: $state.settings.restoreClipboardEnabled)
                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Save Audio Recordings")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(theme.textPrimary)
                        Text("Keep local WAV backups (last 100) so you can play, download, or re-transcribe anytime.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(theme.textMuted)
                    }
                    Spacer()
                    Button("Open Folder") {
                        state.onOpenRecordingsFolder?()
                    }
                    .buttonStyle(WFGhostButtonStyle(theme: theme, compact: true))
                    Toggle("", isOn: $state.settings.saveAudioRecordings)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden()
                }
                toggleRow("Offline Fallback", detail: "Automatically fall back to local Apple/Whisper engines if cloud fails.", isOn: $state.settings.offlineFallbackEnabled)
            }
        }
    }

    // MARK: - 6. Permissions & Diagnostics

    private var permissionsDiagnosticsSection: some View {
        let p = state.permissions
        return settingsCard(title: "Permissions & Diagnostics", subtitle: "Live system access checks and whisper-server daemon status.") {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Button {
                        state.onRefreshPermissions?()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.clockwise").font(.system(size: 11))
                            Text("Re-check Permissions")
                        }
                    }
                    .buttonStyle(WFGhostButtonStyle(theme: theme, compact: true))

                    Spacer()

                    HStack(spacing: 7) {
                        WFStatusDot(color: state.whisperServerHealthy ? theme.emerald : theme.accent, size: 6)
                        Text("whisper-server: \(state.whisperServerHealthy ? "Running" : state.whisperServerStatus)")
                            .font(WFTheme.mono(size: 11))
                            .foregroundStyle(theme.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }

                    Button {
                        guard !isRestartingServer else { return }
                        isRestartingServer = true
                        Task {
                            await state.onRestartWhisperServer?()
                            isRestartingServer = false
                        }
                    } label: {
                        HStack(spacing: 5) {
                            if isRestartingServer { ProgressView().controlSize(.mini) }
                            Text("Restart Server")
                        }
                    }
                    .buttonStyle(WFAmberButtonStyle(theme: theme, compact: true))
                }

                VStack(spacing: 8) {
                    permissionRow("Accessibility", granted: p.accessibilityTrusted, actionTitle: "Grant") {
                        state.onRequestAccessibility?()
                    }
                    permissionRow("Input Monitoring", granted: p.listenEventsTrusted, actionTitle: "Grant") {
                        state.onRequestInputMonitoring?()
                    }
                    permissionRow("Global Hotkey Event Tap", granted: state.eventTapActive, statusLabel: state.eventTapActive ? "Active" : "Fallback — Grant Input", actionTitle: nil) {}
                    permissionRow("Post Events", granted: p.postEventsTrusted, actionTitle: "Open Settings") {
                        state.onOpenSystemSettingsPane?("accessibility")
                    }
                    permissionRow("Microphone", granted: p.microphoneStatus.lowercased() == "authorized" || p.microphoneStatus.lowercased() == "granted", statusLabel: p.microphoneStatus, actionTitle: "Open Settings") {
                        state.onOpenSystemSettingsPane?("microphone")
                    }
                    permissionRow("Speech Recognition", granted: p.speechStatus.lowercased() == "authorized" || p.speechStatus.lowercased() == "granted", statusLabel: p.speechStatus, actionTitle: "Open Settings") {
                        state.onOpenSystemSettingsPane?("speech")
                    }
                    permissionRow("Calendar", granted: p.calendarAuthorized, actionTitle: "Connect") {
                        Task { await state.onConnectCalendar?() }
                    }
                    permissionRow("Apple Intelligence", granted: p.appleIntelligenceAvailable || state.appleIntelligenceAvailable, statusLabel: (p.appleIntelligenceAvailable || state.appleIntelligenceAvailable) ? "Available" : "Unavailable", actionTitle: nil) {}
                }
            }
        }
    }

    private func permissionRow(_ title: String, granted: Bool, statusLabel: String? = nil, actionTitle: String?, action: @escaping () -> Void) -> some View {
        HStack {
            WFStatusDot(color: granted ? theme.emerald : theme.accent, size: 6)
            Text(title)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(theme.textPrimary)
            Spacer()
            WFEngineBadge(
                statusLabel ?? (granted ? "Granted" : "Needs Access"),
                theme: theme,
                tint: granted ? theme.emerald : theme.accent
            )
            if let actionTitle, !granted {
                Button(actionTitle, action: action)
                    .buttonStyle(WFGhostButtonStyle(theme: theme, compact: true))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 8).fill(theme.elevated).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(theme.border)))
    }

    // MARK: - 7. Software Updates

    private var updatesSection: some View {
        settingsCard(title: "Software Updates", subtitle: "Automatic SHA-256 verified updates directly from GitHub Releases.") {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text("WiperFlow v\(UpdateService.currentVersion)")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(theme.textPrimary)
                            if let update = state.availableUpdate {
                                WFEngineBadge("\(update.tagName) Ready", theme: theme, tint: theme.accent)
                            } else {
                                WFEngineBadge("Latest", theme: theme, tint: theme.emerald)
                            }
                        }
                        Text(state.updateStatusMessage ?? "Checks github.com/\(UpdateService.repoSlug) every 6 hours.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(theme.textMuted)
                    }
                    Spacer()

                    if state.isInstallingUpdate {
                        ProgressView(value: state.updateDownloadProgress)
                            .frame(width: 110)
                        Text("\(Int((state.updateDownloadProgress * 100).rounded()))%")
                            .font(WFTheme.mono(size: 10.5))
                            .foregroundStyle(theme.accent)
                            .frame(width: 34, alignment: .trailing)
                    } else if let update = state.availableUpdate {
                        Button("Install \(update.tagName) & Relaunch") {
                            Task { await state.onInstallUpdate?() }
                        }
                        .buttonStyle(WFAmberButtonStyle(theme: theme, compact: true))
                    } else {
                        Button {
                            Task { await state.onCheckForUpdates?(true) }
                        } label: {
                            HStack(spacing: 5) {
                                if state.isCheckingForUpdates { ProgressView().controlSize(.mini) }
                                Text("Check for Updates")
                            }
                        }
                        .buttonStyle(WFGhostButtonStyle(theme: theme, compact: true))
                        .disabled(state.isCheckingForUpdates)
                    }
                }

                if let update = state.availableUpdate, !update.releaseNotes.isEmpty {
                    Text(update.releaseNotes)
                        .font(.system(size: 11.5))
                        .foregroundStyle(theme.textSecondary)
                        .lineLimit(5)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 8).fill(theme.recessed).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(theme.border)))
                }

                toggleRow("Automatically Check for Updates", detail: "Quietly checks GitHub Releases every 6 hours in the background.", isOn: $state.settings.autoCheckUpdates)
            }
        }
    }

    // MARK: - 8. Migration & Coexistence

    private var migrationSection: some View {
        settingsCard(title: "Migration & Coexistence", subtitle: "Keep using Wispr Flow side-by-side or migrate all your personal data locally.") {
            VStack(alignment: .leading, spacing: 12) {
                if state.wisprFlowRunning {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(theme.accent)
                        Text("Wispr Flow is currently running. WiperFlow runs cleanly alongside it—just assign distinct hotkey triggers if both use Fn.")
                            .font(.system(size: 12.5))
                            .foregroundStyle(theme.textPrimary)
                    }
                    .padding(11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8).fill(theme.accentSoft).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(theme.accent.opacity(0.35))))
                }

                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(state.wisprFlowDatabaseFound ? "Wispr Flow database detected" : "No Wispr Flow database found")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(theme.textPrimary)
                        Text("One-click local import copies your dictionary, snippets, notes, and dictation history without modifying Wispr Flow.")
                            .font(.system(size: 12))
                            .foregroundStyle(theme.textMuted)
                    }
                    Spacer()

                    Button {
                        guard !isImportingWispr else { return }
                        isImportingWispr = true
                        Task {
                            let report = await state.onImportFromWisprFlow?()
                            lastImportReport = report
                            if let report {
                                state.showToast("Imported \(report.totalImported) items from Wispr Flow")
                            }
                            isImportingWispr = false
                        }
                    } label: {
                        HStack(spacing: 6) {
                            if isImportingWispr { ProgressView().controlSize(.mini) }
                            Text("Import Dictionary, Snippets, Notes & History")
                        }
                    }
                    .buttonStyle(WFAmberButtonStyle(theme: theme, compact: true))
                    .disabled(!state.wisprFlowDatabaseFound || isImportingWispr)
                }

                if let report = lastImportReport {
                    HStack(spacing: 12) {
                        WFEngineBadge("\(report.dictionaryImported) terms", theme: theme, tint: theme.emerald)
                        WFEngineBadge("\(report.snippetsImported) snippets", theme: theme, tint: theme.emerald)
                        WFEngineBadge("\(report.notesImported) notes", theme: theme, tint: theme.emerald)
                        WFEngineBadge("\(report.historyImported) dictations", theme: theme, tint: theme.emerald)
                    }
                }
            }
        }
    }

    // MARK: - Helpers

    private func settingsCard<Content: View>(title: String, subtitle: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(WFTheme.editorialSerif(size: 20, weight: .medium))
                    .foregroundStyle(theme.textPrimary)
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(theme.textMuted)
            }
            Rectangle().fill(theme.border).frame(height: 1)
            content()
        }
        .wfCard(theme: theme, cornerRadius: 12, padding: 18)
    }

    private func settingsRow<Control: View>(_ label: String, @ViewBuilder control: () -> Control) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(theme.textPrimary)
            Spacer()
            control()
        }
    }

    private func toggleRow(_ title: String, detail: String, isOn: Binding<Bool>) -> some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(theme.textPrimary)
                Text(detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.textMuted)
            }
            Spacer()
            Toggle("", isOn: isOn)
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
        }
    }

    private func refreshKeychainStatus() {
        var found: Set<KeychainService.KeyName> = []
        for key in KeychainService.KeyName.allCases {
            if state.onHasAPIKey?(key) == true {
                found.insert(key)
            }
        }
        savedKeys = found
    }

    private static func currentAppleFnUsageType() -> Int? {
        guard let domain = UserDefaults(suiteName: "com.apple.HIToolbox"),
              domain.object(forKey: "AppleFnUsageType") != nil else {
            return nil
        }
        return domain.integer(forKey: "AppleFnUsageType")
    }

    private static func disableGlobeKeyPopup() {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
        proc.arguments = ["write", "com.apple.HIToolbox", "AppleFnUsageType", "-int", "0"]
        try? proc.run()
        proc.waitUntilExit()
    }
}
