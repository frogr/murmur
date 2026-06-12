import AppKit
import MurmurCore
import SwiftUI

extension SettingKey where Value == Bool {
    /// Show the always-visible floating mic pill you can click to dictate.
    static let showFloatingMic = SettingKey<Bool>("showFloatingMic", default: true)
}

extension SettingKey where Value == String {
    /// Remembered position of the floating pill, stored as "x,y" of its
    /// top-center anchor in screen coordinates.
    static let floatingMicAnchor = SettingKey<String>("floatingMicAnchor", default: "")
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

    /// Live partial transcript shown while still recording (streaming preview).
    /// Updated every ~second from a rolling re-transcribe; cleared on reset.
    @Published var partial: String = ""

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
    /// Dismiss the notch immediately (close button / swipe up).
    var onDismiss: (() -> Void)?
    /// Click the idle pill to start/stop dictation.
    var onToggleStart: (() -> Void)?
    /// Stop recording and insert (the notch's Stop button).
    var onStop: (() -> Void)?
    /// Discard the in-progress recording without inserting (Cancel button).
    var onCancel: (() -> Void)?
    /// Dragging the pill to reposition it.
    var onDragBegan: (() -> Void)?
    var onDragChanged: ((CGSize) -> Void)?
    var onDragEnded: (() -> Void)?
    /// 0 = far (compact), 1 = cursor on it (fully grown). Drives the smooth,
    /// in-place "Dynamic Island" growth of the idle pill.
    @Published var proximity: CGFloat = 0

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
        partial = ""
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
    /// Top-center anchor (screen coords) the notch hangs from. Nil = default
    /// top-center under the menu bar. Set by dragging the pill; persisted.
    private var anchor: CGPoint?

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
        // No window-level shadow: on a borderless transparent panel it renders
        // as an ugly hard rectangular edge around the rounded content. The
        // SwiftUI views supply their own soft shadows instead.
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
        let host = FirstMouseHostingView(rootView: NotchView(model: model))
        host.autoresizingMask = [.width, .height]
        panel.contentView = host
        loadAnchor()
        model.onDragBegan = { [weak self] in self?.beginDrag() }
        model.onDragChanged = { [weak self] t in self?.drag(by: t) }
        model.onDragEnded = { [weak self] in self?.endDrag() }
    }

    private var isDragging = false
    private var proximityTimer: Timer?
    /// Cursor distance (pt) at which the idle pill starts growing.
    private static let proximityRadius: CGFloat = 130

    /// Polls the cursor while idle so the pill grows continuously as it nears,
    /// and lets clicks pass through the (transparent) panel when the cursor is
    /// far away.
    private func startProximityTracking() {
        stopProximityTracking()
        proximityTimer = Timer.scheduledTimer(withTimeInterval: 0.03, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateProximity() }
        }
    }

    private func stopProximityTracking() {
        proximityTimer?.invalidate()
        proximityTimer = nil
    }

    private func updateProximity() {
        guard model.phase == .idle else { return }
        let center = CGPoint(x: panel.frame.midX, y: panel.frame.midY)
        let mouse = NSEvent.mouseLocation
        let distance = hypot(mouse.x - center.x, mouse.y - center.y)
        let p = isDragging ? 1 : max(0, min(1, 1 - distance / Self.proximityRadius))
        if abs(p - model.proximity) > 0.001 {
            model.proximity = p
        }
        // Pass clicks through when the cursor isn't near the pill.
        panel.ignoresMouseEvents = (p <= 0.001) && !isDragging
    }

    // MARK: - Drag / position

    private func loadAnchor() {
        let raw = SettingsStore.shared.get(.floatingMicAnchor)
        let parts = raw.split(separator: ",").compactMap { Double($0) }
        if parts.count == 2 { anchor = CGPoint(x: parts[0], y: parts[1]) }
    }

    private var grabOffset: CGSize = .zero

    private func beginDrag() {
        isDragging = true
        // Offset between the cursor and the anchor at grab time. Dragging then
        // tracks the absolute cursor position (NSEvent.mouseLocation) rather
        // than the gesture's relative translation — moving the window would
        // otherwise shift the gesture's own frame and make it oscillate.
        let a = anchor ?? defaultAnchor()
        let mouse = NSEvent.mouseLocation
        grabOffset = CGSize(width: mouse.x - a.x, height: mouse.y - a.y)
    }

    private func drag(by translation: CGSize) {
        let mouse = NSEvent.mouseLocation
        anchor = CGPoint(x: mouse.x - grabOffset.width, y: mouse.y - grabOffset.height)
        layout()
    }

    private func endDrag() {
        isDragging = false
        guard let a = anchor else { return }
        SettingsStore.shared.set(.floatingMicAnchor, to: "\(Int(a.x)),\(Int(a.y))")
    }

    private func defaultAnchor() -> CGPoint {
        let frame = NSScreen.main?.visibleFrame ?? .zero
        return CGPoint(x: frame.midX, y: frame.maxY - 3)
    }

    /// Wires the in-recording controls (Stop / Cancel) shown in the notch.
    func setRecordingControls(onStop: @escaping () -> Void, onCancel: @escaping () -> Void) {
        model.onStop = onStop
        model.onCancel = onCancel
    }

    func show() {
        cancelAutoHide()
        stopProximityTracking()
        model.reset()
        // Interactive while recording so the Stop / Cancel buttons work.
        panel.ignoresMouseEvents = false
        recordingStart = Date()
        startElapsedTimer()
        layoutAfterPhaseChange()
        panel.orderFrontRegardless()
    }

    /// Updates the live streaming transcript shown while recording. Ignored
    /// once we've left the listening state (stale in-flight result).
    func showPartial(_ text: String) {
        guard model.phase == .listening else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != model.partial else { return }
        model.partial = trimmed
        layout()
    }

    func showTranscribing() {
        stopElapsedTimer()
        model.phase = .transcribing
        layoutAfterPhaseChange()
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
        layoutAfterPhaseChange()
        panel.orderFrontRegardless()
        scheduleAutoHide(after: .seconds(8))
    }

    /// The AI version landed in time — show it inline with a "Use AI" action.
    func showAIVersion(_ text: String, onUseAI: @escaping () -> Void) {
        guard model.phase == .result else { return }
        model.aiText = text
        model.onUseAI = onUseAI
        panel.ignoresMouseEvents = false
        // Content (not phase) changed, but the same stale-fittingSize rule
        // applies: the AI text can be taller than the transcript.
        layoutAfterPhaseChange()
        panel.orderFrontRegardless()
        scheduleAutoHide(after: .seconds(10))
    }

    func hide() {
        cancelAutoHide()
        stopElapsedTimer()
        stopProximityTracking()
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
            stopProximityTracking()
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
        model.proximity = 0
        model.phase = .idle
        panel.ignoresMouseEvents = true
        layout()
        panel.orderFrontRegardless()
        startProximityTracking()
    }

    func push(level: Float) {
        model.push(level: level)
    }

    // MARK: - Layout

    /// Layout after a phase change: once now, and again on the next runloop
    /// tick. The hosting view's fittingSize still reflects the PREVIOUS
    /// phase's content until SwiftUI re-renders, so the first pass sizes the
    /// panel wrong (e.g. the listening bubble opened at idle-pill height,
    /// clipping the preview line until text arrived) and the second pass —
    /// after the render — corrects it before the eye can notice.
    private func layoutAfterPhaseChange() {
        layout()
        DispatchQueue.main.async { [weak self] in self?.layout() }
    }

    /// Sizes the panel to its SwiftUI content and re-centers it at the top.
    private func layout() {
        guard let host = panel.contentView else { return }
        host.layoutSubtreeIfNeeded()
        let fitting = host.fittingSize
        let width: CGFloat
        switch model.phase {
        // Same width as the live bubble so the recap appears exactly where
        // the recording UI just was (edge clamping is width-dependent —
        // a different width shifted it sideways near screen edges).
        case .result: width = 400
        // Fixed zone sized for the grown pill; the pill scales smoothly within
        // it (so growth is in-place, not a panel resize).
        case .idle: width = 190
        // One constant size while live — the preview line is reserved from
        // the start, so nothing morphs when text arrives.
        case .listening, .transcribing: width = 400
        }
        let height: CGFloat = model.phase == .idle ? 54 : max(54, fitting.height)
        guard let screen = NSScreen.main else {
            panel.setContentSize(NSSize(width: width, height: height))
            return
        }
        let frame = screen.visibleFrame
        let a = anchor ?? defaultAnchor()
        // Clamp the top-center anchor so the panel stays fully on screen.
        let cx = min(max(a.x, frame.minX + width / 2), frame.maxX - width / 2)
        let topY = min(max(a.y, frame.minY + height), frame.maxY)
        let target = NSRect(x: cx - width / 2, y: topY - height, width: width, height: height)
        guard target != panel.frame else { return }
        // Grow/shrink smoothly through every visible phase change (listening
        // → transcribing → result used to snap). Snap only for the idle pill
        // (first show / drags).
        let live = model.phase != .idle
        let delta = max(
            abs(target.width - panel.frame.width), abs(target.height - panel.frame.height)
        )
        if live, panel.isVisible, !isDragging, delta > 3 {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.22
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                ctx.allowsImplicitAnimation = true
                panel.animator().setFrame(target, display: true)
            }
        } else {
            panel.setFrame(target, display: true)
        }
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
    @State private var dragOffset: CGFloat = 0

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
        IdlePill(
            proximity: model.proximity,
            onTap: { model.onToggleStart?() },
            onDragBegan: { model.onDragBegan?() },
            onDragChanged: { model.onDragChanged?($0) },
            onDragEnded: { model.onDragEnded?() }
        )
    }

    private var listening: some View {
        VStack(spacing: 8) {
            // The recording indicator stays put; the live transcript streams
            // underneath it.
            HStack(spacing: 11) {
                RecordingDot()
                WaveformView(levels: model.levels, gradient: true)
                    .frame(maxWidth: .infinity)
                Text(timeString(model.elapsed))
                    .font(.system(.callout, design: .rounded).monospacedDigit().weight(.semibold))
                    .foregroundStyle(MurmurTheme.accent)
                CancelButton { model.onCancel?() }
                StopButton { model.onStop?() }
            }
            // Always reserved — the bubble takes its full shape immediately
            // instead of morphing when the first words arrive.
            PreviewLine(text: model.partial)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(activeSurface)
        // The border carries the voice: a whisper of accent at rest,
        // brightening with the level — the bubble visibly *hears*.
        .overlay(
            RoundedRectangle(cornerRadius: 27, style: .continuous)
                .strokeBorder(
                    MurmurTheme.accent.opacity(0.10 + 0.45 * Double(recentLevel)),
                    lineWidth: 1.2
                )
                .animation(.easeOut(duration: 0.12), value: recentLevel)
        )
    }

    /// The loudest of the last few level samples — smooth enough to drive
    /// the listening border without flicker.
    private var recentLevel: Float {
        model.levels.suffix(5).max() ?? 0
    }

    private var transcribing: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "waveform")
                    .symbolEffect(.variableColor.iterative, options: .repeating)
                    .foregroundStyle(MurmurTheme.accent)
                    .font(.system(size: 15, weight: .semibold))
                Text("Transcribing…")
                    .font(.system(.callout, design: .rounded).weight(.medium))
                    .foregroundStyle(.primary)
            }
            // Keep the last preview visible so it never looks frozen.
            PreviewLine(text: model.partial)
                .opacity(0.6)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(activeSurface)
    }

    /// Shared surface for the active (recording/transcribing) states: frosted
    /// fill, soft hairline, neutral depth (no colored glow). One shape for
    /// both the one-row pill and the two-row card — at single-row height the
    /// 27pt radius IS a capsule, so growing taller morphs smoothly instead of
    /// switching shapes.
    private var activeSurface: some View {
        RoundedRectangle(cornerRadius: 27, style: .continuous)
            .fill(.ultraThinMaterial)
            .overlay(
                RoundedRectangle(cornerRadius: 27, style: .continuous)
                    .strokeBorder(.white.opacity(0.10), lineWidth: 0.75)
            )
            .shadow(color: .black.opacity(0.28), radius: 14, y: 5)
    }

    @State private var justCopied = false

    /// Compact recap, CleanShot-style: same width and anchor as the live
    /// bubble (so it never appears somewhere else), click the text to copy,
    /// swipe up or ✕ to dismiss.
    private var result: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Click the transcript itself to copy — the primary gesture.
            Button {
                model.onCopy?()
                withAnimation(.easeOut(duration: 0.15)) { justCopied = true }
                Task {
                    try? await Task.sleep(for: .seconds(1.4))
                    withAnimation { justCopied = false }
                }
            } label: {
                Text(model.aiText ?? model.transcript)
                    .font(.system(.callout, design: .rounded))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .lineLimit(3)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Click to copy")

            HStack(spacing: 8) {
                Label(
                    justCopied ? "Copied" : "Click text to copy",
                    systemImage: justCopied ? "checkmark.circle.fill" : "doc.on.doc"
                )
                .font(.caption2.weight(.semibold))
                .foregroundStyle(justCopied ? AnyShapeStyle(.green) : AnyShapeStyle(.tertiary))
                .contentTransition(.symbolEffect(.replace))
                Spacer()
                if model.aiText != nil {
                    NotchActionButton(icon: "sparkles", title: "Use AI", prominent: true) {
                        model.onUseAI?()
                    }
                }
                NotchActionButton(icon: "text.cursor", title: "Insert") {
                    model.onInsert?()
                }
                Button {
                    model.onDismiss?()
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                        .padding(5)
                        .background(Circle().fill(.primary.opacity(0.07)))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Dismiss (or swipe up)")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(activeSurface)
        // Settle in from the notch; leave quietly.
        .transition(.asymmetric(
            insertion: .offset(y: -10).combined(with: .opacity),
            removal: .opacity
        ))
        .offset(y: dragOffset)
        .gesture(
            DragGesture(minimumDistance: 12)
                .onChanged { v in if v.translation.height < 0 { dragOffset = v.translation.height } }
                .onEnded { v in
                    if v.translation.height < -24 {
                        model.onDismiss?()
                    }
                    dragOffset = 0
                }
        )
    }

    private func timeString(_ t: TimeInterval) -> String {
        let s = Int(t)
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// A centered, symmetric waveform that gently "breathes" when the input is
/// quiet (so it reads as alive and listening, not a flat dotted line) and
/// spikes with the voice.
struct WaveformView: View {
    let levels: [Float]
    var gradient: Bool = false

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            // Bars distribute evenly across whatever width the container
            // gives, so the waveform fills the pill instead of floating as a
            // fixed-width island.
            HStack(alignment: .center, spacing: 0) {
                ForEach(levels.indices, id: \.self) { index in
                    Capsule()
                        .fill(barStyle)
                        .frame(width: 3, height: height(index, t))
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 26)
        }
    }

    private func height(_ index: Int, _ time: TimeInterval) -> CGFloat {
        // A travelling low-amplitude sine keeps the bars alive when quiet.
        let shimmer = 3.0 + 2.0 * (0.5 + 0.5 * sin(time * 3.2 + Double(index) * 0.55))
        let voice = CGFloat(levels[index]) * 26
        return max(CGFloat(shimmer), voice)
    }

    private var barStyle: AnyShapeStyle {
        gradient
            ? AnyShapeStyle(MurmurTheme.brandGradient)
            : AnyShapeStyle(.primary.opacity(0.8))
    }
}

/// Tail-of-text live preview with a soft leading fade (no hard "…"), so the
/// most recent words read cleanly as they stream in. Head truncation is
/// essential: SwiftUI's default trailing truncation would freeze the display
/// on the transcript's beginning and hide every new word once the line fills.
struct PreviewLine: View {
    let text: String

    var body: some View {
        Text(text.isEmpty ? " " : text)
            .font(.system(.subheadline, design: .rounded).weight(.medium))
            .foregroundStyle(.primary)
            .lineLimit(1)
            .truncationMode(.head)
            // New words flow in instead of snapping — the line reads as
            // continuous speech, not a ticker being replaced.
            .contentTransition(.interpolate)
            .animation(.smooth(duration: 0.3), value: text)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .mask(
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .black, location: 0.14),
                        .init(color: .black, location: 1)
                    ],
                    startPoint: .leading, endPoint: .trailing
                )
            )
    }
}

/// Primary "stop & insert" control shown while recording.
struct StopButton: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(MurmurTheme.accent)
                    .frame(width: 26, height: 26)
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(.white)
                    .frame(width: 9, height: 9)
            }
            .scaleEffect(hovering ? 1.08 : 1)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Stop & insert")
    }
}

/// Subtle "discard" control shown while recording.
struct CancelButton: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(hovering ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                .frame(width: 22, height: 22)
                .background(Circle().fill(.primary.opacity(hovering ? 0.12 : 0.06)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Cancel (discard)")
    }
}

/// A pulsing red recording indicator.
struct RecordingDot: View {
    @State private var animate = false

    var body: some View {
        ZStack {
            Circle().fill(.red).frame(width: 10, height: 10)
            Circle()
                .stroke(.red.opacity(0.5), lineWidth: 4)
                .frame(width: 10, height: 10)
                .scaleEffect(animate ? 2.4 : 1)
                .opacity(animate ? 0 : 0.7)
        }
        .onAppear {
            withAnimation(.easeOut(duration: 1.1).repeatForever(autoreverses: false)) {
                animate = true
            }
        }
    }
}

/// The always-visible resting pill: small and tucked under the menu bar,
/// growing as the cursor nears it. Click to dictate, drag to reposition.
struct IdlePill: View {
    /// 0 = compact resting pill, 1 = fully grown (cursor on it).
    let proximity: CGFloat
    let onTap: () -> Void
    let onDragBegan: () -> Void
    let onDragChanged: (CGSize) -> Void
    let onDragEnded: () -> Void

    @State private var dragging = false

    private let bars: [CGFloat] = [5, 9, 6]
    /// Eased so the pill stays small until the cursor is fairly close, then
    /// blooms — the Dynamic-Island feel.
    private var t: CGFloat { proximity * proximity * (3 - 2 * proximity) }

    var body: some View {
        pill
            .scaleEffect(0.78 + 0.22 * t, anchor: .center)
            .contentShape(Capsule())
            .onTapGesture { onTap() }
            .gesture(
                DragGesture(minimumDistance: 6)
                    .onChanged { v in
                        if !dragging { dragging = true; onDragBegan() }
                        onDragChanged(v.translation)
                    }
                    .onEnded { _ in dragging = false; onDragEnded() }
            )
            .help("Click to dictate · drag to move")
            .animation(.spring(response: 0.32, dampingFraction: 0.74), value: t)
    }

    private var expanded: Bool { t > 0.55 }

    private var pill: some View {
        HStack(spacing: 5 + 2 * t) {
            ZStack {
                Circle()
                    .fill(MurmurTheme.accent)
                    .frame(width: 16 + 6 * t, height: 16 + 6 * t)
                Image(systemName: "mic.fill")
                    .font(.system(size: 8 + 3 * t, weight: .bold))
                    .foregroundStyle(.white)
            }
            if expanded {
                Text("Click to talk")
                    .font(.system(.callout, design: .rounded).weight(.semibold))
                    .foregroundStyle(.primary)
                    .fixedSize()
                    .transition(.opacity)
            } else {
                HStack(spacing: 2) {
                    ForEach(bars.indices, id: \.self) { i in
                        Capsule()
                            .fill(MurmurTheme.accent.opacity(0.75))
                            .frame(width: 2, height: bars[i])
                    }
                }
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 8 + 5 * t)
        .frame(height: 22 + 12 * t)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(
            Capsule().strokeBorder(MurmurTheme.accent, lineWidth: 0.75)
                .opacity(0.35 + 0.35 * t)
        )
        .shadow(color: .black.opacity(0.18 * t), radius: 8, y: 3)
    }
}
