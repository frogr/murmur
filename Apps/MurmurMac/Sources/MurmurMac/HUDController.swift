import AppKit
import SwiftUI

/// Model behind the HUD pill: a rolling window of audio levels plus a phase
/// label ("Listening…" vs "Transcribing…").
@MainActor
final class HUDModel: ObservableObject {
    static let barCount = 36

    @Published var levels: [Float] = Array(repeating: 0, count: HUDModel.barCount)
    @Published var phase: Phase = .listening

    enum Phase {
        case listening
        case transcribing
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

/// Borderless floating pill shown near the bottom of the screen while a
/// dictation is in flight. Non-activating so focus stays in the target app.
@MainActor
final class HUDController {
    private let panel: NSPanel
    let model = HUDModel()

    init() {
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 260, height: 56),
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
        panel.contentView = NSHostingView(rootView: HUDPillView(model: model))
    }

    func show() {
        model.reset()
        position()
        panel.orderFrontRegardless()
    }

    func showTranscribing() {
        model.phase = .transcribing
    }

    func hide() {
        panel.orderOut(nil)
    }

    func push(level: Float) {
        model.push(level: level)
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
            }
        }
        .padding(.horizontal, 18)
        .frame(width: 260, height: 56)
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
