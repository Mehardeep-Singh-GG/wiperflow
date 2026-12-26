import SwiftUI
import AppKit

public struct MainWindowView: View {
    @Bindable public var state: CoordinatorState
    @Environment(\.colorScheme) private var systemScheme

    public init(state: CoordinatorState) {
        self.state = state
    }

    private var theme: WFTheme {
        WFTheme.resolve(state.settings.appearance, systemScheme: systemScheme)
    }

    private var resolvedColorScheme: ColorScheme? {
        switch state.settings.appearance {
        case .dark: return .dark
        case .light: return .light
        case .system: return nil
        }
    }

    private var isRecordingActive: Bool {
        state.phase == .recording || state.phase == .warmingUp
    }

    private var permissionsReady: Bool {
        state.permissions.accessibilityTrusted && state.eventTapActive
    }

    public var body: some View {
        ZStack(alignment: .topTrailing) {
            HStack(spacing: 0) {
                sidebar
                    .frame(width: 224)
                    .background(theme.surface)
                    .overlay(alignment: .trailing) {
                        Rectangle()
                            .fill(theme.border)
                            .frame(width: 1)
                    }

                VStack(spacing: 0) {
                    topBar
                        .frame(height: 48)
                        .background(theme.canvas)

                    contentStage
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(theme.canvas)
                }
            }
            .background(theme.canvas)

            if let banner = state.statusBanner {
                toastOverlay(banner)
                    .padding(.top, 56)
                    .padding(.trailing, 20)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(20)
            }
        }
        .animation(.spring(response: 0.28, dampingFraction: 0.88), value: state.statusBanner)
        .frame(minWidth: 1020, minHeight: 680)
        .preferredColorScheme(resolvedColorScheme)
        .onChange(of: state.settings.appearance) { _, newValue in
            switch newValue {
            case .dark:
                NSApp.appearance = NSAppearance(named: .darkAqua)
                NSApp.windows.filter { $0.title == "WiperFlow" }.forEach {
                    $0.backgroundColor = NSColor(srgbRed: 0x0B / 255.0, green: 0x0B / 255.0, blue: 0x0D / 255.0, alpha: 1.0)
                }
            case .light:
                NSApp.appearance = NSAppearance(named: .aqua)
                NSApp.windows.filter { $0.title == "WiperFlow" }.forEach {
                    $0.backgroundColor = NSColor.white
                }
            case .system:
                NSApp.appearance = nil
                NSApp.windows.filter { $0.title == "WiperFlow" }.forEach {
                    $0.backgroundColor = NSColor.windowBackgroundColor
                }
            }
        }
        .onChange(of: state.settings.hotkeyTrigger) { _, _ in
            state.onRefreshData?()
        }
        .onChange(of: state.settings.doubleTapHandsFreeEnabled) { _, _ in
            state.onRefreshData?()
        }
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Simple serene wordmark (clears macOS traffic lights cleanly)
            HStack(spacing: 8) {
                WFBrandMark(size: 16, color: theme.textPrimary, isAnimating: isRecordingActive)
                Text("Flow")
                    .font(.system(size: 17, weight: .semibold, design: .rounded))
                    .foregroundStyle(theme.textPrimary)
                Spacer()
            }
            .padding(.horizontal, 18)
            .padding(.top, 42)
            .padding(.bottom, 18)

            // Primary Navigation
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(DashboardTab.primaryTabs) { tab in
                        SidebarNavRow(
                            tab: tab,
                            isSelected: state.selectedTab == tab,
                            showsLiveDot: tab == .notetaker && state.isMeetingRecording,
                            theme: theme
                        ) {
                            withAnimation(.spring(response: 0.26, dampingFraction: 0.88)) {
                                state.selectedTab = tab
                            }
                        }
                    }
                }
                .padding(.horizontal, 10)
            }

            Spacer(minLength: 12)

            // Quiet Setup Checklist Card (Wispr-inspired recessed well)
            setupCard
                .padding(.horizontal, 12)
                .padding(.bottom, 10)

            // Subtle Wispr coexistence indicator only if still running
            if state.wisprFlowRunning {
                HStack(spacing: 6) {
                    Circle().fill(theme.accent).frame(width: 5, height: 5)
                    Text("Original Wispr running")
                        .font(.system(size: 10.5))
                        .foregroundStyle(theme.textMuted)
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 6)
            }

            Rectangle()
                .fill(theme.border)
                .frame(height: 1)
                .padding(.horizontal, 14)

            SidebarNavRow(
                tab: .settings,
                isSelected: state.selectedTab == .settings,
                showsAttentionDot: !permissionsReady,
                theme: theme
            ) {
                withAnimation(.spring(response: 0.26, dampingFraction: 0.88)) {
                    state.selectedTab = .settings
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 10)
        }
    }

    private var setupCard: some View {
        let step1 = state.settings.triedDictation || state.stats.totalDictations > 0
        let step2 = state.settings.connectedCalendar || state.permissions.calendarAuthorized
        let step3 = state.settings.importedFromWispr || !state.dictionaryEntries.isEmpty
        let step4 = permissionsReady
        let doneCount = [step1, step2, step3, step4].filter { $0 }.count
        let progress = Double(doneCount) / 4.0

        return VStack(alignment: .leading, spacing: 9) {
            Text("Setup WiperFlow")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(theme.textPrimary)

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(theme.isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.08)).frame(height: 3)
                    Capsule()
                        .fill(doneCount == 4 ? theme.emerald : theme.accent.opacity(0.85))
                        .frame(width: max(0, geo.size.width * progress), height: 3)
                        .animation(.spring(response: 0.35, dampingFraction: 0.84), value: progress)
                }
            }
            .frame(height: 3)

            VStack(alignment: .leading, spacing: 6) {
                setupRow("Try dictation", done: step1) {
                    state.selectedTab = .home
                    state.onRunDemoSample?()
                }
                setupRow("Connect calendar", done: step2) {
                    state.selectedTab = .notetaker
                    Task { await state.onConnectCalendar?() }
                }
                setupRow("Dictionary & import", done: step3) {
                    state.selectedTab = .dictionary
                }
                setupRow("Enable fn & paste", done: step4) {
                    state.onRequestAccessibility?()
                }
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(theme.recessed)
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(theme.border, lineWidth: 1)
                )
        )
    }

    private func setupRow(_ title: String, done: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: done ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 11.5, weight: .regular))
                    .foregroundStyle(done ? theme.emerald : theme.textMuted.opacity(0.75))
                Text(title)
                    .font(.system(size: 11.5, weight: .regular))
                    .foregroundStyle(done ? theme.textSecondary : theme.textMuted)
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Minimal Apple Top Bar

    private var topBar: some View {
        HStack(spacing: 10) {
            Spacer()

            // Live processing indicator (only while actively working)
            if state.phase == .transcribing || state.phase == .polishing || state.phase == .pasting {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text(phaseLabel(state.phase))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(theme.textSecondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4.5)
                .background(Capsule().fill(theme.elevated))
            }

            // Optional update pill when a newer GitHub Release is available
            if let update = state.availableUpdate {
                Button {
                    state.selectedTab = .settings
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.system(size: 11))
                        Text("↑ \(update.tagName)")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundStyle(theme.accentText)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(theme.accent)
                    )
                }
                .buttonStyle(.plain)
                .help("Update \(update.tagName) is available — click to install in Settings")
            }

            // Quiet 1-click Mode toggle pill (Hinglish + EN Apex ~500ms vs Fast EN Small Q5 ~170ms)
            Button {
                state.onToggleSpeedMode?()
            } label: {
                HStack(spacing: 6) {
                    Circle()
                        .fill(state.whisperServerHealthy ? theme.emerald : theme.accent)
                        .frame(width: 5.5, height: 5.5)
                    Text(state.settings.fastModeEnabled ? "⚡ Fast EN · Metal" : "🇮🇳 Hinglish + EN")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(theme.lavenderPillText)
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(theme.lavenderPillBg)
                )
            }
            .buttonStyle(.plain)
            .help("Click to toggle Hinglish + EN (Apex Q5, ~500ms Roman script) vs Fast EN (Small Q5, ~170ms)")

            // Quick Dictate Button (minimal icon when idle, coral timer pill when recording)
            Button {
                state.onToggleDictation?(.dictate)
            } label: {
                if isRecordingActive {
                    HStack(spacing: 6) {
                        Circle().fill(Color.white).frame(width: 6, height: 6)
                        Text(WFFormat.elapsed(state.recordingElapsedSec))
                            .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                    }
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(theme.coral))
                } else {
                    Image(systemName: "mic")
                        .font(.system(size: 13, weight: .regular))
                        .foregroundStyle(theme.textSecondary)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
            }
            .buttonStyle(.plain)
            .help(isRecordingActive ? "Stop recording" : "Start dictation")

            // Minimal theme toggle icon
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    let next: AppearancePreference = theme.isDark ? .light : .dark
                    state.settings.appearance = next
                    NSApp.appearance = (next == .dark) ? NSAppearance(named: .darkAqua) : NSAppearance(named: .aqua)
                }
            } label: {
                Image(systemName: theme.isDark ? "sun.max" : "moon")
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(theme.textSecondary)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(theme.isDark ? "Studio Light" : "Obsidian Dark")

            // Clean Profile Initial Circle
            Button {
                state.selectedTab = .insights
            } label: {
                Text(String(state.settings.userName.prefix(1)).uppercased())
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(theme.textSecondary)
                    .frame(width: 26, height: 26)
                    .background(
                        Circle()
                            .fill(theme.elevated)
                            .overlay(Circle().strokeBorder(theme.borderStrong, lineWidth: 0.8))
                    )
            }
            .buttonStyle(.plain)
            .help("Insights & Voice Profile")
        }
        .padding(.horizontal, 20)
    }

    private func phaseLabel(_ phase: RecordingPhase) -> String {
        switch phase {
        case .warmingUp: return "Listening"
        case .recording: return "Listening"
        case .transcribing: return "Transcribing"
        case .polishing: return "Refining"
        case .pasting: return "Inserting"
        default: return "Ready"
        }
    }

    // MARK: - Content Stage

    private var contentStage: some View {
        Group {
            switch state.selectedTab {
            case .home:
                HomeView(state: state)
            case .notetaker:
                NotetakerView(state: state)
            case .insights:
                InsightsView(state: state)
            case .dictionary:
                DictionaryView(state: state)
            case .snippets:
                SnippetsView(state: state)
            case .style:
                StyleView(state: state)
            case .transforms:
                TransformsView(state: state)
            case .scratchpad:
                ScratchpadView(state: state)
            case .settings:
                SettingsView(state: state)
            }
        }
        .id(state.selectedTab)
        .transition(.opacity)
        .animation(.easeOut(duration: 0.16), value: state.selectedTab)
    }

    // MARK: - Quiet Toast Overlay

    private func toastOverlay(_ message: String) -> some View {
        HStack(spacing: 8) {
            Circle()
                .fill(theme.emerald)
                .frame(width: 6, height: 6)
            Text(message)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(theme.textPrimary)
                .lineLimit(2)
            Button {
                state.statusBanner = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(theme.textMuted)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(theme.elevated)
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(theme.borderStrong, lineWidth: 1)
                )
        )
        .frame(maxWidth: 360, alignment: .trailing)
    }
}

// MARK: - Serene Sidebar Navigation Row

private struct SidebarNavRow: View {
    let tab: DashboardTab
    let isSelected: Bool
    var showsLiveDot: Bool = false
    var showsAttentionDot: Bool = false
    let theme: WFTheme
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: tab.systemImage)
                    .font(.system(size: 13.5, weight: isSelected ? .medium : .regular))
                    .foregroundStyle(isSelected ? theme.textPrimary : theme.textMuted)
                    .frame(width: 18)

                Text(tab.rawValue)
                    .font(.system(size: 13, weight: isSelected ? .medium : .regular))
                    .foregroundStyle(isSelected ? theme.textPrimary : (isHovered ? theme.textPrimary : theme.textSecondary))

                Spacer()

                if showsLiveDot {
                    Circle().fill(theme.coral).frame(width: 6, height: 6)
                } else if showsAttentionDot {
                    Circle().fill(theme.accent).frame(width: 6, height: 6)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        isSelected
                            ? (theme.isDark ? Color.white.opacity(0.09) : Color.black.opacity(0.065))
                            : (isHovered ? (theme.isDark ? Color.white.opacity(0.045) : Color.black.opacity(0.035)) : Color.clear)
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}
