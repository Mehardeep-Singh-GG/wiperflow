import AppKit
import Foundation
import SwiftUI

// MARK: - Hex Color Helper

public extension Color {
    init(hex: UInt32, alpha: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }
}

// MARK: - Editorial Obsidian & Studio Light Theme

public struct WFTheme: Equatable, Sendable {
    public let isDark: Bool
    public let canvas: Color
    public let surface: Color
    public let elevated: Color
    public let recessed: Color
    public let border: Color
    public let borderStrong: Color
    public let textPrimary: Color
    public let textSecondary: Color
    public let textMuted: Color
    public let accent: Color
    public let accentHover: Color
    public let accentText: Color
    public let accentSoft: Color
    public let lavenderPillBg: Color
    public let lavenderPillText: Color
    public let coral: Color
    public let coralSoft: Color
    public let emerald: Color
    public let emeraldSoft: Color
    public let purple: Color
    public let purpleSoft: Color

    // Atmospheric hero panel stays deep matte obsidian in both themes for editorial contrast
    public let heroSurface: Color
    public let heroElevated: Color
    public let heroBorder: Color
    public let heroTextPrimary: Color
    public let heroTextMuted: Color

    public static let dark = WFTheme(
        isDark: true,
        canvas: Color(hex: 0x0B0B0D),
        surface: Color(hex: 0x121215),
        elevated: Color(hex: 0x16161B),
        recessed: Color(hex: 0x0E0E11),
        border: Color.white.opacity(0.085),
        borderStrong: Color.white.opacity(0.14),
        textPrimary: Color(hex: 0xFFFFFF),
        textSecondary: Color(hex: 0xD0D0D8),
        textMuted: Color(hex: 0x8E8E98),
        accent: Color(hex: 0xF4A236),
        accentHover: Color(hex: 0xFBB24C),
        accentText: Color(hex: 0x14110B),
        accentSoft: Color(hex: 0xF4A236, alpha: 0.12),
        lavenderPillBg: Color(hex: 0x282338),
        lavenderPillText: Color(hex: 0xD6CCFF),
        coral: Color(hex: 0xFF5A5F),
        coralSoft: Color(hex: 0xFF5A5F, alpha: 0.14),
        emerald: Color(hex: 0x34C785),
        emeraldSoft: Color(hex: 0x34C785, alpha: 0.14),
        purple: Color(hex: 0xB4A2F6),
        purpleSoft: Color(hex: 0xB4A2F6, alpha: 0.14),
        heroSurface: Color(hex: 0x111114),
        heroElevated: Color(hex: 0x1C1C22),
        heroBorder: Color.white.opacity(0.09),
        heroTextPrimary: Color(hex: 0xFFFFFF),
        heroTextMuted: Color(hex: 0xA8A8B2)
    )

    public static let light = WFTheme(
        isDark: false,
        canvas: Color(hex: 0xFFFFFF),
        surface: Color(hex: 0xF7F7FA),
        elevated: Color(hex: 0xFFFFFF),
        recessed: Color(hex: 0xF3F4F6),
        border: Color.black.opacity(0.08),
        borderStrong: Color.black.opacity(0.14),
        textPrimary: Color(hex: 0x0D0D10),
        textSecondary: Color(hex: 0x3E3E46),
        textMuted: Color(hex: 0x6E6E78),
        accent: Color(hex: 0xD98A1C),
        accentHover: Color(hex: 0xC47B14),
        accentText: Color(hex: 0xFFFFFF),
        accentSoft: Color(hex: 0xD98A1C, alpha: 0.11),
        lavenderPillBg: Color(hex: 0xEEEAFD),
        lavenderPillText: Color(hex: 0x5138A8),
        coral: Color(hex: 0xDC3E44),
        coralSoft: Color(hex: 0xDC3E44, alpha: 0.10),
        emerald: Color(hex: 0x1C9956),
        emeraldSoft: Color(hex: 0x1C9956, alpha: 0.11),
        purple: Color(hex: 0x6F52CC),
        purpleSoft: Color(hex: 0x6F52CC, alpha: 0.11),
        heroSurface: Color(hex: 0x121215),
        heroElevated: Color(hex: 0x1C1C22),
        heroBorder: Color.white.opacity(0.09),
        heroTextPrimary: Color(hex: 0xFFFFFF),
        heroTextMuted: Color(hex: 0xA8A8B2)
    )

    public static func resolve(_ preference: AppearancePreference, systemScheme: ColorScheme) -> WFTheme {
        switch preference {
        case .dark:
            return .dark
        case .light:
            return .light
        case .system:
            return systemScheme == .dark ? .dark : .light
        }
    }

    public static func editorialSerif(size: CGFloat, weight: Font.Weight = .medium) -> Font {
        .system(size: size, weight: weight, design: .serif)
    }

    public static func mono(size: CGFloat, weight: Font.Weight = .medium) -> Font {
        .system(size: size, weight: weight, design: .monospaced).monospacedDigit()
    }
}

// MARK: - Brand Logo Mark

public struct WFBrandMark: View {
    public var size: CGFloat
    public var color: Color
    public var isAnimating: Bool

    private let baseHeights: [CGFloat] = [0.38, 0.72, 1.0, 0.62, 0.42]

    public init(size: CGFloat = 18, color: Color = Color(hex: 0xF5A623), isAnimating: Bool = false) {
        self.size = size
        self.color = color
        self.isAnimating = isAnimating
    }

    public var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isAnimating)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: max(1.8, size * 0.13)) {
                ForEach(0..<baseHeights.count, id: \.self) { index in
                    let wave: CGFloat = isAnimating
                        ? CGFloat(0.5 + 0.5 * sin(t * 7.5 + Double(index) * 1.15))
                        : 1.0
                    let ratio = isAnimating ? (0.28 + 0.72 * baseHeights[index] * wave) : baseHeights[index]
                    Capsule(style: .continuous)
                        .fill(color)
                        .frame(
                            width: max(2.0, size * 0.13),
                            height: max(3.0, size * ratio)
                        )
                }
            }
            .frame(height: size)
        }
    }
}

// MARK: - KeyCap Pill

public struct WFKeyCap: View {
    public let label: String
    public let theme: WFTheme
    public var onDarkHero: Bool
    public var compact: Bool

    public init(
        _ label: String,
        theme: WFTheme,
        onDarkHero: Bool = false,
        compact: Bool = false
    ) {
        self.label = label
        self.theme = theme
        self.onDarkHero = onDarkHero
        self.compact = compact
    }

    public var body: some View {
        let bg = onDarkHero ? Color(hex: 0x24242C) : theme.elevated
        let border = onDarkHero ? Color(hex: 0x3A3A46) : theme.borderStrong
        let fg = onDarkHero ? Color(hex: 0xF4F3EF) : theme.textPrimary
        let lip = onDarkHero ? Color(hex: 0x0A0A0D) : (theme.isDark ? Color(hex: 0x08080A) : Color(hex: 0xD4D4DC))

        Text(label)
            .font(WFTheme.mono(size: compact ? 10 : 11, weight: .semibold))
            .foregroundStyle(fg)
            .padding(.horizontal, compact ? 6 : 8)
            .padding(.vertical, compact ? 2.5 : 3.5)
            .background(
                RoundedRectangle(cornerRadius: compact ? 5 : 6, style: .continuous)
                    .fill(bg)
                    .overlay(
                        RoundedRectangle(cornerRadius: compact ? 5 : 6, style: .continuous)
                            .strokeBorder(border, lineWidth: 1)
                    )
                    .background(
                        RoundedRectangle(cornerRadius: compact ? 5 : 6, style: .continuous)
                            .fill(lip)
                            .offset(y: 1.5)
                    )
            )
            .fixedSize()
    }
}

// MARK: - Monospace Engine / Latency Badge

public struct WFEngineBadge: View {
    public let text: String
    public let theme: WFTheme
    public var tint: Color?
    public var dotColor: Color?

    public init(
        _ text: String,
        theme: WFTheme,
        tint: Color? = nil,
        dotColor: Color? = nil
    ) {
        self.text = text
        self.theme = theme
        self.tint = tint
        self.dotColor = dotColor
    }

    public var body: some View {
        let fg = tint ?? theme.textMuted
        let bg = tint.map { $0.opacity(theme.isDark ? 0.13 : 0.10) } ?? theme.elevated
        let stroke = tint.map { $0.opacity(0.28) } ?? theme.border

        HStack(spacing: 4.5) {
            if let dotColor {
                Circle()
                    .fill(dotColor)
                    .frame(width: 5, height: 5)
            }
            Text(text)
                .font(WFTheme.mono(size: 10.5, weight: .medium))
                .foregroundStyle(fg)
                .lineLimit(1)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(
            Capsule(style: .continuous)
                .fill(bg)
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(stroke, lineWidth: 1)
                )
        )
        .fixedSize()
    }
}

// MARK: - Status Dot

public struct WFStatusDot: View {
    public let color: Color
    public var size: CGFloat
    public var isPulsing: Bool

    @State private var pulse = false

    public init(color: Color, size: CGFloat = 7, isPulsing: Bool = false) {
        self.color = color
        self.size = size
        self.isPulsing = isPulsing
    }

    public var body: some View {
        ZStack {
            if isPulsing {
                Circle()
                    .stroke(color.opacity(pulse ? 0 : 0.55), lineWidth: 1.5)
                    .frame(width: size * (pulse ? 2.4 : 1.0), height: size * (pulse ? 2.4 : 1.0))
                    .animation(.easeOut(duration: 1.15).repeatForever(autoreverses: false), value: pulse)
            }
            Circle()
                .fill(color)
                .frame(width: size, height: size)
        }
        .frame(width: size * 2, height: size * 2)
        .onAppear {
            if isPulsing {
                pulse = true
            }
        }
        .onChange(of: isPulsing) { _, active in
            pulse = active
        }
    }
}

// MARK: - Card Modifier

public struct WFCardModifier: ViewModifier {
    public let theme: WFTheme
    public let cornerRadius: CGFloat
    public let elevated: Bool
    public let padding: CGFloat

    public init(theme: WFTheme, cornerRadius: CGFloat = 12, elevated: Bool = false, padding: CGFloat = 16) {
        self.theme = theme
        self.cornerRadius = cornerRadius
        self.elevated = elevated
        self.padding = padding
    }

    public func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(elevated ? theme.elevated : theme.surface)
                    .overlay(
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .strokeBorder(theme.border, lineWidth: 1)
                    )
                    .shadow(
                        color: theme.isDark ? .clear : Color.black.opacity(0.04),
                        radius: 6,
                        x: 0,
                        y: 2
                    )
            )
    }
}

public extension View {
    func wfCard(
        theme: WFTheme,
        cornerRadius: CGFloat = 12,
        elevated: Bool = false,
        padding: CGFloat = 16
    ) -> some View {
        modifier(WFCardModifier(theme: theme, cornerRadius: cornerRadius, elevated: elevated, padding: padding))
    }
}

// MARK: - Native macOS Vibrancy Helper

public struct WFVisualEffectView: NSViewRepresentable {
    public var material: NSVisualEffectView.Material
    public var blendingMode: NSVisualEffectView.BlendingMode

    public init(
        material: NSVisualEffectView.Material = .sidebar,
        blendingMode: NSVisualEffectView.BlendingMode = .behindWindow
    ) {
        self.material = material
        self.blendingMode = blendingMode
    }

    public func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        return view
    }

    public func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
    }
}

// MARK: - Button Styles

public struct WFWhiteButtonStyle: ButtonStyle {
    public var compact: Bool

    public init(compact: Bool = false) {
        self.compact = compact
    }

    public func makeBody(configuration: Configuration) -> some View {
        WFWhiteButtonBody(configuration: configuration, compact: compact)
    }

    private struct WFWhiteButtonBody: View {
        let configuration: Configuration
        let compact: Bool
        @State private var isHovered = false

        var body: some View {
            configuration.label
                .font(.system(size: compact ? 12 : 12.5, weight: .semibold))
                .foregroundStyle(Color(hex: 0x111113))
                .padding(.horizontal, compact ? 12 : 16)
                .padding(.vertical, compact ? 6 : 7.5)
                .background(
                    RoundedRectangle(cornerRadius: compact ? 7 : 8, style: .continuous)
                        .fill(isHovered ? Color.white : Color(hex: 0xF2F2F4))
                )
                .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
                .animation(.spring(response: 0.2, dampingFraction: 0.8), value: configuration.isPressed)
                .onHover { isHovered = $0 }
        }
    }
}

public struct WFAmberButtonStyle: ButtonStyle {
    public let theme: WFTheme
    public var compact: Bool

    public init(theme: WFTheme, compact: Bool = false) {
        self.theme = theme
        self.compact = compact
    }

    public func makeBody(configuration: Configuration) -> some View {
        WFAmberButtonBody(
            configuration: configuration,
            theme: theme,
            compact: compact
        )
    }

    private struct WFAmberButtonBody: View {
        let configuration: Configuration
        let theme: WFTheme
        let compact: Bool
        @State private var isHovered = false

        var body: some View {
            configuration.label
                .font(.system(size: compact ? 12 : 13, weight: .semibold))
                .foregroundStyle(theme.accentText)
                .padding(.horizontal, compact ? 11 : 14)
                .padding(.vertical, compact ? 6 : 8)
                .background(
                    RoundedRectangle(cornerRadius: compact ? 7 : 8, style: .continuous)
                        .fill(isHovered ? theme.accentHover : theme.accent)
                )
                .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
                .animation(.spring(response: 0.2, dampingFraction: 0.78), value: configuration.isPressed)
                .onHover { isHovered = $0 }
        }
    }
}

public struct WFGhostButtonStyle: ButtonStyle {
    public let theme: WFTheme
    public var compact: Bool
    public var onDarkHero: Bool

    public init(theme: WFTheme, compact: Bool = false, onDarkHero: Bool = false) {
        self.theme = theme
        self.compact = compact
        self.onDarkHero = onDarkHero
    }

    public func makeBody(configuration: Configuration) -> some View {
        WFGhostButtonBody(
            configuration: configuration,
            theme: theme,
            compact: compact,
            onDarkHero: onDarkHero
        )
    }

    private struct WFGhostButtonBody: View {
        let configuration: Configuration
        let theme: WFTheme
        let compact: Bool
        let onDarkHero: Bool
        @State private var isHovered = false

        var body: some View {
            let fg = onDarkHero ? Color(hex: 0xF4F3EF) : theme.textPrimary
            let bg = onDarkHero
                ? (isHovered ? Color(hex: 0x262630) : Color(hex: 0x1D1D24))
                : (isHovered ? theme.elevated : theme.surface)
            let stroke = onDarkHero ? Color(hex: 0x353542) : (isHovered ? theme.borderStrong : theme.border)

            return configuration.label
                .font(.system(size: compact ? 12 : 13, weight: .medium))
                .foregroundStyle(fg)
                .padding(.horizontal, compact ? 10 : 13)
                .padding(.vertical, compact ? 6 : 8)
                .background(
                    RoundedRectangle(cornerRadius: compact ? 7 : 8, style: .continuous)
                        .fill(bg)
                        .overlay(
                            RoundedRectangle(cornerRadius: compact ? 7 : 8, style: .continuous)
                                .strokeBorder(stroke, lineWidth: 1)
                        )
                )
                .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
                .animation(.spring(response: 0.2, dampingFraction: 0.8), value: configuration.isPressed)
                .onHover { isHovered = $0 }
        }
    }
}

// MARK: - Live Audio Mini-Meter

public struct WFLiveMiniMeter: View {
    public let levels: [Float]
    public let color: Color
    public let trackColor: Color
    public var barCount: Int
    public var height: CGFloat

    public init(
        levels: [Float],
        color: Color,
        trackColor: Color = Color(hex: 0x2A2A32),
        barCount: Int = 14,
        height: CGFloat = 18
    ) {
        self.levels = levels
        self.color = color
        self.trackColor = trackColor
        self.barCount = barCount
        self.height = height
    }

    public var body: some View {
        HStack(alignment: .center, spacing: 2.2) {
            ForEach(0..<barCount, id: \.self) { idx in
                let sampleIndex = levels.isEmpty ? 0 : (idx * levels.count) / max(1, barCount)
                let raw = levels.indices.contains(sampleIndex) ? levels[sampleIndex] : 0
                let clamped = max(0.12, min(1.0, CGFloat(raw) * 1.45))
                Capsule(style: .continuous)
                    .fill(raw > 0.04 ? color : trackColor)
                    .frame(width: 2.5, height: max(3, height * clamped))
                    .animation(.easeOut(duration: 0.09), value: raw)
            }
        }
        .frame(height: height)
    }
}

// MARK: - Clipboard & Formatting Helpers

public enum WFClipboard {
    public static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

public enum WFFormat {
    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "h:mm a"
        return f
    }()

    private static let dayHeaderFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "EEEE, MMM d"
        return f
    }()

    private static let shortDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MMM d"
        return f
    }()

    private static let weekdayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "EEE"
        return f
    }()

    public static func time(_ date: Date) -> String {
        timeFormatter.string(from: date)
    }

    public static func shortDate(_ date: Date) -> String {
        shortDateFormatter.string(from: date)
    }

    public static func weekday(_ date: Date) -> String {
        weekdayFormatter.string(from: date)
    }

    public static func daySectionHeader(_ date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) { return "TODAY" }
        if cal.isDateInYesterday(date) { return "YESTERDAY" }
        return dayHeaderFormatter.string(from: date).uppercased()
    }

    public static func elapsed(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }

    public static func latency(_ ms: Double) -> String {
        if ms <= 0 { return "—" }
        if ms >= 1000 {
            return String(format: "%.1fs", ms / 1000.0)
        }
        return "\(Int(ms.rounded()))ms"
    }

    public static func compactNumber(_ value: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        return formatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }

    public static func timeSaved(minutes: Double) -> String {
        if minutes < 1 { return "0m" }
        if minutes < 60 { return "\(Int(minutes.rounded()))m" }
        let hrs = minutes / 60.0
        return hrs >= 10 ? String(format: "%.0fh", hrs) : String(format: "%.1fh", hrs)
    }
}

// MARK: - Hairline Section Header

public struct WFSectionLabel: View {
    public let title: String
    public let theme: WFTheme

    public init(_ title: String, theme: WFTheme) {
        self.title = title
        self.theme = theme
    }

    public var body: some View {
        Text(title.uppercased())
            .font(WFTheme.mono(size: 10.5, weight: .semibold))
            .tracking(0.9)
            .foregroundStyle(theme.textMuted)
    }
}

// MARK: - Empty State Panel

public struct WFEmptyStateView: View {
    public let icon: String
    public let title: String
    public let subtitle: String
    public let theme: WFTheme

    public init(icon: String, title: String, subtitle: String, theme: WFTheme) {
        self.icon = icon
        self.title = title
        self.subtitle = subtitle
        self.theme = theme
    }

    public var body: some View {
        VStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(theme.elevated)
                    .overlay(Circle().strokeBorder(theme.border, lineWidth: 1))
                    .frame(width: 46, height: 46)
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(theme.textMuted)
            }
            Text(title)
                .font(WFTheme.editorialSerif(size: 20, weight: .medium))
                .foregroundStyle(theme.textPrimary)
            Text(subtitle)
                .font(.system(size: 13))
                .foregroundStyle(theme.textMuted)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
        }
        .padding(28)
    }
}
