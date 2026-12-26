import SwiftUI

public struct InsightsView: View {
    @Bindable public var state: CoordinatorState
    @Environment(\.colorScheme) private var systemScheme
    @State private var hoveredDayIndex: Int? = nil

    public init(state: CoordinatorState) {
        self.state = state
    }

    private var theme: WFTheme {
        WFTheme.resolve(state.settings.appearance, systemScheme: systemScheme)
    }

    private var last14Days: [DailyWordStat] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let byKey = Dictionary(uniqueKeysWithValues: state.stats.dailyStats.map { ($0.dateKey, $0) })
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"

        return (0..<14).reversed().map { offset in
            let date = cal.date(byAdding: .day, value: -offset, to: today) ?? today
            let key = formatter.string(from: date)
            return byKey[key] ?? DailyWordStat(dateKey: key, date: date, wordCount: 0, sessionCount: 0)
        }
    }

    public var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 20) {
                // Header
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Insights")
                            .font(WFTheme.editorialSerif(size: 30, weight: .medium))
                            .foregroundStyle(theme.textPrimary)
                        Text("Local speaking velocity, pipeline latency, and on-device style intelligence.")
                            .font(.system(size: 13))
                            .foregroundStyle(theme.textMuted)
                    }
                    Spacer()
                    Button {
                        state.onRefreshData?()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 11))
                            Text("Refresh")
                        }
                    }
                    .buttonStyle(WFGhostButtonStyle(theme: theme, compact: true))
                }

                // Top KPI Row
                HStack(spacing: 12) {
                    kpiCard(
                        label: "Words Dictated",
                        value: WFFormat.compactNumber(state.stats.totalWords),
                        detail: "\(state.stats.streakDays)-day streak",
                        tint: theme.textPrimary
                    )
                    kpiCard(
                        label: "Avg Speaking WPM",
                        value: "\(state.stats.averageWPM)",
                        detail: wpmComparisonLabel,
                        tint: theme.accent
                    )
                    kpiCard(
                        label: "Est. Time Saved",
                        value: WFFormat.timeSaved(minutes: state.stats.estimatedMinutesSaved),
                        detail: "vs. 40 WPM typing",
                        tint: theme.emerald
                    )
                    kpiCard(
                        label: "Avg Pipeline Latency",
                        value: WFFormat.latency(state.stats.averageLatencyMs),
                        detail: "ASR + AI polish",
                        tint: theme.textPrimary
                    )
                }

                // 14-Day Velocity Chart + Top Apps
                HStack(alignment: .top, spacing: 14) {
                    velocityChartCard
                        .frame(maxWidth: .infinity)
                    topAppsCard
                        .frame(width: 310)
                }

                // Secondary Metric Strip
                HStack(spacing: 12) {
                    miniStatRow(icon: "scissors", label: "Filler Words Eliminated", value: "\(state.stats.totalFillersRemoved)")
                    miniStatRow(icon: "character.book.closed", label: "Dictionary Auto-Hits", value: "\(state.stats.totalDictionaryHits)")
                    miniStatRow(icon: "waveform", label: "Total Sessions", value: "\(state.stats.totalDictations)")
                    miniStatRow(icon: "person.2.wave.2", label: "Meetings Recorded", value: "\(state.stats.totalMeetings)")
                }

                // Voice Profile Report Card
                voiceProfileCard
            }
            .padding(.horizontal, 26)
            .padding(.vertical, 24)
        }
    }

    private var wpmComparisonLabel: String {
        guard state.stats.averageWPM > 0 else { return "vs. 40 WPM typing" }
        let ratio = Double(state.stats.averageWPM) / 40.0
        return String(format: "%.1f× faster than typing", ratio)
    }

    private func kpiCard(label: String, value: String, detail: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            WFSectionLabel(label, theme: theme)
            Text(value)
                .font(WFTheme.editorialSerif(size: 30, weight: .medium))
                .foregroundStyle(tint)
                .monospacedDigit()
            Text(detail)
                .font(WFTheme.mono(size: 10.5))
                .foregroundStyle(theme.textMuted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .wfCard(theme: theme, cornerRadius: 12, padding: 16)
    }

    // MARK: - 14-Day Word Velocity Bar Chart (Native Canvas / GeometryReader)

    private var velocityChartCard: some View {
        let days = last14Days
        let maxWords = max(10, days.map(\.wordCount).max() ?? 10)
        let activeDay: DailyWordStat? = hoveredDayIndex.flatMap { days.indices.contains($0) ? days[$0] : nil }

        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    WFSectionLabel("14-Day Word Velocity", theme: theme)
                    Text("Daily words dictated across every macOS app")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.textMuted)
                }
                Spacer()
                if let activeDay {
                    HStack(spacing: 8) {
                        Text(WFFormat.shortDate(activeDay.date))
                            .font(WFTheme.mono(size: 11, weight: .semibold))
                            .foregroundStyle(theme.textSecondary)
                        Text("\(activeDay.wordCount) words")
                            .font(WFTheme.mono(size: 11, weight: .semibold))
                            .foregroundStyle(theme.accent)
                        Text("\(activeDay.sessionCount) sessions")
                            .font(WFTheme.mono(size: 10.5))
                            .foregroundStyle(theme.textMuted)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(theme.elevated).overlay(Capsule().strokeBorder(theme.border, lineWidth: 1)))
                } else {
                    let sum = days.reduce(0) { $0 + $1.wordCount }
                    Text("\(WFFormat.compactNumber(sum)) words · 14d")
                        .font(WFTheme.mono(size: 11, weight: .medium))
                        .foregroundStyle(theme.textMuted)
                }
            }

            // Vector chart with subtle horizontal guide lines
            GeometryReader { geo in
                let barAreaHeight = geo.size.height - 22
                ZStack(alignment: .topLeading) {
                    // Horizontal grid rules drawn with Canvas
                    Canvas { ctx, size in
                        let levels: [CGFloat] = [0.0, 0.5, 1.0]
                        for lvl in levels {
                            let y = 4 + (barAreaHeight - 4) * lvl
                            var path = Path()
                            path.move(to: CGPoint(x: 0, y: y))
                            path.addLine(to: CGPoint(x: size.width, y: y))
                            ctx.stroke(path, with: .color(theme.border.opacity(lvl == 1.0 ? 0.95 : 0.55)), lineWidth: 1)
                        }
                    }

                    // Interactive Bars
                    HStack(alignment: .bottom, spacing: 6) {
                        ForEach(Array(days.enumerated()), id: \.element.id) { idx, day in
                            let ratio = CGFloat(day.wordCount) / CGFloat(maxWords)
                            let barH = day.wordCount > 0 ? max(6, ratio * (barAreaHeight - 8)) : 3
                            let isHovered = hoveredDayIndex == idx
                            let isToday = idx == days.count - 1

                            VStack(spacing: 6) {
                                Spacer(minLength: 0)
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(
                                        day.wordCount == 0
                                            ? theme.border.opacity(0.6)
                                            : (isHovered || isToday ? theme.accent : theme.accent.opacity(0.62))
                                    )
                                    .frame(height: barH)
                                    .frame(maxWidth: .infinity)
                                    .animation(.spring(response: 0.25, dampingFraction: 0.8), value: isHovered)

                                Text(idx == days.count - 1 ? "Now" : (idx % 2 == 0 ? WFFormat.shortDate(day.date).split(separator: " ").last.map(String.init) ?? "" : ""))
                                    .font(WFTheme.mono(size: 9.5))
                                    .foregroundStyle(isHovered || isToday ? theme.textPrimary : theme.textMuted)
                                    .frame(height: 14)
                            }
                            .contentShape(Rectangle())
                            .onHover { inside in
                                hoveredDayIndex = inside ? idx : (hoveredDayIndex == idx ? nil : hoveredDayIndex)
                            }
                        }
                    }
                }
            }
            .frame(height: 190)
        }
        .wfCard(theme: theme, cornerRadius: 12, padding: 18)
    }

    // MARK: - Top Apps Breakdown

    private var topAppsCard: some View {
        let apps = Array(state.stats.topApps.prefix(6))
        let maxCount = max(1, apps.map(\.wordCount).max() ?? 1)

        return VStack(alignment: .leading, spacing: 14) {
            WFSectionLabel("Top Apps", theme: theme)

            if apps.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("No app usage yet")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.textPrimary)
                    Text("Dictate in Slack, Xcode, Mail, or Cursor to see where your voice saves the most time.")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.textMuted)
                }
                .padding(.vertical, 18)
            } else {
                VStack(spacing: 12) {
                    ForEach(apps) { app in
                        let pct = CGFloat(app.wordCount) / CGFloat(maxCount)
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text(app.appName.isEmpty ? "Unknown App" : app.appName)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(theme.textPrimary)
                                    .lineLimit(1)
                                Spacer()
                                Text("\(WFFormat.compactNumber(app.wordCount))w")
                                    .font(WFTheme.mono(size: 11, weight: .semibold))
                                    .foregroundStyle(theme.textSecondary)
                            }
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(theme.elevated).frame(height: 6)
                                    Capsule()
                                        .fill(theme.accent)
                                        .frame(width: max(6, geo.size.width * pct), height: 6)
                                }
                            }
                            .frame(height: 6)
                        }
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .wfCard(theme: theme, cornerRadius: 12, padding: 18)
    }

    private func miniStatRow(icon: String, label: String, value: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 13))
                .foregroundStyle(theme.accent)
                .frame(width: 28, height: 28)
                .background(RoundedRectangle(cornerRadius: 7).fill(theme.accentSoft))
            VStack(alignment: .leading, spacing: 1) {
                Text(value)
                    .font(WFTheme.mono(size: 15, weight: .semibold))
                    .foregroundStyle(theme.textPrimary)
                Text(label)
                    .font(.system(size: 11))
                    .foregroundStyle(theme.textMuted)
                    .lineLimit(1)
            }
            Spacer()
        }
        .wfCard(theme: theme, cornerRadius: 11, padding: 12)
    }

    // MARK: - On-Device AI Voice Profile Report

    private var voiceProfileCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    WFSectionLabel("On-Device Voice Profile", theme: theme)
                    Text("Generated privately from your recent transcripts and speaking cadence.")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.textMuted)
                }
                Spacer()
                Button {
                    Task { await state.onGenerateVoiceProfile?() }
                } label: {
                    HStack(spacing: 6) {
                        if state.isGeneratingVoiceProfile {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "sparkles")
                                .font(.system(size: 11))
                        }
                        Text(state.voiceProfile == nil ? "Generate Report" : "Regenerate Report")
                    }
                }
                .buttonStyle(WFAmberButtonStyle(theme: theme, compact: true))
                .disabled(state.isGeneratingVoiceProfile)
            }

            if let report = state.voiceProfile {
                Rectangle().fill(theme.border).frame(height: 1)

                VStack(alignment: .leading, spacing: 6) {
                    Text(report.headline)
                        .font(WFTheme.editorialSerif(size: 22, weight: .medium))
                        .foregroundStyle(theme.textPrimary)
                    Text(report.summary)
                        .font(.system(size: 13))
                        .foregroundStyle(theme.textSecondary)
                        .lineSpacing(3)
                }

                HStack(alignment: .top, spacing: 14) {
                    reportListColumn(title: "Strengths", items: report.topStrengths, icon: "checkmark.circle", tint: theme.emerald)
                    reportListColumn(title: "Vocabulary Highlights", items: report.vocabularyHighlights, icon: "text.quote", tint: theme.accent)
                    reportListColumn(title: "Style Tips", items: report.styleTips, icon: "lightbulb", tint: theme.purple)
                }
            } else {
                Text("Click Generate Report to analyze your rhythm, vocabulary richness, filler reduction, and tone across apps.")
                    .font(.system(size: 13))
                    .foregroundStyle(theme.textMuted)
                    .padding(.vertical, 6)
            }
        }
        .wfCard(theme: theme, cornerRadius: 12, padding: 18)
    }

    private func reportListColumn(title: String, items: [String], icon: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(WFTheme.mono(size: 9.5, weight: .semibold))
                .foregroundStyle(tint)
            if items.isEmpty {
                Text("—")
                    .font(.system(size: 12))
                    .foregroundStyle(theme.textMuted)
            } else {
                ForEach(items, id: \.self) { item in
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: icon)
                            .font(.system(size: 10.5))
                            .foregroundStyle(tint)
                            .padding(.top, 2)
                        Text(item)
                            .font(.system(size: 12))
                            .foregroundStyle(theme.textSecondary)
                            .lineSpacing(2)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(theme.elevated)
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(theme.border, lineWidth: 1))
        )
    }
}
