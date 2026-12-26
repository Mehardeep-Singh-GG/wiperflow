import SwiftUI

// MARK: - Style Profiles View

public struct StyleView: View {
    @Bindable public var state: CoordinatorState
    @Environment(\.colorScheme) private var systemScheme

    @State private var showCreateProfile = false
    @State private var newName = ""
    @State private var newKeywords = ""
    @State private var newBundles = ""
    @State private var newFormality: FormalityLevel = .balanced
    @State private var newPreferredMode: PreferredSpeedMode = .inherit
    @State private var newInstructions = ""

    public init(state: CoordinatorState) {
        self.state = state
    }

    private var theme: WFTheme {
        WFTheme.resolve(state.settings.appearance, systemScheme: systemScheme)
    }

    public var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Style Profiles")
                            .font(WFTheme.editorialSerif(size: 30, weight: .medium))
                            .foregroundStyle(theme.textPrimary)
                        Text("Automatically adapt tone, punctuation, and formatting based on the active Mac app.")
                            .font(.system(size: 13))
                            .foregroundStyle(theme.textMuted)
                    }
                    Spacer()
                    Button {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                            showCreateProfile.toggle()
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: showCreateProfile ? "xmark" : "plus")
                                .font(.system(size: 11, weight: .bold))
                            Text(showCreateProfile ? "Close" : "New Profile")
                        }
                    }
                    .buttonStyle(WFAmberButtonStyle(theme: theme, compact: true))
                }

                if showCreateProfile {
                    createProfileCard
                        .transition(.opacity.combined(with: .offset(y: -6)))
                }

                LazyVStack(spacing: 14) {
                    ForEach(state.styleProfiles) { profile in
                        StyleProfileCard(profile: profile, theme: theme) { updated in
                            state.onSaveStyleProfile?(updated)
                            state.showToast("Saved style profile \"\(updated.name)\"")
                        } onDelete: {
                            state.onDeleteStyleProfile?(profile.id)
                        }
                    }
                }
            }
            .padding(.horizontal, 26)
            .padding(.vertical, 24)
        }
    }

    private var createProfileCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            WFSectionLabel("Create Custom App Profile", theme: theme)

            HStack(spacing: 10) {
                TextField("Profile name (e.g. Investor Updates)", text: $newName)
                    .textFieldStyle(.plain)
                    .foregroundStyle(theme.textPrimary)
                    .padding(9)
                    .background(RoundedRectangle(cornerRadius: 8).fill(theme.elevated).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(theme.border)))

                Picker("Formality", selection: $newFormality) {
                    ForEach(FormalityLevel.allCases) { level in
                        Text(level.rawValue).tag(level)
                    }
                }
                .labelsHidden()
                .frame(width: 140)

                Picker("Mode", selection: $newPreferredMode) {
                    ForEach(PreferredSpeedMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .labelsHidden()
                .frame(width: 165)
            }

            HStack(spacing: 10) {
                TextField("App keywords (comma-separated, e.g. notion, linear)", text: $newKeywords)
                    .textFieldStyle(.plain)
                    .foregroundStyle(theme.textPrimary)
                    .padding(9)
                    .background(RoundedRectangle(cornerRadius: 8).fill(theme.elevated).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(theme.border)))

                TextField("Bundle IDs (optional, e.g. com.apple.mail)", text: $newBundles)
                    .textFieldStyle(.plain)
                    .foregroundStyle(theme.textPrimary)
                    .padding(9)
                    .background(RoundedRectangle(cornerRadius: 8).fill(theme.elevated).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(theme.border)))
            }

            TextEditor(text: $newInstructions)
                .font(.system(size: 12.5))
                .foregroundStyle(theme.textPrimary)
                .scrollContentBackground(.hidden)
                .padding(8)
                .frame(height: 64)
                .background(RoundedRectangle(cornerRadius: 8).fill(theme.elevated).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(theme.border)))
                .overlay(alignment: .topLeading) {
                    if newInstructions.isEmpty {
                        Text("Custom instructions for the LLM cleanup pass…")
                            .font(.system(size: 12.5))
                            .foregroundStyle(theme.textMuted)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 12)
                            .allowsHitTesting(false)
                    }
                }

            HStack {
                Spacer()
                Button("Create Profile") {
                    let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !name.isEmpty else { return }
                    let keywords = newKeywords.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                    let bundles = newBundles.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                    let profile = StyleProfile(
                        name: name,
                        matchBundleIDs: bundles,
                        matchAppKeywords: keywords,
                        formality: newFormality,
                        customInstructions: newInstructions.trimmingCharacters(in: .whitespacesAndNewlines),
                        preferredMode: newPreferredMode
                    )
                    state.onSaveStyleProfile?(profile)
                    state.showToast("Created style profile \"\(profile.name)\"")
                    newName = ""
                    newKeywords = ""
                    newBundles = ""
                    newPreferredMode = .inherit
                    newInstructions = ""
                    showCreateProfile = false
                }
                .buttonStyle(WFAmberButtonStyle(theme: theme, compact: true))
                .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .wfCard(theme: theme, cornerRadius: 12, padding: 16)
    }
}

private struct StyleProfileCard: View {
    let profile: StyleProfile
    let theme: WFTheme
    let onSave: (StyleProfile) -> Void
    let onDelete: () -> Void

    @State private var draft: StyleProfile
    @State private var isDirty = false

    init(profile: StyleProfile, theme: WFTheme, onSave: @escaping (StyleProfile) -> Void, onDelete: @escaping () -> Void) {
        self.profile = profile
        self.theme = theme
        self.onSave = onSave
        self.onDelete = onDelete
        _draft = State(initialValue: profile)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 10) {
                Toggle("", isOn: Binding(
                    get: { draft.isEnabled },
                    set: { draft.isEnabled = $0; isDirty = true }
                ))
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()

                Text(draft.name)
                    .font(WFTheme.editorialSerif(size: 19, weight: .medium))
                    .foregroundStyle(theme.textPrimary)

                if draft.isDefault {
                    WFEngineBadge("DEFAULT", theme: theme, tint: theme.accent)
                }

                Spacer()

                Picker("Mode", selection: Binding(
                    get: { draft.preferredMode },
                    set: { draft.preferredMode = $0; isDirty = true }
                )) {
                    ForEach(PreferredSpeedMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .labelsHidden()
                .frame(width: 150)

                Picker("Formality", selection: Binding(
                    get: { draft.formality },
                    set: { draft.formality = $0; isDirty = true }
                )) {
                    ForEach(FormalityLevel.allCases) { level in
                        Text(level.rawValue).tag(level)
                    }
                }
                .labelsHidden()
                .frame(width: 126)

                if isDirty {
                    Button("Save") {
                        onSave(draft)
                        isDirty = false
                    }
                    .buttonStyle(WFAmberButtonStyle(theme: theme, compact: true))
                }

                if !draft.isDefault {
                    Button(action: onDelete) {
                        Image(systemName: "trash")
                            .font(.system(size: 11.5))
                            .foregroundStyle(theme.textMuted)
                            .frame(width: 26, height: 26)
                    }
                    .buttonStyle(.plain)
                }
            }

            if !draft.matchAppKeywords.isEmpty || !draft.matchBundleIDs.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(draft.matchAppKeywords, id: \.self) { kw in
                            WFEngineBadge(kw, theme: theme)
                        }
                        ForEach(draft.matchBundleIDs.prefix(3), id: \.self) { bundle in
                            WFEngineBadge(bundle, theme: theme, tint: theme.purple)
                        }
                    }
                }
            }

            // Toggles strip
            HStack(spacing: 16) {
                toggleChip("Allow Emojis", isOn: $draft.allowEmojis)
                toggleChip("Preserve Hinglish", isOn: $draft.preserveCodeSwitching)
                toggleChip("Strip Fillers", isOn: $draft.removeFillers)
                toggleChip("Auto-Punctuate", isOn: $draft.autoPunctuate)
                Spacer()
            }

            // Instructions Editor
            TextEditor(text: Binding(
                get: { draft.customInstructions },
                set: { draft.customInstructions = $0; isDirty = true }
            ))
            .font(.system(size: 12.5))
            .foregroundStyle(theme.textPrimary)
            .scrollContentBackground(.hidden)
            .padding(8)
            .frame(height: 58)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(theme.elevated)
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(theme.border, lineWidth: 1))
            )
        }
        .wfCard(theme: theme, cornerRadius: 12, padding: 16)
        .onChange(of: profile) { _, updated in
            if !isDirty {
                draft = updated
            }
        }
    }

    private func toggleChip(_ title: String, isOn: Binding<Bool>) -> some View {
        Button {
            isOn.wrappedValue.toggle()
            isDirty = true
        } label: {
            HStack(spacing: 5) {
                Image(systemName: isOn.wrappedValue ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 11))
                    .foregroundStyle(isOn.wrappedValue ? theme.emerald : theme.textMuted)
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(isOn.wrappedValue ? theme.textPrimary : theme.textMuted)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                Capsule(style: .continuous)
                    .fill(isOn.wrappedValue ? theme.emeraldSoft : theme.elevated)
                    .overlay(Capsule(style: .continuous).strokeBorder(isOn.wrappedValue ? theme.emerald.opacity(0.3) : theme.border, lineWidth: 1))
            )
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Transforms View

public struct TransformsView: View {
    @Bindable public var state: CoordinatorState
    @Environment(\.colorScheme) private var systemScheme

    @State private var selectedPresetID: UUID? = nil
    @State private var showCreatePreset = false
    @State private var newName = ""
    @State private var newCategory = "Custom"
    @State private var newIcon = "wand.and.stars"
    @State private var newPrompt = ""

    public init(state: CoordinatorState) {
        self.state = state
    }

    private var theme: WFTheme {
        WFTheme.resolve(state.settings.appearance, systemScheme: systemScheme)
    }

    private var selectedPreset: TransformPreset? {
        if let id = selectedPresetID, let match = state.transformPresets.first(where: { $0.id == id }) {
            return match
        }
        return state.transformPresets.first
    }

    public var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 20) {
                // Header
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("AI Transforms")
                            .font(WFTheme.editorialSerif(size: 30, weight: .medium))
                            .foregroundStyle(theme.textPrimary)
                        Text("One-click voice & text rewrites powered by \(state.settings.llmProvider.shortName).")
                            .font(.system(size: 13))
                            .foregroundStyle(theme.textMuted)
                    }
                    Spacer()
                    Button {
                        showCreatePreset = true
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "plus")
                                .font(.system(size: 11, weight: .bold))
                            Text("New Transform")
                        }
                    }
                    .buttonStyle(WFAmberButtonStyle(theme: theme, compact: true))
                }

                // Preset Grid
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 12)], spacing: 12) {
                    ForEach(state.transformPresets) { preset in
                        let isSelected = selectedPreset?.id == preset.id
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .fill(isSelected ? theme.accentSoft : theme.elevated)
                                        .frame(width: 28, height: 28)
                                    Image(systemName: preset.iconName)
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(isSelected ? theme.accent : theme.textSecondary)
                                }
                                Spacer()
                                WFEngineBadge(preset.category, theme: theme, tint: isSelected ? theme.accent : nil)
                                if !preset.isBuiltIn {
                                    Button {
                                        state.onDeleteTransformPreset?(preset.id)
                                        if selectedPresetID == preset.id { selectedPresetID = nil }
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(theme.textMuted)
                                            .frame(width: 22, height: 22)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }

                            Text(preset.name)
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(theme.textPrimary)
                                .lineLimit(1)

                            Text(preset.promptTemplate)
                                .font(.system(size: 11.5))
                                .foregroundStyle(theme.textMuted)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(theme.surface)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(isSelected ? theme.accent : theme.border, lineWidth: isSelected ? 1.5 : 1)
                                )
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .onTapGesture {
                            selectedPresetID = preset.id
                        }
                    }
                }

                // Live Interactive Transform Sandbox
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            WFSectionLabel("Live Interactive Sandbox", theme: theme)
                            Text("Selected preset: \(selectedPreset?.name ?? "None")")
                                .font(.system(size: 12))
                                .foregroundStyle(theme.textMuted)
                        }
                        Spacer()

                        Button {
                            let sample = state.lastCleanedText.isEmpty ? (state.dictations.first?.cleanedText ?? "") : state.lastCleanedText
                            if sample.isEmpty {
                                state.showToast("No recent dictation found — paste text into the box")
                            } else {
                                state.transformSandboxInput = sample
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "arrow.down.left.circle")
                                    .font(.system(size: 11))
                                Text("Load Last Dictation")
                            }
                        }
                        .buttonStyle(WFGhostButtonStyle(theme: theme, compact: true))

                        Button {
                            guard let preset = selectedPreset, !state.isRunningTransform else { return }
                            let input = state.transformSandboxInput.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !input.isEmpty else { return }
                            state.isRunningTransform = true
                            Task {
                                let out = await state.onRunTransform?(input, preset) ?? "Transform engine not connected."
                                state.transformSandboxOutput = out
                                state.isRunningTransform = false
                            }
                        } label: {
                            HStack(spacing: 6) {
                                if state.isRunningTransform {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Image(systemName: "play.fill")
                                        .font(.system(size: 10.5))
                                }
                                Text(state.isRunningTransform ? "Running…" : "Run Transform")
                            }
                        }
                        .buttonStyle(WFAmberButtonStyle(theme: theme, compact: true))
                        .disabled(selectedPreset == nil || state.transformSandboxInput.trimmingCharacters(in: .whitespaces).isEmpty || state.isRunningTransform)
                    }

                    HStack(alignment: .top, spacing: 14) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("INPUT TEXT")
                                .font(WFTheme.mono(size: 9.5, weight: .semibold))
                                .foregroundStyle(theme.textMuted)
                            TextEditor(text: $state.transformSandboxInput)
                                .font(.system(size: 13))
                                .foregroundStyle(theme.textPrimary)
                                .scrollContentBackground(.hidden)
                                .padding(10)
                                .frame(minHeight: 150)
                                .background(RoundedRectangle(cornerRadius: 9).fill(theme.elevated).overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(theme.border)))
                        }
                        .frame(maxWidth: .infinity)

                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("OUTPUT")
                                    .font(WFTheme.mono(size: 9.5, weight: .semibold))
                                    .foregroundStyle(theme.emerald)
                                Spacer()
                                if !state.transformSandboxOutput.isEmpty {
                                    Button {
                                        WFClipboard.copy(state.transformSandboxOutput)
                                        state.showToast("Copied transformed text")
                                    } label: {
                                        HStack(spacing: 4) {
                                            Image(systemName: "doc.on.doc").font(.system(size: 10))
                                            Text("Copy")
                                        }
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(theme.accent)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }

                            ScrollView {
                                Text(state.transformSandboxOutput.isEmpty ? "Transformed output will appear here." : state.transformSandboxOutput)
                                    .font(.system(size: 13))
                                    .foregroundStyle(state.transformSandboxOutput.isEmpty ? theme.textMuted : theme.textPrimary)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(10)
                            }
                            .frame(minHeight: 150)
                            .background(RoundedRectangle(cornerRadius: 9).fill(theme.canvas).overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(theme.border)))
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .wfCard(theme: theme, cornerRadius: 12, padding: 18)
            }
            .padding(.horizontal, 26)
            .padding(.vertical, 24)
        }
        .sheet(isPresented: $showCreatePreset) {
            VStack(alignment: .leading, spacing: 14) {
                Text("New Custom Transform")
                    .font(WFTheme.editorialSerif(size: 22, weight: .medium))
                    .foregroundStyle(theme.textPrimary)

                HStack(spacing: 10) {
                    TextField("Preset name", text: $newName)
                        .textFieldStyle(.plain)
                        .padding(9)
                        .background(RoundedRectangle(cornerRadius: 8).fill(theme.surface).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(theme.border)))
                    TextField("Category", text: $newCategory)
                        .textFieldStyle(.plain)
                        .padding(9)
                        .frame(width: 120)
                        .background(RoundedRectangle(cornerRadius: 8).fill(theme.surface).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(theme.border)))
                }

                TextField("SF Symbol (e.g. wand.and.stars, doc.text, terminal)", text: $newIcon)
                    .textFieldStyle(.plain)
                    .padding(9)
                    .background(RoundedRectangle(cornerRadius: 8).fill(theme.surface).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(theme.border)))

                TextEditor(text: $newPrompt)
                    .font(.system(size: 13))
                    .foregroundStyle(theme.textPrimary)
                    .scrollContentBackground(.hidden)
                    .padding(9)
                    .frame(height: 110)
                    .background(RoundedRectangle(cornerRadius: 8).fill(theme.surface).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(theme.border)))

                HStack {
                    Spacer()
                    Button("Cancel") { showCreatePreset = false }
                        .buttonStyle(WFGhostButtonStyle(theme: theme, compact: true))
                    Button("Create Transform") {
                        let n = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                        let p = newPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !n.isEmpty, !p.isEmpty else { return }
                        let preset = TransformPreset(
                            name: n,
                            iconName: newIcon.trimmingCharacters(in: .whitespaces).isEmpty ? "wand.and.stars" : newIcon.trimmingCharacters(in: .whitespaces),
                            category: newCategory.isEmpty ? "Custom" : newCategory,
                            promptTemplate: p,
                            isBuiltIn: false
                        )
                        state.onSaveTransformPreset?(preset)
                        selectedPresetID = preset.id
                        newName = ""
                        newPrompt = ""
                        showCreatePreset = false
                        state.showToast("Created transform \"\(preset.name)\"")
                    }
                    .buttonStyle(WFAmberButtonStyle(theme: theme, compact: true))
                }
            }
            .padding(22)
            .frame(width: 440)
            .background(theme.canvas)
        }
    }
}
