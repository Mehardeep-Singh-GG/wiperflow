import AppKit
import SwiftUI
import UniformTypeIdentifiers

public struct NotetakerView: View {
    @Bindable public var state: CoordinatorState
    @Environment(\.colorScheme) private var systemScheme

    @State private var newMeetingTitle: String = ""
    @State private var selectedMeetingID: UUID? = nil
    @State private var detailTab: MeetingDetailTab = .summary
    @State private var chatInput: String = ""
    @State private var isAskingAI: Bool = false

    private enum MeetingDetailTab: String, CaseIterable, Identifiable {
        case summary = "Summary"
        case actions = "Decisions & Actions"
        case transcript = "Transcript"
        case askAI = "Ask AI"
        var id: String { rawValue }
    }

    public init(state: CoordinatorState) {
        self.state = state
    }

    private var theme: WFTheme {
        WFTheme.resolve(state.settings.appearance, systemScheme: systemScheme)
    }

    private var selectedMeeting: MeetingRecord? {
        if let activeID = state.activeMeetingID,
           selectedMeetingID == nil,
           let active = state.meetings.first(where: { $0.id == activeID }) {
            return active
        }
        if let id = selectedMeetingID, let match = state.meetings.first(where: { $0.id == id }) {
            return match
        }
        return state.meetings.first
    }

    public var body: some View {
        VStack(spacing: 0) {
            toolbar
                .padding(.horizontal, 22)
                .padding(.vertical, 14)
                .background(theme.surface)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(theme.border).frame(height: 1)
                }

            HStack(spacing: 0) {
                leftMeetingList
                    .frame(width: 280)
                    .background(theme.surface.opacity(theme.isDark ? 0.55 : 0.7))
                    .overlay(alignment: .trailing) {
                        Rectangle().fill(theme.border).frame(width: 1)
                    }

                rightDetailPane
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(theme.canvas)
            }
        }
        .onChange(of: state.activeMeetingID) { _, newID in
            if let newID {
                selectedMeetingID = newID
                detailTab = .transcript
            }
        }
    }

    // MARK: - Top Toolbar

    private var toolbar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("AI Notetaker")
                    .font(WFTheme.editorialSerif(size: 22, weight: .medium))
                    .foregroundStyle(theme.textPrimary)
                Text("Dual-channel capture: Microphone + macOS System Audio")
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.textMuted)
            }

            Spacer()

            if state.isMeetingRecording {
                HStack(spacing: 14) {
                    HStack(spacing: 6) {
                        Text("MIC")
                            .font(WFTheme.mono(size: 9.5, weight: .semibold))
                            .foregroundStyle(theme.textMuted)
                        WFLiveMiniMeter(levels: state.liveAudioLevels, color: theme.emerald, trackColor: theme.border, barCount: 10, height: 14)
                    }
                    HStack(spacing: 6) {
                        Text("SYS")
                            .font(WFTheme.mono(size: 9.5, weight: .semibold))
                            .foregroundStyle(theme.textMuted)
                        WFLiveMiniMeter(levels: state.systemAudioLevels, color: theme.accent, trackColor: theme.border, barCount: 10, height: 14)
                    }
                    Text(WFFormat.elapsed(state.meetingElapsedSec))
                        .font(WFTheme.mono(size: 12.5, weight: .semibold))
                        .foregroundStyle(theme.coral)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(theme.coralSoft)
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(theme.coral.opacity(0.35), lineWidth: 1))
                )

                Button {
                    Task { await state.onStopMeeting?() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 10.5))
                        Text("Stop & Summarize")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(theme.coral))
                }
                .buttonStyle(.plain)
            } else {
                TextField("New meeting title…", text: $newMeetingTitle)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .foregroundStyle(theme.textPrimary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .frame(width: 220)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(theme.elevated)
                            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(theme.border, lineWidth: 1))
                    )

                Button {
                    let trimmed = newMeetingTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                    let title = trimmed.isEmpty ? "Meeting · \(WFFormat.time(Date()))" : trimmed
                    state.onStartMeeting?(title, nil, "")
                    newMeetingTitle = ""
                } label: {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(theme.accentText)
                            .frame(width: 7, height: 7)
                        Text("Start Recording")
                    }
                }
                .buttonStyle(WFAmberButtonStyle(theme: theme, compact: true))
            }
        }
    }

    // MARK: - Left Column: Upcoming & Past

    private var leftMeetingList: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 18) {
                // Upcoming Calendar Section
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        WFSectionLabel("Upcoming", theme: theme)
                        Spacer()
                        if !state.permissions.calendarAuthorized {
                            Button("Connect Calendar") {
                                Task { await state.onConnectCalendar?() }
                            }
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(theme.accent)
                            .buttonStyle(.plain)
                        }
                    }

                    if state.upcomingCalendarEvents.isEmpty {
                        Text(state.permissions.calendarAuthorized ? "No upcoming events today." : "Grant Calendar access to launch meeting notes with one click.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(theme.textMuted)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(theme.elevated)
                                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(theme.border, lineWidth: 1))
                            )
                    } else {
                        ForEach(state.upcomingCalendarEvents) { event in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(event.title)
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(theme.textPrimary)
                                    .lineLimit(2)
                                Text("\(WFFormat.time(event.startDate)) – \(WFFormat.time(event.endDate))")
                                    .font(WFTheme.mono(size: 10.5))
                                    .foregroundStyle(theme.textMuted)
                                Button {
                                    state.onStartMeeting?(event.title, event.id, event.participants)
                                } label: {
                                    Text("Record Meeting")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(theme.accent)
                                }
                                .buttonStyle(.plain)
                                .disabled(state.isMeetingRecording)
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(theme.surface)
                                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(theme.border, lineWidth: 1))
                            )
                        }
                    }
                }

                // Past Meetings Section
                VStack(alignment: .leading, spacing: 8) {
                    WFSectionLabel("Past Meetings", theme: theme)

                    if state.meetings.isEmpty {
                        Text("Recorded meetings will appear here with transcripts, decisions, and AI Q&A.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(theme.textMuted)
                            .padding(10)
                    } else {
                        ForEach(state.meetings) { meeting in
                            let isSelected = selectedMeeting?.id == meeting.id
                            let isLive = state.isMeetingRecording && state.activeMeetingID == meeting.id

                            Button {
                                selectedMeetingID = meeting.id
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 6) {
                                        if isLive {
                                            WFStatusDot(color: theme.coral, size: 5.5, isPulsing: true)
                                        }
                                        Text(meeting.title)
                                            .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                                            .foregroundStyle(theme.textPrimary)
                                            .lineLimit(1)
                                        Spacer()
                                    }
                                    HStack(spacing: 8) {
                                        Text(WFFormat.shortDate(meeting.createdAt))
                                            .font(WFTheme.mono(size: 10))
                                            .foregroundStyle(theme.textMuted)
                                        Text(isLive ? "Live" : WFFormat.elapsed(meeting.durationSec))
                                            .font(WFTheme.mono(size: 10))
                                            .foregroundStyle(isLive ? theme.coral : theme.textMuted)
                                    }
                                }
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .fill(isSelected ? theme.elevated : Color.clear)
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                                .strokeBorder(isSelected ? theme.borderStrong : theme.border.opacity(0.6), lineWidth: 1)
                                        )
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(14)
        }
    }

    // MARK: - Right Detail Pane

    private var rightDetailPane: some View {
        Group {
            if let meeting = selectedMeeting {
                VStack(alignment: .leading, spacing: 0) {
                    // Meeting Header
                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 8) {
                                Text(meeting.title)
                                    .font(WFTheme.editorialSerif(size: 24, weight: .medium))
                                    .foregroundStyle(theme.textPrimary)
                                if state.isMeetingRecording && state.activeMeetingID == meeting.id {
                                    WFEngineBadge("RECORDING", theme: theme, tint: theme.coral, dotColor: theme.coral)
                                }
                            }
                            HStack(spacing: 10) {
                                Text("\(WFFormat.shortDate(meeting.createdAt)) · \(WFFormat.time(meeting.createdAt))")
                                    .font(WFTheme.mono(size: 11))
                                    .foregroundStyle(theme.textMuted)
                                WFEngineBadge(WFFormat.elapsed(meeting.durationSec), theme: theme)
                                if !meeting.participants.isEmpty {
                                    Text(meeting.participants)
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(theme.textMuted)
                                        .lineLimit(1)
                                }
                            }
                        }

                        Spacer()

                        Button {
                            WFClipboard.copy(markdownString(for: meeting))
                            state.showToast("Copied meeting Markdown")
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "doc.on.doc")
                                    .font(.system(size: 11))
                                Text("Copy MD")
                            }
                        }
                        .buttonStyle(WFGhostButtonStyle(theme: theme, compact: true))

                        Button {
                            exportMarkdown(for: meeting)
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "square.and.arrow.up")
                                    .font(.system(size: 11))
                                Text("Export")
                            }
                        }
                        .buttonStyle(WFGhostButtonStyle(theme: theme, compact: true))

                        Button {
                            Task { await state.onRegenerateMeetingSummary?(meeting.id) }
                        } label: {
                            HStack(spacing: 5) {
                                if state.isGeneratingSummary {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Image(systemName: "sparkles")
                                        .font(.system(size: 11))
                                }
                                Text("Regenerate")
                            }
                        }
                        .buttonStyle(WFAmberButtonStyle(theme: theme, compact: true))
                        .disabled(state.isGeneratingSummary)

                        Button {
                            state.onDeleteMeeting?(meeting.id)
                            if selectedMeetingID == meeting.id {
                                selectedMeetingID = nil
                            }
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 12))
                                .foregroundStyle(theme.textMuted)
                                .frame(width: 28, height: 28)
                                .background(RoundedRectangle(cornerRadius: 7).fill(theme.elevated).overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(theme.border)))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 20)
                    .padding(.bottom, 14)

                    // Tabs
                    HStack(spacing: 6) {
                        ForEach(MeetingDetailTab.allCases) { tab in
                            Button {
                                detailTab = tab
                            } label: {
                                Text(tab.rawValue)
                                    .font(.system(size: 12.5, weight: detailTab == tab ? .semibold : .medium))
                                    .foregroundStyle(detailTab == tab ? theme.textPrimary : theme.textMuted)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(
                                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            .fill(detailTab == tab ? theme.elevated : Color.clear)
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                                    .strokeBorder(detailTab == tab ? theme.borderStrong : Color.clear, lineWidth: 1)
                                            )
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                        Spacer()
                    }
                    .padding(.horizontal, 24)
                    .padding(.bottom, 12)
                    .overlay(alignment: .bottom) {
                        Rectangle().fill(theme.border).frame(height: 1)
                    }

                    // Tab Body
                    switch detailTab {
                    case .summary:
                        ScrollView {
                            textBlockCard(
                                title: "Executive Summary",
                                text: meeting.summary.isEmpty ? "No summary generated yet. Stop recording or click Regenerate to synthesize key takeaways using \(state.settings.llmProvider.shortName)." : meeting.summary,
                                isPlaceholder: meeting.summary.isEmpty
                            )
                            .padding(24)
                        }
                    case .actions:
                        ScrollView {
                            VStack(alignment: .leading, spacing: 16) {
                                textBlockCard(
                                    title: "Key Decisions",
                                    text: meeting.keyDecisions.isEmpty ? "No key decisions extracted yet." : meeting.keyDecisions,
                                    isPlaceholder: meeting.keyDecisions.isEmpty
                                )
                                textBlockCard(
                                    title: "Action Items",
                                    text: meeting.actionItems.isEmpty ? "No action items extracted yet." : meeting.actionItems,
                                    isPlaceholder: meeting.actionItems.isEmpty
                                )
                            }
                            .padding(24)
                        }
                    case .transcript:
                        ScrollView {
                            let isLive = state.isMeetingRecording && state.activeMeetingID == meeting.id
                            let content = isLive && !state.liveMeetingTranscript.isEmpty ? state.liveMeetingTranscript : meeting.transcript
                            textBlockCard(
                                title: isLive ? "Live Transcript" : "Full Transcript",
                                text: content.isEmpty ? "Listening for speech from your microphone and system audio…" : content,
                                isPlaceholder: content.isEmpty
                            )
                            .padding(24)
                        }
                    case .askAI:
                        askAIChatView(for: meeting)
                    }
                }
            } else {
                WFEmptyStateView(
                    icon: "person.2.wave.2",
                    title: "Record any call, zero bots required",
                    subtitle: "Capture microphone and system audio natively on Apple Silicon, then generate summaries, action items, and ask questions offline.",
                    theme: theme
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func textBlockCard(title: String, text: String, isPlaceholder: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            WFSectionLabel(title, theme: theme)
            Text(text)
                .font(.system(size: 13.5))
                .foregroundStyle(isPlaceholder ? theme.textMuted : theme.textPrimary)
                .lineSpacing(4)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .wfCard(theme: theme, cornerRadius: 12, padding: 18)
    }

    private func askAIChatView(for meeting: MeetingRecord) -> some View {
        VStack(spacing: 0) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if meeting.chatHistory.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Ask anything about \"\(meeting.title)\"")
                                .font(WFTheme.editorialSerif(size: 18, weight: .medium))
                                .foregroundStyle(theme.textPrimary)
                            Text("Try: \"What were the main blockers?\", \"Summarize decisions for Slack\", or \"List deadlines mentioned\".")
                                .font(.system(size: 12.5))
                                .foregroundStyle(theme.textMuted)
                        }
                        .wfCard(theme: theme, cornerRadius: 12, padding: 16)
                    }

                    ForEach(meeting.chatHistory) { msg in
                        let isUser = msg.role.lowercased() == "user"
                        HStack {
                            if isUser { Spacer(minLength: 60) }
                            VStack(alignment: isUser ? .trailing : .leading, spacing: 4) {
                                Text(isUser ? "YOU" : "WIPERFLOW AI")
                                    .font(WFTheme.mono(size: 9.5, weight: .semibold))
                                    .foregroundStyle(isUser ? theme.accent : theme.textMuted)
                                Text(msg.content)
                                    .font(.system(size: 13))
                                    .foregroundStyle(theme.textPrimary)
                                    .textSelection(.enabled)
                                    .lineSpacing(3)
                                    .padding(12)
                                    .background(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .fill(isUser ? theme.accentSoft : theme.surface)
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                    .strokeBorder(isUser ? theme.accent.opacity(0.32) : theme.border, lineWidth: 1)
                                            )
                                    )
                            }
                            if !isUser { Spacer(minLength: 60) }
                        }
                    }

                    if isAskingAI {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Thinking over meeting transcript…")
                                .font(.system(size: 12))
                                .foregroundStyle(theme.textMuted)
                        }
                        .padding(.top, 4)
                    }
                }
                .padding(24)
            }

            Rectangle().fill(theme.border).frame(height: 1)

            HStack(spacing: 10) {
                TextField("Ask AI about this meeting…", text: $chatInput)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .foregroundStyle(theme.textPrimary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(theme.elevated)
                            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(theme.border, lineWidth: 1))
                    )
                    .onSubmit {
                        submitQuestion(for: meeting)
                    }

                Button {
                    submitQuestion(for: meeting)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 11, weight: .bold))
                        Text("Ask")
                    }
                }
                .buttonStyle(WFAmberButtonStyle(theme: theme, compact: true))
                .disabled(chatInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isAskingAI)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(theme.surface)
        }
    }

    private func submitQuestion(for meeting: MeetingRecord) {
        let q = chatInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, !isAskingAI else { return }
        chatInput = ""
        isAskingAI = true

        Task {
            let answer = await state.onAskMeetingQuestion?(meeting.id, q) ?? "AI question handler is not connected yet."
            if let idx = state.meetings.firstIndex(where: { $0.id == meeting.id }) {
                let alreadyHas = state.meetings[idx].chatHistory.contains(where: { $0.role == "assistant" && $0.content == answer })
                if !alreadyHas {
                    state.meetings[idx].chatHistory.append(MeetingChatMessage(role: "user", content: q))
                    state.meetings[idx].chatHistory.append(MeetingChatMessage(role: "assistant", content: answer))
                }
            }
            isAskingAI = false
        }
    }

    private func markdownString(for meeting: MeetingRecord) -> String {
        """
        # \(meeting.title)
        **Date:** \(WFFormat.shortDate(meeting.createdAt)) \(WFFormat.time(meeting.createdAt))
        **Duration:** \(WFFormat.elapsed(meeting.durationSec))

        ## Summary
        \(meeting.summary.isEmpty ? "_No summary yet._" : meeting.summary)

        ## Key Decisions
        \(meeting.keyDecisions.isEmpty ? "_None recorded._" : meeting.keyDecisions)

        ## Action Items
        \(meeting.actionItems.isEmpty ? "_None recorded._" : meeting.actionItems)

        ## Transcript
        \(meeting.transcript.isEmpty ? "_Empty._" : meeting.transcript)
        """
    }

    private func exportMarkdown(for meeting: MeetingRecord) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        let safeTitle = meeting.title.replacingOccurrences(of: "/", with: "-")
        panel.nameFieldStringValue = "\(safeTitle).md"
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try markdownString(for: meeting).write(to: url, atomically: true, encoding: .utf8)
                state.showToast("Exported \(url.lastPathComponent)")
            } catch {
                state.showToast("Export failed: \(error.localizedDescription)")
            }
        }
    }
}
