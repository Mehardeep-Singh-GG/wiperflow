import Foundation
import AppKit
import SwiftUI
import Observation

/// Non-activating Apple Dynamic Island floating HUD pill for serene, zero-clutter dictation feedback.
@MainActor
public final class FloatingHUDController {
    public var onStopTapped: (() -> Void)?
    public var onCancelTapped: (() -> Void)?
    public var onRevertTapped: (() -> Void)?

    private var panel: NSPanel?
    private let viewModel = HUDViewModel()
    private var autoHideTask: Task<Void, Never>?
    private var lastPosition: HUDPosition = .bottomCenter
    private var currentSize: CGSize = CGSize(width: 176, height: 38)

    public init() {
        viewModel.onStop = { [weak self] in self?.onStopTapped?() }
        viewModel.onCancel = { [weak self] in self?.onCancelTapped?() }
        viewModel.onRevert = { [weak self] in self?.onRevertTapped?() }
    }

    public func update(_ snapshot: HUDStateSnapshot, position: HUDPosition) {
        autoHideTask?.cancel()
        autoHideTask = nil

        lastPosition = position
        viewModel.isPreview = false
        viewModel.snapshot = snapshot

        switch snapshot.phase {
        case .idle:
            if snapshot.statusMessage.isEmpty {
                hide()
                return
            }
            showPanel(size: CGSize(width: 180, height: 36), position: position, interactive: false)
            scheduleAutoHide(after: 1.8)

        case .warmingUp, .recording:
            let hasTranscript = !snapshot.partialTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let width: CGFloat = hasTranscript ? 380 : (snapshot.isLockedHandsFree ? 220 : 186)
            let height: CGFloat = hasTranscript ? 80 : 40
            showPanel(size: CGSize(width: width, height: height), position: position, interactive: true)

        case .transcribing, .polishing, .pasting:
            showPanel(size: CGSize(width: 172, height: 36), position: position, interactive: false)

        case .completed:
            showPanel(size: CGSize(width: 212, height: 36), position: position, interactive: true)
            scheduleAutoHide(after: 0.85)

        case .error, .cancelled:
            showPanel(size: CGSize(width: 260, height: 36), position: position, interactive: false)
            scheduleAutoHide(after: 2.1)
        }
    }

    public func showPreview(_ snapshot: HUDStateSnapshot, position: HUDPosition) {
        autoHideTask?.cancel()
        autoHideTask = nil

        lastPosition = position
        var previewSnap = snapshot
        previewSnap.phase = .recording
        previewSnap.mode = .dictate
        previewSnap.partialTranscript = ""
        previewSnap.audioLevels = (0..<24).map { idx -> Float in
            let x: Double = Double(idx) / 23.0
            let arch: Double = sin(x * Double.pi)
            let ripple: Double = 0.58 + 0.42 * abs(sin(x * 9.5))
            return Float(0.24 + 0.72 * arch * ripple)
        }
        previewSnap.elapsedSeconds = 4
        previewSnap.isLockedHandsFree = false

        viewModel.isPreview = true
        viewModel.snapshot = previewSnap

        showPanel(size: CGSize(width: 186, height: 40), position: position, interactive: true)
        scheduleAutoHide(after: 3.5)
    }

    public func hide() {
        autoHideTask?.cancel()
        autoHideTask = nil
        guard let panel else { return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.12
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak panel] in
            Task { @MainActor in
                if let panel, panel.alphaValue <= 0.05 {
                    panel.orderOut(nil)
                }
            }
        })
    }

    // MARK: - Panel Lifecycle & Positioning

    private func ensurePanel() -> NSPanel {
        if let panel { return panel }

        let initialRect = NSRect(origin: .zero, size: currentSize)
        let panel = NSPanel(
            contentRect: initialRect,
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isMovableByWindowBackground = false
        panel.alphaValue = 0

        let hosting = NSHostingView(rootView: FloatingHUDView(model: viewModel))
        hosting.frame = initialRect
        hosting.autoresizingMask = [.width, .height]
        panel.contentView = hosting

        self.panel = panel
        return panel
    }

    private func showPanel(size: CGSize, position: HUDPosition, interactive: Bool) {
        let panel = ensurePanel()
        panel.ignoresMouseEvents = !interactive

        // Avoid re-triggering NSAnimationContext setFrame on every audio level update (prevents 45fps thrash).
        if panel.isVisible && panel.alphaValue > 0.9 && size == currentSize && position == lastPosition {
            return
        }

        currentSize = size
        lastPosition = position

        let frame = computeFrame(size: size, position: position)
        let isAlreadyVisible = panel.isVisible && panel.alphaValue > 0.1

        if isAlreadyVisible {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.16
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().setFrame(frame, display: true)
                panel.animator().alphaValue = 1
            }
        } else {
            panel.setFrame(frame, display: true)
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.18
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1
            }
        }
    }

    private func computeFrame(size: CGSize, position: HUDPosition) -> NSRect {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first

        guard let screen else {
            return NSRect(origin: CGPoint(x: 400, y: 120), size: size)
        }

        let vf = screen.visibleFrame
        var origin = CGPoint.zero

        switch position {
        case .bottomCenter:
            origin.x = vf.midX - size.width / 2
            origin.y = vf.minY + 26

        case .topCenter:
            origin.x = screen.frame.midX - size.width / 2
            let topInset: CGFloat = screen.safeAreaInsets.top > 0 ? screen.safeAreaInsets.top + 8 : 34
            origin.y = screen.frame.maxY - size.height - topInset

        case .nearCursor:
            let margin: CGFloat = 16
            let rawX = mouse.x - size.width / 2
            let rawY = mouse.y + 24
            origin.x = min(max(rawX, vf.minX + margin), vf.maxX - size.width - margin)
            origin.y = min(max(rawY, vf.minY + margin), vf.maxY - size.height - margin)
        }

        return NSRect(origin: origin, size: size)
    }

    private func scheduleAutoHide(after seconds: TimeInterval) {
        autoHideTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.hide()
        }
    }
}

// MARK: - HUD View Model & Minimal Dynamic Island View

@MainActor
@Observable
private final class HUDViewModel {
    var snapshot: HUDStateSnapshot = HUDStateSnapshot()
    var isPreview: Bool = false
    var onStop: (() -> Void)?
    var onCancel: (() -> Void)?
    var onRevert: (() -> Void)?
}

private struct FloatingHUDView: View {
    @Bindable var model: HUDViewModel
    @State private var isHovered = false

    private static let amber = Color(red: 0.957, green: 0.635, blue: 0.212)   // #F4A236
    private static let coral = Color(red: 1.0, green: 0.353, blue: 0.373)     // #FF5A5F
    private static let emerald = Color(red: 0.204, green: 0.780, blue: 0.522) // #34C785
    private static let ink = Color(red: 0.96, green: 0.96, blue: 0.97)
    private static let muted = Color(red: 0.64, green: 0.64, blue: 0.69)

    var body: some View {
        let snap = model.snapshot
        let hasTranscript = (snap.phase == .recording || snap.phase == .warmingUp)
            && !snap.partialTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let cornerRadius: CGFloat = hasTranscript ? 18 : 19

        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(Color(red: 0.06, green: 0.06, blue: 0.07).opacity(0.86))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.75)
                )

            content(for: snap, hasTranscript: hasTranscript)
                .padding(.horizontal, hasTranscript ? 14 : 13)
                .padding(.vertical, hasTranscript ? 9 : 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .preferredColorScheme(.dark)
        .onHover { isHovered = $0 }
    }

    @ViewBuilder
    private func content(for snap: HUDStateSnapshot, hasTranscript: Bool) -> some View {
        switch snap.phase {
        case .warmingUp, .recording:
            recordingContent(snap, hasTranscript: hasTranscript)
        case .transcribing, .polishing, .pasting:
            processingContent(snap)
        case .completed:
            completedContent(snap)
        case .error, .cancelled:
            statusContent(snap, isError: snap.phase == .error)
        case .idle:
            Text(snap.statusMessage)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Self.ink.opacity(0.9))
                .lineLimit(1)
        }
    }

    private func recordingContent(_ snap: HUDStateSnapshot, hasTranscript: Bool) -> some View {
        let trimmed = snap.partialTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        let showControls = isHovered || snap.isLockedHandsFree

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 9) {
                Circle()
                    .fill(snap.phase == .recording ? Self.coral : Self.amber)
                    .frame(width: 6.5, height: 6.5)

                FluidWaveformCanvas(
                    levels: snap.audioLevels,
                    barCount: 18,
                    color: snap.mode == .translate ? Self.amber : Self.ink
                )
                .frame(width: hasTranscript ? 84 : 82, height: 22)

                Spacer(minLength: 2)

                if showControls {
                    Button { model.onCancel?() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(Self.muted)
                            .frame(width: 18, height: 18)
                            .background(Color.white.opacity(0.10), in: Circle())
                    }
                    .buttonStyle(.plain)

                    Button { model.onStop?() } label: {
                        RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                            .fill(Self.coral)
                            .frame(width: 8, height: 8)
                            .frame(width: 18, height: 18)
                            .background(Self.coral.opacity(0.20), in: Circle())
                    }
                    .buttonStyle(.plain)
                } else {
                    Text(formatDuration(snap.elapsedSeconds))
                        .font(.system(size: 11, weight: .medium, design: .monospaced).monospacedDigit())
                        .foregroundStyle(Self.ink.opacity(0.82))
                }
            }

            if hasTranscript {
                Text(trimmed)
                    .font(.system(size: 12.5, weight: .regular))
                    .foregroundStyle(Self.ink.opacity(0.92))
                    .lineLimit(2)
                    .truncationMode(.head)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func processingContent(_ snap: HUDStateSnapshot) -> some View {
        let label: String = {
            if !snap.statusMessage.isEmpty { return snap.statusMessage }
            switch snap.phase {
            case .transcribing: return "Transcribing"
            case .polishing: return "Refining"
            case .pasting: return "Inserting"
            default: return "Working"
            }
        }()

        return HStack(spacing: 8) {
            ProgressView()
                .controlSize(.mini)
                .tint(Self.ink.opacity(0.85))
            Text(label)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Self.ink.opacity(0.92))
                .lineLimit(1)
        }
    }

    private func completedContent(_ snap: HUDStateSnapshot) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark")
                .font(.system(size: 10.5, weight: .bold))
                .foregroundStyle(Self.emerald)

            let ms = Int(snap.lastLatencyMs.rounded())
            let summary = snap.lastWordCount > 0
                ? "\(snap.lastWordCount)w · \(ms)ms"
                : (snap.statusMessage.isEmpty ? "Done" : snap.statusMessage)

            Text(summary)
                .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                .foregroundStyle(Self.ink.opacity(0.92))
                .lineLimit(1)

            Spacer(minLength: 2)

            Button { model.onRevert?() } label: {
                Text("Raw")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Self.muted)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color.white.opacity(0.08), in: Capsule())
            }
            .buttonStyle(.plain)
        }
    }

    private func statusContent(_ snap: HUDStateSnapshot, isError: Bool) -> some View {
        HStack(spacing: 7) {
            Circle()
                .fill(isError ? Self.coral : Self.muted)
                .frame(width: 6, height: 6)
            Text(snap.statusMessage.isEmpty ? (isError ? "Dictation error" : "Cancelled") : snap.statusMessage)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Self.ink.opacity(0.92))
                .lineLimit(1)
                .truncationMode(.tail)
        }
    }

    private func formatDuration(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

private struct FluidWaveformCanvas: View {
    let levels: [Float]
    let barCount: Int
    let color: Color

    var body: some View {
        Canvas { context, size in
            let spacing: CGFloat = 2.2
            let totalGap = spacing * CGFloat(max(0, barCount - 1))
            let barW = max(1.8, (size.width - totalGap) / CGFloat(max(1, barCount)))
            let midY = size.height / 2

            for i in 0..<barCount {
                let sampleIdx = levels.isEmpty ? 0 : (i * levels.count) / max(1, barCount)
                let raw = levels.indices.contains(sampleIdx) ? levels[sampleIdx] : 0
                let normalized = max(0.0, min(1.0, CGFloat(raw)))
                let h = max(2.5, normalized * size.height)
                let x = CGFloat(i) * (barW + spacing)
                let rect = CGRect(x: x, y: midY - h / 2, width: barW, height: h)
                let alpha = 0.34 + 0.66 * Double(normalized)
                context.fill(Path(roundedRect: rect, cornerRadius: barW / 2), with: .color(color.opacity(alpha)))
            }
        }
    }
}
