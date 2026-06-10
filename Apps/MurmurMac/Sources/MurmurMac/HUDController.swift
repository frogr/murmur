import AppKit
import SwiftUI

/// Model behind the HUD pill: a rolling window of audio levels plus a phase
/// (listening / transcribing / refining / upgrade offer).
@MainActor
final class HUDModel: ObservableObject {
    static let barCount = 36

    @Published var levels: [Float] = Array(repeating: 0, count: HUDModel.barCount)
    @Published var phase: Phase = .listening

    enum Phase {
        case listening
        case transcribing
        /// Inserted already; LLM still racing its budget.
        case refining
        /// LLM result ready — one click replaces the inserted text.
        case upgradeOffer(replace: () -> Void)
    }

    func push(level: Float) {
        levels.removeFirst()
        levels.append(level)
    }

    func reset() {
        levels = Array(repeating: 0, count: Self.barCount)
        phase = .listening
    }
}

/// Hosting view that responds to the first click even though the HUD panel
/// never becomes key (the target app keeps focus) — without this, the
/// Replace button needs two clicks.
private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Borderless floating pill shown near the bottom of the screen while a
/// dictation is in flight. Non-activating so focus stays in the target app.
@MainActor
final class HUDController {
    private let panel: NSPanel
    let model = HUDModel()
    private var autoHideTask: Task<Void, Never>?

    init() {
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 280, height: 56),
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
        panel.contentView = FirstMouseHostingView(rootView: HUDPillView(model: model))
    }

    func show() {
        cancelAutoHide()
        model.reset()
        panel.ignoresMouseEvents = true
        position()
        panel.orderFrontRegardless()
    }

    func showTranscribing() {
        model.phase = .transcribing
    }

    /// Inserted; LLM still working. Subtle state, auto-resolved by either
    /// an upgrade offer or hide().
    func showRefining() {
        model.phase = .refining
    }

    /// Offers the LLM replacement; auto-dismisses after a few seconds.
    func showUpgradeOffer(replace: @escaping () -> Void) {
        model.phase = .upgradeOffer(replace: replace)
        panel.ignoresMouseEvents = false
        panel.orderFrontRegardless()
        scheduleAutoHide(after: .seconds(5))
    }

    func hide() {
        cancelAutoHide()
        panel.ignoresMouseEvents = true
        panel.orderOut(nil)
    }

    func push(level: Float) {
        model.push(level: level)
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

    private func position() {
        guard let screen = NSScreen.main else { return }
        let frame = screen.visibleFrame
        let size = panel.frame.size
        panel.setFrameOrigin(NSPoint(
            x: frame.midX - size.width / 2,
            y: frame.minY + 80
        ))
    }
}

struct HUDPillView: View {
    @ObservedObject var model: HUDModel

    var body: some View {
        HStack(spacing: 10) {
            switch model.phase {
            case .listening:
                Image(systemName: "mic.fill")
                    .foregroundStyle(.red)
                WaveformView(levels: model.levels)
            case .transcribing:
                ProgressView()
                    .controlSize(.small)
                Text("Transcribing…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            case .refining:
                Image(systemName: "sparkles")
                    .foregroundStyle(.purple)
                Text("Inserted — refining…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            case .upgradeOffer(let replace):
                Image(systemName: "sparkles")
                    .foregroundStyle(.purple)
                Text("AI version ready")
                    .font(.callout)
                Button("Replace") { replace() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
        }
        .padding(.horizontal, 18)
        .frame(width: 280, height: 56)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.separator, lineWidth: 0.5))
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
