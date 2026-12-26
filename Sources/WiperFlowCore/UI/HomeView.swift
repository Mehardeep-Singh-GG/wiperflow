import SwiftUI

public struct HomeView: View {
    @Bindable public var state: CoordinatorState
    @Environment(\.colorScheme) private var systemScheme

    @State private var notetakerFilter: NotetakerFilter = .today
    @State private var showHowItWorks = false
    @State private var showSearchField = false
    @State private var expandedRawIDs: Set<UUID> = []
    @State private var copiedID: UUID?
    @State private var hoveredRowID: UUID?
    @State private var dictionaryQuickAddTarget: DictationRecord?
    @State private var quickPhrase = ""
    @State private var quickReplacement = ""
    @FocusState private var searchFocused: Bool

    private enum NotetakerFilter: String, CaseIterable, Identifiable {
        case today = "Today"
        case past = "Past"
        var id: String { rawValue }
    }

    public init(state: CoordinatorState) {
        self.state = state
    }

    private var theme: WFTheme {
        WFTheme.resolve(state.settings.appearance, systemScheme: systemScheme)
    }

    private var permissionsReady: Bool {
        state.permissions.accessibilityTrusted && state.eventTapActive
    }

    public var body: some View {
        HStack(spacing: 0) {
            // Primary Center Column
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 22) {
                    Text("Welcome back, \(state.settings.userName)")
                        .font(.system(size: 27, weight: .semibold))
                        .tracking(-0.3)
                        .foregroundStyle(theme.textPrimary)

                    if !permissionsReady {
                        quietPermissionStrip
                    }

                    atmosphericHeroBanner
                    if state.installedModels.filter({ $0.isInstalled && !$0.isVAD }).isEmpty {
                        firstRunModelSetupCard
                    }
                    notetakerQuickCard
                    historySection
                }
                .padding(.horizontal, 28)
                .padding(.top, 12)
                .padding(.bottom, 32)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Right Stats Rail (Wispr-inspired serene 2-card column)
            ScrollView(.vertical, showsIndicators: false) {
                rightStatsRail
                    .padding(.trailing, 24)
                    .padding(.leading, 4)
                    .padding(.top, 12)
                    .padding(.bottom, 28)
            }
            .frame(width: 282)
        }
        .background(searchShortcutAnchor)
        .sheet(isPresented: $showHowItWorks) {
            HowItWorksSheet(
                theme: theme,
                hotkey: state.settings.hotkeyTrigger,
                lastKeyDebug: state.lastHotkeyDebug,
                eventTapActive: state.eventTapActive
            ) {
                showHowItWorks = false
            }
        }
        .sheet(item: $dictionaryQuickAddTarget) { record in
            QuickDictionarySheet(
                theme: theme,
                phrase: $quickPhrase,
                replacement: $quickReplacement,
                sourcePreview: record.cleanedText
            ) {
                let p = quickPhrase.trimmingCharacters(in: .whitespacesAndNewlines)
                let r = quickReplacement.trimmingCharacters(in: .whitespacesAndNewlines)
                if !p.isEmpty {
                    state.onSaveDictionaryEntry?(DictionaryEntry(phrase: p, replacement: r.isEmpty ? p : r, source: "manual"))
                }
                dictionaryQuickAddTarget = nil
            } onCancel: {
                dictionaryQuickAddTarget = nil
            }
        }
    }

    private var searchShortcutAnchor: some View {
        Button("") {
            showSearchField = true
            searchFocused = true
        }
        .keyboardShortcut("f", modifiers: .command)
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }

    // MARK: - Quiet Permission Strip

    private var quietPermissionStrip: some View {
        HStack(spacing: 12) {
            Image(systemName: "hand.raised.circle")
                .font(.system(size: 16, weight: .regular))
                .foregroundStyle(theme.textSecondary)

            VStack(alignment: .leading, spacing: 1) {
                Text("Grant Accessibility to enable global fn & auto-paste")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(theme.textPrimary)
                Text("If WiperFlow already looks ON in Accessibility from an earlier build, select it, click −, then click + and choose /Applications/WiperFlow.app.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            Button("Grant Access") {
                state.onRequestAccessibility?()
            }
            .buttonStyle(WFWhiteButtonStyle(compact: true))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(theme.elevated)
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(theme.borderStrong, lineWidth: 1)
                )
        )
    }

    // MARK: - First-Run Model Onboarding Card (shown only when zero local ASR models are installed)

    private var firstRunModelSetupCard: some View {
        let apexProgress = state.modelDownloadProgress["apex-hinglish-q5_0"]
        return HStack(spacing: 14) {
            Image(systemName: "arrow.down.circle.fill")
                .font(.system(size: 22))
                .foregroundStyle(theme.accent)

            VStack(alignment: .leading, spacing: 3) {
                Text("First-Run Setup: Download Local Speech Models")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(theme.textPrimary)
                Text("Downloads Whisper Hinglish Apex (Q5_0) + Silero VAD (~548 MB) into Application Support for 100% offline dictation.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.textMuted)
                if let apexProgress {
                    ProgressView(value: apexProgress)
                        .frame(maxWidth: 260)
                        .padding(.top, 2)
                }
            }

            Spacer(minLength: 8)

            Button {
                guard !state.isDownloadingOnboardingModels else { return }
                Task { await state.onDownloadRecommendedModels?() }
            } label: {
                HStack(spacing: 6) {
                    if state.isDownloadingOnboardingModels {
                        ProgressView().controlSize(.mini)
                    }
                    Text(state.isDownloadingOnboardingModels ? "Downloading…" : "Download (~548 MB)")
                }
            }
            .buttonStyle(WFAmberButtonStyle(theme: theme, compact: true))
            .disabled(state.isDownloadingOnboardingModels)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(theme.elevated)
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(theme.accent.opacity(0.35), lineWidth: 1)
                )
        )
    }

    // MARK: - Iconic Atmospheric Hero Banner

    private var atmosphericHeroBanner: some View {
        let keyLabel = state.settings.hotkeyTrigger.symbolLabel

        return ZStack {
            // Pure obsidian canvas with warm blurred cinematic walnut/amber light on right
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(hex: 0x0E0E11))

            GeometryReader { geo in
                ZStack {
                    Ellipse()
                        .fill(Color(hex: 0xA86420).opacity(0.42))
                        .frame(width: geo.size.width * 0.56, height: geo.size.height * 1.45)
                        .offset(x: geo.size.width * 0.30, y: geo.size.height * 0.08)
                        .blur(radius: 42)

                    Ellipse()
                        .fill(Color(hex: 0xF0A840).opacity(0.28))
                        .frame(width: geo.size.width * 0.28, height: geo.size.height * 0.92)
                        .offset(x: geo.size.width * 0.20, y: -geo.size.height * 0.14)
                        .blur(radius: 34)

                    Ellipse()
                        .fill(Color(hex: 0x2F4C7A).opacity(0.32))
                        .frame(width: geo.size.width * 0.32, height: geo.size.height * 1.15)
                        .offset(x: geo.size.width * 0.42, y: -geo.size.height * 0.18)
                        .blur(radius: 46)

                    // Subtle dark scrim on left for effortless serif readability
                    Rectangle()
                        .fill(Color(hex: 0x0E0E11).opacity(0.72))
                        .frame(width: geo.size.width * 0.58)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .blur(radius: 26)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .allowsHitTesting(false)

            // Foreground copy & frosted button
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 7) {
                    Text("Hold down \(keyLabel) to dictate")
                        .font(WFTheme.editorialSerif(size: 27, weight: .regular))
                        .foregroundStyle(Color(hex: 0xF7F6F2))
                        .lineLimit(1)

                    Text("Works in all your apps. Try it in email, messages, docs or anywhere else.")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Color.white.opacity(0.70))
                        .lineLimit(2)
                }

                Spacer(minLength: 16)

                Button {
                    showHowItWorks = true
                } label: {
                    Text("See how it works")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.92))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.black.opacity(0.42))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
                                )
                        )
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 26)
            .padding(.vertical, 24)
        }
        .frame(height: 128)
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
        )
    }

    // MARK: - Notetaker Quick Card

    private var notetakerQuickCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                HStack(spacing: 2) {
                    ForEach(NotetakerFilter.allCases) { tab in
                        let active = notetakerFilter == tab
                        Button {
                            notetakerFilter = tab
                        } label: {
                            Text(tab.rawValue)
                                .font(.system(size: 11.5, weight: active ? .medium : .regular))
                                .foregroundStyle(active ? theme.textPrimary : theme.textMuted)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 4.5)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(active ? (theme.isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.07)) : Color.clear)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(3)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(theme.elevated)
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(theme.border, lineWidth: 1))
                )

                Spacer()

                Button {
                    state.selectedTab = .notetaker
                    if !state.isMeetingRecording {
                        state.onStartMeeting?("Quick Meeting", nil, "")
                    }
                } label: {
                    HStack(spacing: 6) {
                        Circle()
                            .strokeBorder(state.isMeetingRecording ? theme.coral : theme.textSecondary, lineWidth: 1.4)
                            .overlay(
                                Circle()
                                    .fill(state.isMeetingRecording ? theme.coral : theme.textPrimary)
                                    .frame(width: 5, height: 5)
                            )
                            .frame(width: 11, height: 11)
                        Text(state.isMeetingRecording ? "Recording" : "Start")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(theme.textPrimary)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5.5)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(theme.elevated)
                            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(theme.borderStrong, lineWidth: 1))
                    )
                }
                .buttonStyle(.plain)
            }

            if notetakerFilter == .today {
                if let next = state.upcomingCalendarEvents.first {
                    HStack(spacing: 12) {
                        calendarIcon
                        VStack(alignment: .leading, spacing: 2) {
                            Text(next.title)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(theme.textPrimary)
                            Text(WFFormat.shortDate(next.startDate) + " · " + WFFormat.time(next.startDate))
                                .font(.system(size: 11.5))
                                .foregroundStyle(theme.textMuted)
                        }
                        Spacer()
                        Button("Start") {
                            state.selectedTab = .notetaker
                            state.onStartMeeting?(next.title, next.id, next.participants)
                        }
                        .buttonStyle(WFWhiteButtonStyle(compact: true))
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 13)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(theme.elevated)
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(theme.border, lineWidth: 1))
                    )
                } else {
                    HStack(spacing: 12) {
                        calendarIcon
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Connect your calendar")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(theme.textPrimary)
                            Text("Get richer summaries and on-time meeting reminders")
                                .font(.system(size: 11.5))
                                .foregroundStyle(theme.textMuted)
                        }
                        Spacer()
                        Button("Connect") {
                            Task { await state.onConnectCalendar?() }
                        }
                        .buttonStyle(WFWhiteButtonStyle(compact: true))
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 13)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(theme.elevated)
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(theme.border, lineWidth: 1))
                    )
                }
            } else {
                HStack(spacing: 12) {
                    Image(systemName: "clock")
                        .font(.system(size: 14))
                        .foregroundStyle(theme.textMuted)
                    Text(state.meetings.isEmpty ? "No recorded meetings yet" : "\(state.meetings.count) recorded meetings available")
                        .font(.system(size: 12.5))
                        .foregroundStyle(theme.textSecondary)
                    Spacer()
                    Button("Open Notetaker") {
                        state.selectedTab = .notetaker
                    }
                    .buttonStyle(WFGhostButtonStyle(theme: theme, compact: true))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 13)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(theme.elevated)
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(theme.border, lineWidth: 1))
                )
            }
        }
    }

    private var calendarIcon: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color(hex: 0x2563EB).opacity(0.18))
                .frame(width: 30, height: 30)
            Image(systemName: "calendar")
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(Color(hex: 0x60A5FA))
        }
    }

    // MARK: - History Feed (Serene Single-Card Stream)

    private var historySection: some View {
        let grouped = groupByDay(state.filteredDictations)

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text("RECENT DICTATIONS")
                    .font(.system(size: 10.5, weight: .semibold))
                    .tracking(0.8)
                    .foregroundStyle(theme.textMuted)

                Text("Powered by Local Metal")
                    .font(.system(size: 10.5))
                    .foregroundStyle(theme.textMuted.opacity(0.65))

                Spacer()

                if showSearchField {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 11))
                            .foregroundStyle(theme.textMuted)
                        TextField("Search…", text: $state.searchQuery)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12))
                            .foregroundStyle(theme.textPrimary)
                            .focused($searchFocused)
                            .frame(width: 150)
                        Button {
                            state.searchQuery = ""
                            showSearchField = false
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(theme.textMuted)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(theme.elevated)
                            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(theme.border, lineWidth: 1))
                    )
                } else {
                    Button {
                        showSearchField = true
                        searchFocused = true
                    } label: {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 13))
                            .foregroundStyle(theme.textMuted)
                    }
                    .buttonStyle(.plain)
                }
            }

            if grouped.isEmpty {
                VStack(spacing: 14) {
                    Text("No dictations yet")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(theme.textPrimary)
                    Text("Hold fn anywhere to speak naturally, or try a quick sample.")
                        .font(.system(size: 12.5))
                        .foregroundStyle(theme.textMuted)
                    HStack(spacing: 10) {
                        Button("Run Sample") {
                            state.onRunDemoSample?()
                        }
                        .buttonStyle(WFWhiteButtonStyle(compact: true))

                        if state.wisprFlowDatabaseFound {
                            Button("Import from Wispr Flow") {
                                Task { _ = await state.onImportFromWisprFlow?() }
                            }
                            .buttonStyle(WFGhostButtonStyle(theme: theme, compact: true))
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 40)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(theme.elevated)
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(theme.border, lineWidth: 1))
                        .shadow(color: theme.isDark ? .clear : Color.black.opacity(0.04), radius: 6, x: 0, y: 2)
                )
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(grouped.enumerated()), id: \.element.title) { groupIdx, group in
                        if groupIdx > 0 {
                            Rectangle().fill(theme.border).frame(height: 1)
                        }
                        HStack {
                            Text(group.title)
                                .font(.system(size: 10, weight: .semibold))
                                .tracking(0.8)
                                .foregroundStyle(theme.textMuted.opacity(0.75))
                            Spacer()
                        }
                        .padding(.horizontal, 18)
                        .padding(.top, 14)
                        .padding(.bottom, 6)

                        ForEach(Array(group.records.enumerated()), id: \.element.id) { idx, rec in
                            if idx > 0 {
                                Rectangle().fill(theme.border).frame(height: 1).padding(.horizontal, 18)
                            }
                            dictationRow(rec)
                        }
                    }
                }
                .padding(.bottom, 8)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(theme.elevated)
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(theme.border, lineWidth: 1))
                        .shadow(color: theme.isDark ? .clear : Color.black.opacity(0.04), radius: 6, x: 0, y: 2)
                )
            }
        }
    }

    private func dictationRow(_ rec: DictationRecord) -> some View {
        let isRaw = expandedRawIDs.contains(rec.id)
        let isHovered = hoveredRowID == rec.id
        let hasAudio = rec.audioPath.map { FileManager.default.fileExists(atPath: $0) } ?? false
        let isPlaying = state.playingAudioDictationID == rec.id
        let isRetranscribing = state.retranscribingDictationID == rec.id
        let isFailedRecovery = rec.cleanedText.hasPrefix("[Transcription failed")

        return VStack(alignment: .leading, spacing: 7) {
            Text(isRaw ? rec.rawText : rec.cleanedText)
                .font(.system(size: 13.5, weight: .regular))
                .lineSpacing(4)
                .foregroundStyle(isFailedRecovery ? theme.accent : theme.textPrimary.opacity(0.94))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 10) {
                Text(WFFormat.time(rec.createdAt))
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(theme.textMuted)

                if !rec.appName.isEmpty {
                    Text(rec.appName)
                        .font(.system(size: 11))
                        .foregroundStyle(theme.textMuted)
                }

                if hasAudio && rec.durationSec > 0 {
                    Text(String(format: "%.1fs", rec.durationSec))
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(theme.textMuted.opacity(0.85))
                }

                if rec.totalLatencyMs > 0 {
                    Text("\(Int(rec.totalLatencyMs.rounded()))ms")
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(theme.textMuted.opacity(0.75))
                }

                Spacer()

                if isHovered || isRaw || isPlaying || isRetranscribing || isFailedRecovery {
                    HStack(spacing: 10) {
                        if hasAudio {
                            Button {
                                state.onTogglePlayAudio?(rec)
                            } label: {
                                Image(systemName: isPlaying ? "stop.circle.fill" : "play.circle")
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(isPlaying ? theme.coral : theme.textMuted)
                            }
                            .buttonStyle(.plain)
                            .help(isPlaying ? "Stop playback" : "Play saved recording")

                            Button {
                                state.onExportAudio?(rec)
                            } label: {
                                Image(systemName: "arrow.down.circle")
                                    .font(.system(size: 12))
                                    .foregroundStyle(theme.textMuted)
                            }
                            .buttonStyle(.plain)
                            .help("Download raw audio (.wav)")

                            Button {
                                guard !isRetranscribing else { return }
                                Task { await state.onRetranscribeDictation?(rec) }
                            } label: {
                                if isRetranscribing {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Image(systemName: "arrow.clockwise")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(isFailedRecovery ? theme.accent : theme.textMuted)
                                }
                            }
                            .buttonStyle(.plain)
                            .help("Re-transcribe saved audio with current model")
                        }

                        Button(isRaw ? "Cleaned" : "Raw") {
                            if isRaw { expandedRawIDs.remove(rec.id) } else { expandedRawIDs.insert(rec.id) }
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(isRaw ? theme.accent : theme.textMuted)

                        Button {
                            quickPhrase = rec.cleanedText.split(separator: " ").first.map(String.init) ?? ""
                            quickReplacement = quickPhrase
                            dictionaryQuickAddTarget = rec
                        } label: {
                            Image(systemName: "text.badge.plus")
                                .font(.system(size: 11.5))
                                .foregroundStyle(theme.textMuted)
                        }
                        .buttonStyle(.plain)
                        .help("Add to Dictionary")

                        Button {
                            WFClipboard.copy(isRaw ? rec.rawText : rec.cleanedText)
                            copiedID = rec.id
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                                if copiedID == rec.id { copiedID = nil }
                            }
                        } label: {
                            Image(systemName: copiedID == rec.id ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 11.5))
                                .foregroundStyle(copiedID == rec.id ? theme.emerald : theme.textMuted)
                        }
                        .buttonStyle(.plain)
                        .help("Copy")

                        Button {
                            state.onDeleteDictation?(rec.id)
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 11.5))
                                .foregroundStyle(theme.textMuted.opacity(0.8))
                        }
                        .buttonStyle(.plain)
                        .help("Delete")
                    }
                    .transition(.opacity)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                hoveredRowID = hovering ? rec.id : nil
            }
        }
    }

    // MARK: - Right Stats Rail (Exact Wispr Elegance)

    private var rightStatsRail: some View {
        VStack(spacing: 14) {
            // Card 1: Velocity & Unlimited Access
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 12) {
                    statLine(value: state.stats.formattedTotalWords, label: "total words")
                    statLine(value: "\(state.stats.totalNotes)", label: "notes recorded")
                    statLine(value: "\(state.stats.streakDays)", label: "day streak")
                }

                Rectangle().fill(theme.border).frame(height: 1)

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 5) {
                        Text("∞")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(theme.lavenderPillText)
                        Text("Unlimited words")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(theme.textPrimary)
                    }
                    Text("100% local on Apple Silicon · Private, offline, and free forever.")
                        .font(.system(size: 11.5))
                        .lineSpacing(2)
                        .foregroundStyle(theme.textMuted)
                }

                Button {
                    state.onToggleDictation?(.dictate)
                } label: {
                    Text(state.phase == .recording ? "Stop Dictating" : "Start Dictating")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(WFAmberButtonStyle(theme: theme))
            }
            .padding(18)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(theme.elevated)
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(theme.border, lineWidth: 1))
                    .shadow(color: theme.isDark ? .clear : Color.black.opacity(0.04), radius: 6, x: 0, y: 2)
            )

            // Card 2: Voice Profile
            VStack(alignment: .leading, spacing: 10) {
                Text("Voice Profile")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(theme.textPrimary)

                Text(state.voiceProfile?.headline ?? "See your speaking rhythm and vocabulary trends.")
                    .font(.system(size: 11.5))
                    .lineSpacing(2)
                    .foregroundStyle(theme.textMuted)

                Button {
                    Task { await state.onGenerateVoiceProfile?() }
                } label: {
                    HStack(spacing: 6) {
                        if state.isGeneratingVoiceProfile {
                            ProgressView().controlSize(.mini)
                        }
                        Text(state.isGeneratingVoiceProfile ? "Generating…" : "Create new report")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(WFAmberButtonStyle(theme: theme))
                .disabled(state.isGeneratingVoiceProfile)
                .padding(.top, 2)
            }
            .padding(18)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(theme.elevated)
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(theme.border, lineWidth: 1))
                    .shadow(color: theme.isDark ? .clear : Color.black.opacity(0.04), radius: 6, x: 0, y: 2)
            )
        }
    }

    private func statLine(value: String, label: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(value)
                .font(WFTheme.editorialSerif(size: 23, weight: .regular))
                .foregroundStyle(theme.textPrimary)
            Text(label)
                .font(.system(size: 13))
                .foregroundStyle(theme.textSecondary)
        }
    }

    private func groupByDay(_ records: [DictationRecord]) -> [(title: String, records: [DictationRecord])] {
        var buckets: [(title: String, date: Date, records: [DictationRecord])] = []
        var indexByTitle: [String: Int] = [:]

        for rec in records {
            let title = WFFormat.daySectionHeader(rec.createdAt)
            if let i = indexByTitle[title] {
                buckets[i].records.append(rec)
            } else {
                indexByTitle[title] = buckets.count
                buckets.append((title: title, date: rec.createdAt, records: [rec]))
            }
        }
        return buckets.map { (title: $0.title, records: $0.records) }
    }
}

// MARK: - Hotkey Sheet

private struct HowItWorksSheet: View {
    let theme: WFTheme
    let hotkey: HotkeyTrigger
    let lastKeyDebug: String
    let eventTapActive: Bool
    let onClose: () -> Void

    var body: some View {
        let k = hotkey.symbolLabel
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text("Keyboard shortcuts")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(theme.textPrimary)
                Spacer()
                Button("Done", action: onClose)
                    .buttonStyle(WFWhiteButtonStyle(compact: true))
            }

            VStack(spacing: 10) {
                shortcutRow(key: k, title: "Hold to dictate", detail: "Release anywhere to insert cleaned text.")
                shortcutRow(key: "⌥ \(k)", title: "Voice Edit Mode", detail: "Select text and speak how to rewrite it.")
                shortcutRow(key: "⇧ \(k)", title: "Translate to English", detail: "Speak Hindi, Punjabi, or Hinglish → English.")
                shortcutRow(key: "\(k) + Space", title: "Hands-free latch", detail: "Release \(k) and keep talking. Tap \(k) to stop.")
                shortcutRow(key: "Esc", title: "Cancel", detail: "Discard current recording immediately.")
            }

            HStack(spacing: 8) {
                Circle()
                    .fill(eventTapActive ? theme.emerald : theme.accent)
                    .frame(width: 6, height: 6)
                Text(eventTapActive ? "Global hotkey listener active" : "Waiting for Accessibility permission")
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.textMuted)
                Spacer()
                if !lastKeyDebug.isEmpty {
                    Text(lastKeyDebug)
                        .font(WFTheme.mono(size: 10.5))
                        .foregroundStyle(theme.textSecondary)
                }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 8).fill(theme.recessed))
        }
        .padding(24)
        .frame(width: 450)
        .background(theme.canvas)
    }

    private func shortcutRow(key: String, title: String, detail: String) -> some View {
        HStack(spacing: 14) {
            Text(key)
                .font(WFTheme.mono(size: 11, weight: .semibold))
                .foregroundStyle(theme.textPrimary)
                .frame(width: 78)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 6).fill(theme.elevated).overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(theme.borderStrong, lineWidth: 1)))

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(theme.textPrimary)
                Text(detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.textMuted)
            }
            Spacer()
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(theme.elevated.opacity(0.6)))
    }
}

// MARK: - Quick Dictionary Sheet

private struct QuickDictionarySheet: View {
    let theme: WFTheme
    @Binding var phrase: String
    @Binding var replacement: String
    let sourcePreview: String
    let onSave: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Add to Dictionary")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(theme.textPrimary)

            Text(sourcePreview)
                .font(.system(size: 12))
                .foregroundStyle(theme.textMuted)
                .lineLimit(2)

            TextField("Spoken phrase", text: $phrase)
                .textFieldStyle(.plain)
                .padding(9)
                .background(RoundedRectangle(cornerRadius: 8).fill(theme.elevated).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(theme.border)))

            TextField("Preferred spelling / replacement", text: $replacement)
                .textFieldStyle(.plain)
                .padding(9)
                .background(RoundedRectangle(cornerRadius: 8).fill(theme.elevated).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(theme.border)))

            HStack {
                Spacer()
                Button("Cancel", action: onCancel)
                    .buttonStyle(WFGhostButtonStyle(theme: theme, compact: true))
                Button("Save", action: onSave)
                    .buttonStyle(WFAmberButtonStyle(theme: theme, compact: true))
            }
        }
        .padding(22)
        .frame(width: 390)
        .background(theme.canvas)
    }
}
