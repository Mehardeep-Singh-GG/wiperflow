import SwiftUI

// MARK: - Dictionary View

public struct DictionaryView: View {
    @Bindable public var state: CoordinatorState
    @Environment(\.colorScheme) private var systemScheme

    @State private var newPhrase = ""
    @State private var newReplacement = ""
    @State private var filterMode: DictFilter = .all
    @State private var editingEntryID: UUID? = nil
    @State private var editPhrase = ""
    @State private var editReplacement = ""
    @State private var isImporting = false

    private enum DictFilter: String, CaseIterable {
        case all = "All"
        case starred = "Starred"
        case autoLearned = "Auto-Learned"
    }

    public init(state: CoordinatorState) {
        self.state = state
    }

    private var theme: WFTheme {
        WFTheme.resolve(state.settings.appearance, systemScheme: systemScheme)
    }

    private var filteredEntries: [DictionaryEntry] {
        let q = state.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return state.dictionaryEntries.filter { entry in
            switch filterMode {
            case .all: break
            case .starred: if !entry.isStarred { return false }
            case .autoLearned: if !entry.isAutoLearned { return false }
            }
            if q.isEmpty { return true }
            return entry.phrase.lowercased().contains(q)
                || entry.replacement.lowercased().contains(q)
                || entry.source.lowercased().contains(q)
        }
    }

    public var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 18) {
                // Header
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Dictionary")
                            .font(WFTheme.editorialSerif(size: 30, weight: .medium))
                            .foregroundStyle(theme.textPrimary)
                        Text("Teach WiperFlow exact spellings for names, brands, Hinglish terms, and technical identifiers.")
                            .font(.system(size: 13))
                            .foregroundStyle(theme.textMuted)
                    }
                    Spacer()

                    if state.wisprFlowDatabaseFound {
                        Button {
                            guard !isImporting else { return }
                            isImporting = true
                            Task {
                                if let report = await state.onImportFromWisprFlow?() {
                                    state.showToast("Imported \(report.dictionaryImported) terms from Wispr Flow")
                                }
                                isImporting = false
                            }
                        } label: {
                            HStack(spacing: 6) {
                                if isImporting {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Image(systemName: "arrow.down.doc")
                                        .font(.system(size: 11))
                                }
                                Text("Import from Wispr Flow")
                            }
                        }
                        .buttonStyle(WFGhostButtonStyle(theme: theme, compact: true))
                    }
                }

                // Add Form
                HStack(spacing: 10) {
                    TextField("Spoken phrase / mishearing (e.g. wiper flow)", text: $newPhrase)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .foregroundStyle(theme.textPrimary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 8).fill(theme.elevated).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(theme.border)))

                    Image(systemName: "arrow.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(theme.textMuted)

                    TextField("Exact replacement (e.g. WiperFlow)", text: $newReplacement)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .foregroundStyle(theme.textPrimary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 8).fill(theme.elevated).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(theme.border)))
                        .onSubmit(addEntry)

                    Button(action: addEntry) {
                        HStack(spacing: 5) {
                            Image(systemName: "plus")
                                .font(.system(size: 11, weight: .bold))
                            Text("Add Term")
                        }
                    }
                    .buttonStyle(WFAmberButtonStyle(theme: theme, compact: true))
                    .disabled(newPhrase.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .wfCard(theme: theme, cornerRadius: 12, padding: 14)

                // Filter Pills
                HStack(spacing: 8) {
                    ForEach(DictFilter.allCases, id: \.self) { mode in
                        Button {
                            filterMode = mode
                        } label: {
                            Text(mode.rawValue)
                                .font(.system(size: 12, weight: filterMode == mode ? .semibold : .medium))
                                .foregroundStyle(filterMode == mode ? theme.accentText : theme.textSecondary)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 5)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(filterMode == mode ? theme.accent : theme.surface)
                                        .overlay(Capsule(style: .continuous).strokeBorder(filterMode == mode ? Color.clear : theme.border, lineWidth: 1))
                                )
                        }
                        .buttonStyle(.plain)
                    }

                    Spacer()
                    Text("\(filteredEntries.count) entries")
                        .font(WFTheme.mono(size: 11))
                        .foregroundStyle(theme.textMuted)
                }

                // Entries List
                if filteredEntries.isEmpty {
                    WFEmptyStateView(
                        icon: "character.book.closed",
                        title: "No dictionary terms found",
                        subtitle: "Add custom vocabulary above or import your existing Wispr Flow dictionary in one click.",
                        theme: theme
                    )
                    .frame(maxWidth: .infinity)
                    .wfCard(theme: theme, cornerRadius: 12, padding: 12)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(filteredEntries.enumerated()), id: \.element.id) { idx, entry in
                            dictionaryRow(entry)
                            if idx < filteredEntries.count - 1 {
                                Rectangle().fill(theme.border).frame(height: 1).padding(.horizontal, 14)
                            }
                        }
                    }
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(theme.surface)
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(theme.border, lineWidth: 1))
                    )
                }
            }
            .padding(.horizontal, 26)
            .padding(.vertical, 24)
        }
    }

    private func dictionaryRow(_ entry: DictionaryEntry) -> some View {
        let isEditing = editingEntryID == entry.id

        return HStack(spacing: 12) {
            Button {
                var updated = entry
                updated.isStarred.toggle()
                updated.modifiedAt = Date()
                state.onSaveDictionaryEntry?(updated)
            } label: {
                Image(systemName: entry.isStarred ? "star.fill" : "star")
                    .font(.system(size: 12.5))
                    .foregroundStyle(entry.isStarred ? theme.accent : theme.textMuted)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)

            if isEditing {
                TextField("Phrase", text: $editPhrase)
                    .textFieldStyle(.plain)
                    .padding(6)
                    .background(RoundedRectangle(cornerRadius: 6).fill(theme.elevated).overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(theme.border)))
                Image(systemName: "arrow.right")
                    .font(.system(size: 10))
                    .foregroundStyle(theme.textMuted)
                TextField("Replacement", text: $editReplacement)
                    .textFieldStyle(.plain)
                    .padding(6)
                    .background(RoundedRectangle(cornerRadius: 6).fill(theme.elevated).overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(theme.border)))
                Button("Save") {
                    var updated = entry
                    updated.phrase = editPhrase.trimmingCharacters(in: .whitespacesAndNewlines)
                    updated.replacement = editReplacement.trimmingCharacters(in: .whitespacesAndNewlines)
                    if updated.replacement.isEmpty { updated.replacement = updated.phrase }
                    updated.modifiedAt = Date()
                    if !updated.phrase.isEmpty {
                        state.onSaveDictionaryEntry?(updated)
                    }
                    editingEntryID = nil
                }
                .buttonStyle(WFAmberButtonStyle(theme: theme, compact: true))
                Button("Cancel") {
                    editingEntryID = nil
                }
                .buttonStyle(WFGhostButtonStyle(theme: theme, compact: true))
            } else {
                HStack(spacing: 8) {
                    Text(entry.phrase)
                        .font(.system(size: 13))
                        .foregroundStyle(theme.textSecondary)
                    Image(systemName: "arrow.right")
                        .font(.system(size: 10))
                        .foregroundStyle(theme.textMuted)
                    Text(entry.replacement)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.textPrimary)
                }

                Spacer()

                WFEngineBadge(
                    entry.source,
                    theme: theme,
                    tint: entry.source == "wispr_import" ? theme.purple : (entry.source == "auto" ? theme.emerald : nil)
                )

                if entry.frequencyUsed > 0 {
                    Text("\(entry.frequencyUsed)×")
                        .font(WFTheme.mono(size: 10.5))
                        .foregroundStyle(theme.textMuted)
                        .frame(width: 34, alignment: .trailing)
                }

                Button {
                    editPhrase = entry.phrase
                    editReplacement = entry.replacement
                    editingEntryID = entry.id
                } label: {
                    Image(systemName: "pencil")
                        .font(.system(size: 11.5))
                        .foregroundStyle(theme.textMuted)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)

                Button {
                    state.onDeleteDictionaryEntry?(entry.id)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 11.5))
                        .foregroundStyle(theme.textMuted)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func addEntry() {
        let p = newPhrase.trimmingCharacters(in: .whitespacesAndNewlines)
        let r = newReplacement.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !p.isEmpty else { return }
        let entry = DictionaryEntry(phrase: p, replacement: r.isEmpty ? p : r, source: "manual")
        state.onSaveDictionaryEntry?(entry)
        newPhrase = ""
        newReplacement = ""
        state.showToast("Saved dictionary term \"\(entry.replacement)\"")
    }
}

// MARK: - Snippets View

public struct SnippetsView: View {
    @Bindable public var state: CoordinatorState
    @Environment(\.colorScheme) private var systemScheme

    @State private var trigger = ""
    @State private var expansion = ""
    @State private var category = "General"

    private let dynamicTokens = ["{date}", "{time}", "{datetime}", "{clipboard}", "{selected}", "{app}"]

    public init(state: CoordinatorState) {
        self.state = state
    }

    private var theme: WFTheme {
        WFTheme.resolve(state.settings.appearance, systemScheme: systemScheme)
    }

    private var livePreview: String {
        let source = expansion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty else { return "Your real-time expanded snippet will appear here." }
        let dateFmt = DateFormatter()
        dateFmt.dateStyle = .medium
        let timeFmt = DateFormatter()
        timeFmt.timeStyle = .short
        let now = Date()
        return source
            .replacingOccurrences(of: "{date}", with: dateFmt.string(from: now))
            .replacingOccurrences(of: "{time}", with: timeFmt.string(from: now))
            .replacingOccurrences(of: "{datetime}", with: "\(dateFmt.string(from: now)) \(timeFmt.string(from: now))")
            .replacingOccurrences(of: "{clipboard}", with: "‹clipboard contents›")
            .replacingOccurrences(of: "{selected}", with: "‹selected text›")
            .replacingOccurrences(of: "{app}", with: state.activeTargetAppName.isEmpty ? "Cursor" : state.activeTargetAppName)
    }

    public var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Snippets")
                        .font(WFTheme.editorialSerif(size: 30, weight: .medium))
                        .foregroundStyle(theme.textPrimary)
                    Text("Say a short spoken trigger to expand full templates with dynamic live variables.")
                        .font(.system(size: 13))
                        .foregroundStyle(theme.textMuted)
                }

                // Creator Editor
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 5) {
                            WFSectionLabel("Spoken Trigger", theme: theme)
                            TextField("e.g. my calendar link", text: $trigger)
                                .textFieldStyle(.plain)
                                .font(.system(size: 13))
                                .foregroundStyle(theme.textPrimary)
                                .padding(9)
                                .background(RoundedRectangle(cornerRadius: 8).fill(theme.elevated).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(theme.border)))
                        }
                        .frame(maxWidth: .infinity)

                        VStack(alignment: .leading, spacing: 5) {
                            WFSectionLabel("Category", theme: theme)
                            TextField("General", text: $category)
                                .textFieldStyle(.plain)
                                .font(.system(size: 13))
                                .foregroundStyle(theme.textPrimary)
                                .padding(9)
                                .background(RoundedRectangle(cornerRadius: 8).fill(theme.elevated).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(theme.border)))
                        }
                        .frame(width: 160)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            WFSectionLabel("Expansion Template", theme: theme)
                            Spacer()
                            HStack(spacing: 5) {
                                ForEach(dynamicTokens, id: \.self) { token in
                                    Button {
                                        expansion += (expansion.isEmpty || expansion.hasSuffix(" ") ? "" : " ") + token
                                    } label: {
                                        Text(token)
                                            .font(WFTheme.mono(size: 10, weight: .semibold))
                                            .foregroundStyle(theme.accent)
                                            .padding(.horizontal, 6.5)
                                            .padding(.vertical, 3)
                                            .background(
                                                Capsule(style: .continuous)
                                                    .fill(theme.accentSoft)
                                                    .overlay(Capsule(style: .continuous).strokeBorder(theme.accent.opacity(0.28), lineWidth: 1))
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }

                        TextEditor(text: $expansion)
                            .font(.system(size: 13))
                            .foregroundStyle(theme.textPrimary)
                            .scrollContentBackground(.hidden)
                            .padding(8)
                            .frame(height: 76)
                            .background(RoundedRectangle(cornerRadius: 8).fill(theme.elevated).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(theme.border)))
                    }

                    // Live Preview Box
                    HStack(alignment: .top, spacing: 8) {
                        Text("PREVIEW")
                            .font(WFTheme.mono(size: 9.5, weight: .semibold))
                            .foregroundStyle(theme.emerald)
                            .padding(.top, 2)
                        Text(livePreview)
                            .font(.system(size: 12.5))
                            .foregroundStyle(expansion.isEmpty ? theme.textMuted : theme.textSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button(action: addSnippet) {
                            HStack(spacing: 5) {
                                Image(systemName: "plus")
                                    .font(.system(size: 11, weight: .bold))
                                Text("Save Snippet")
                            }
                        }
                        .buttonStyle(WFAmberButtonStyle(theme: theme, compact: true))
                        .disabled(trigger.trimmingCharacters(in: .whitespaces).isEmpty || expansion.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 8).fill(theme.canvas).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(theme.border)))
                }
                .wfCard(theme: theme, cornerRadius: 12, padding: 16)

                // Saved Snippets List
                if state.snippets.isEmpty {
                    WFEmptyStateView(
                        icon: "scissors",
                        title: "No snippets yet",
                        subtitle: "Create reusable voice expansions for emails, dates, signatures, and prompts.",
                        theme: theme
                    )
                    .frame(maxWidth: .infinity)
                    .wfCard(theme: theme, cornerRadius: 12, padding: 12)
                } else {
                    VStack(spacing: 10) {
                        ForEach(state.snippets) { snippet in
                            HStack(alignment: .top, spacing: 14) {
                                Toggle("", isOn: Binding(
                                    get: { snippet.isEnabled },
                                    set: { newVal in
                                        var updated = snippet
                                        updated.isEnabled = newVal
                                        updated.modifiedAt = Date()
                                        state.onSaveSnippet?(updated)
                                    }
                                ))
                                .toggleStyle(.switch)
                                .controlSize(.small)
                                .labelsHidden()

                                VStack(alignment: .leading, spacing: 5) {
                                    HStack(spacing: 8) {
                                        Text(snippet.trigger)
                                            .font(WFTheme.mono(size: 12.5, weight: .semibold))
                                            .foregroundStyle(theme.accent)
                                        WFEngineBadge(snippet.category, theme: theme)
                                        if snippet.usageCount > 0 {
                                            Text("\(snippet.usageCount) uses")
                                                .font(WFTheme.mono(size: 10))
                                                .foregroundStyle(theme.textMuted)
                                        }
                                    }
                                    Text(snippet.expansion)
                                        .font(.system(size: 13))
                                        .foregroundStyle(snippet.isEnabled ? theme.textPrimary : theme.textMuted)
                                        .textSelection(.enabled)
                                }

                                Spacer()

                                Button {
                                    state.onDeleteSnippet?(snippet.id)
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(theme.textMuted)
                                        .frame(width: 26, height: 26)
                                }
                                .buttonStyle(.plain)
                            }
                            .wfCard(theme: theme, cornerRadius: 11, padding: 14)
                        }
                    }
                }
            }
            .padding(.horizontal, 26)
            .padding(.vertical, 24)
        }
    }

    private func addSnippet() {
        let t = trigger.trimmingCharacters(in: .whitespacesAndNewlines)
        let e = expansion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !e.isEmpty else { return }
        let entry = SnippetEntry(trigger: t, expansion: e, category: category.isEmpty ? "General" : category)
        state.onSaveSnippet?(entry)
        trigger = ""
        expansion = ""
        state.showToast("Saved snippet \"\(entry.trigger)\"")
    }
}
