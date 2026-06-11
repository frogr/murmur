import AppKit
import MurmurCore
import SwiftUI

extension SettingKey where Value == Bool {
    /// Show the always-visible floating mic pill you can click to dictate.
    static let showFloatingMic = SettingKey<Bool>("showFloatingMic", default: true)
}

extension Notification.Name {
    /// Posted when the "Show floating mic" setting changes, so the live HUD
    /// can reconfigure without a relaunch.
    static let murmurFloatingMicChanged = Notification.Name("murmurFloatingMicChanged")
}

/// Model behind the notch: a rolling window of audio levels, an elapsed
/// timer, the live phase, and (once transcribed) the visible transcript plus
/// an optional AI-refined version. The notch is the user's window onto a
/// dictation — text is always shown and copyable, even when no text field is
/// focused in the target app.
@MainActor
final class HUDModel: ObservableObject {
    static let barCount = 28

    @Published var levels: [Float] = Array(repeating: 0, count: HUDModel.barCount)
    @Published var elapsed: TimeInterval = 0
    @Published var phase: Phase = .idle

    /// The rule-cleaned transcript shown after transcription.
    @Published var transcript: String = ""
    /// The AI-refined version, filled in if the LLM finishes in time.
    @Published var aiText: String?

    /// Copy the currently-best text (AI if present, else transcript).
    var onCopy: (() -> Void)?
    /// Re-insert the transcript at the cursor in the target app.
    var onInsert: (() -> Void)?
    /// Swap the inserted text for the AI version.
    var onUseAI: (() -> Void)?
    /// Dismiss the notch immediately (close button).
    var onDismiss: (() -> Void)?
    /// Click the idle pill to start/stop dictation.
    var onToggleStart: (() -> Void)?

    enum Phase: Equatable {
        /// Always-visible resting state: a compact pill you click to dictate.
        case idle
        case listening
        case transcribing
        /// Transcribed and inserted; text is on screen, AI may still arrive.
        case result
    }

    func push(level: Float) {
        levels.removeFirst()
        levels.append(level)
    }

    func reset() {
        levels = Array(repeating: 0, count: Self.barCount)
        elapsed = 0
        phase = .listening
        transcript = ""
        aiText = nil
    }
}

/// Hosting view that responds to the first click even though the notch panel
/// never becomes key (the target app keeps focus) — without this, buttons
/// need two clicks.
private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Borderless floating notch anchored at top-center (under the menu bar /
/// camera notch), Wispr-style. Non-activating so focus stays in the target
/// app. Grows from a compact recording pill into a result card.
@MainActor
final class HUDController {
    private let panel: NSPanel
    let model = HUDModel()
    private var autoHideTask: Task<Void, Never>?
    private var elapsedTimer: Timer?
    private var recordingStart: Date?
    /// When on, the notch never fully hides — it rests as a clickable pill.
    private(set) var persistent = false

    init() {
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 200),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
        let host = FirstMouseHostingView(rootView: NotchView(model: model))
        host.autoresizingMask = [.width, .height]
        panel.contentView = host
    }

    func show() {
        cancelAutoHide()
        model.reset()
        panel.ignoresMouseEvents = true
        recordingStart = Date()
        startElapsedTimer()
        layout()
        panel.orderFrontRegardless()
    }

    func showTranscribing() {
        stopElapsedTimer()
        model.phase = .transcribing
        layout()
    }

    /// Transcribed and inserted: show the text with Copy / Insert. Stays up
    /// long enough to read and copy; auto-hides if untouched.
    func showResult(
        transcript: String,
        onCopy: @escaping () -> Void,
        onInsert: @escaping () -> Void
    ) {
        stopElapsedTimer()
        model.transcript = transcript
        model.aiText = nil
        model.onCopy = onCopy
        model.onInsert = onInsert
        model.onUseAI = nil
        model.onDismiss = { [weak self] in self?.hide() }
        model.phase = .result
        panel.ignoresMouseEvents = false
        layout()
        panel.orderFrontRegardless()
        scheduleAutoHide(after: .seconds(8))
    }

    /// The AI version landed in time — show it inline with a "Use AI" action.
    func showAIVersion(_ text: String, onUseAI: @escaping () -> Void) {
        guard model.phase == .result else { return }
        model.aiText = text
        model.onUseAI = onUseAI
        panel.ignoresMouseEvents = false
        layout()
        panel.orderFrontRegardless()
        scheduleAutoHide(after: .seconds(10))
    }

    func hide() {
        cancelAutoHide()
        stopElapsedTimer()
        if persistent {
            // Rest as the clickable idle pill instead of disappearing.
            showIdle()
        } else {
            panel.ignoresMouseEvents = true
            panel.orderOut(nil)
        }
    }

    /// Enables/disables the always-visible floating pill. When enabled, clicking
    /// the pill calls `onToggle` to start/stop dictation.
    func configurePersistent(_ enabled: Bool, onToggle: @escaping () -> Void) {
        persistent = enabled
        model.onToggleStart = onToggle
        if enabled {
            if model.phase == .idle || model.phase == .listening { showIdle() }
        } else if model.phase == .idle {
            panel.ignoresMouseEvents = true
            panel.orderOut(nil)
        }
    }

    /// The resting pill: a compact, clickable mic.
    func showIdle() {
        guard persistent else {
            panel.ignoresMouseEvents = true
            panel.orderOut(nil)
            return
        }
        cancelAutoHide()
        stopElapsedTimer()
        model.phase = .idle
        panel.ignoresMouseEvents = false
        layout()
        panel.orderFrontRegardless()
    }

    func push(level: Float) {
        model.push(level: level)
    }

    // MARK: - Layout

    /// Sizes the panel to its SwiftUI content and re-centers it at the top.
    private func layout() {
        guard let host = panel.contentView else { return }
        let fitting = host.fittingSize
        let width: CGFloat
        switch model.phase {
        case .result: width = max(360, fitting.width)
        case .idle: width = 168
        default: width = 300
        }
        let height = model.phase == .idle ? 46 : max(54, fitting.height)
        guard let screen = NSScreen.main else {
            panel.setContentSize(NSSize(width: width, height: height))
            return
        }
        let frame = screen.visibleFrame
        panel.setContentSize(NSSize(width: width, height: height))
        panel.setFrameOrigin(NSPoint(
            x: frame.midX - width / 2,
            y: frame.maxY - height - 8
        ))
    }

    // MARK: - Timers

    private func startElapsedTimer() {
        stopElapsedTimer()
        elapsedTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let start = self.recordingStart else { return }
                self.model.elapsed = Date().timeIntervalSince(start)
            }
        }
    }

    private func stopElapsedTimer() {
        elapsedTimer?.invalidate()
        elapsedTimer = nil
    }

    private func scheduleAutoHide(after duration: Duration) {
        cancelAutoHide()
        autoHideTask = Task { [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled else { return }
            self?.hide()
        }
    }

    private func cancelAutoHide() {
        autoHideTask?.cancel()
        autoHideTask = nil
    }
}

// MARK: - Views

struct NotchView: View {
    @ObservedObject var model: HUDModel

    var body: some View {
        Group {
            switch model.phase {
            case .idle:
                idle
            case .listening:
                listening
            case .transcribing:
                transcribing
            case .result:
                result
            }
        }
        .frame(maxWidth: .infinity)
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: model.phase)
    }

    private var idle: some View {
        IdlePill { model.onToggleStart?() }
    }

    private var listening: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(.red)
                .frame(width: 9, height: 9)
            WaveformView(levels: model.levels)
            Text(timeString(model.elapsed))
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 18)
        .frame(height: 54)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.12), lineWidth: 0.5))
    }

    private var transcribing: some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text("Transcribing…")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 18)
        .frame(height: 54)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.12), lineWidth: 0.5))
    }

    private var result: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Circle()
                    .fill(MurmurTheme.brandGradient)
                    .frame(width: 7, height: 7)
                Text("Murmur")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if model.aiText != nil {
                    Label("AI ready", systemImage: "sparkles")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(MurmurTheme.accent)
                } else {
                    Label("Copied", systemImage: "checkmark.circle.fill")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.green)
                }
                Button {
                    model.onDismiss?()
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                        .padding(4)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Dismiss")
            }

            Text(model.aiText ?? model.transcript)
                .font(.system(.body, design: .rounded))
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .lineLimit(6)

            HStack(spacing: 8) {
                NotchActionButton(icon: "doc.on.doc", title: "Copy") {
                    model.onCopy?()
                }
                NotchActionButton(icon: "text.cursor", title: "Insert") {
                    model.onInsert?()
                }
                Spacer()
                if model.aiText != nil {
                    NotchActionButton(icon: "sparkles", title: "Use AI", prominent: true) {
                        model.onUseAI?()
                    }
                }
            }
        }
        .padding(16)
        .frame(width: 380, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(MurmurTheme.accent.opacity(0.25), lineWidth: 0.75)
        )
        .shadow(color: MurmurTheme.accent.opacity(0.18), radius: 18, y: 6)
    }

    private func timeString(_ t: TimeInterval) -> String {
        let s = Int(t)
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

struct WaveformView: View {
    let levels: [Float]

    var body: some View {
        HStack(alignment: .center, spacing: 2.5) {
            ForEach(levels.indices, id: \.self) { index in
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(.primary.opacity(0.8))
                    .frame(width: 3, height: max(3, CGFloat(levels[index]) * 30))
            }
        }
        .animation(.linear(duration: 0.05), value: levels)
        .frame(height: 32)
    }
}

/// The always-visible resting pill: click to start dictating.
struct IdlePill: View {
    let action: () -> Void
    @State private var hovering = false

    private let bars: [CGFloat] = [8, 14, 20, 12, 16]

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                ZStack {
                    Circle()
                        .fill(MurmurTheme.brandGradient)
                        .frame(width: 26, height: 26)
                    Image(systemName: "mic.fill")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white)
                }
                if hovering {
                    Text("Click to talk")
                        .font(.system(.callout, design: .rounded).weight(.semibold))
                        .foregroundStyle(.primary)
                        .transition(.opacity)
                } else {
                    HStack(spacing: 3) {
                        ForEach(bars.indices, id: \.self) { i in
                            Capsule()
                                .fill(MurmurTheme.accent.opacity(0.85))
                                .frame(width: 3, height: bars[i])
                        }
                    }
                }
            }
            .padding(.horizontal, 13)
            .frame(height: 40)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(MurmurTheme.accent.opacity(hovering ? 0.65 : 0.3), lineWidth: 1))
            .shadow(color: MurmurTheme.accent.opacity(hovering ? 0.4 : 0.2), radius: hovering ? 12 : 7, y: 3)
            .scaleEffect(hovering ? 1.05 : 1)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.spring(response: 0.25, dampingFraction: 0.7), value: hovering)
        .padding(6)
    }
}
