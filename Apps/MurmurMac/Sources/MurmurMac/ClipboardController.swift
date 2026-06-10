import AppKit
import ClipKit
import MurmurCore

/// Owns the clipboard history: runs the pasteboard monitor, persists items,
/// and enforces retention.
@MainActor
final class ClipboardController {
    let store: ClipStore?
    private let monitor = PasteboardMonitor()
    private let log = Log.logger(category: "Clipboard")
    private var capturesSinceRetention = 0

    init() {
        store = try? ClipStore()
    }

    func start() {
        guard let store else {
            log.error("clip store unavailable; history disabled")
            return
        }
        monitor.onClip = { [weak self] item in
            guard SettingsStore.shared.get(.clipCaptureEnabled) else { return }
            do {
                try store.insert(item)
            } catch {
                self?.log.error("clip insert failed: \(error, privacy: .public)")
            }
            self?.applyRetentionOccasionally()
        }
        monitor.start()
        applyRetention()
    }

    /// Saves a dictation transcript into history (M11, toggleable).
    func saveTranscript(_ text: String) {
        guard let store,
              SettingsStore.shared.get(.saveTranscriptsToHistory) else { return }
        try? store.insert(ClipItem(
            type: .text,
            textContent: text,
            sourceBundleID: Bundle.main.bundleIdentifier
        ))
    }

    private func applyRetentionOccasionally() {
        capturesSinceRetention += 1
        if capturesSinceRetention >= 50 {
            applyRetention()
        }
    }

    private func applyRetention() {
        capturesSinceRetention = 0
        try? store?.applyRetention(
            maxItems: SettingsStore.shared.get(.clipRetentionMaxItems),
            maxAgeDays: SettingsStore.shared.get(.clipRetentionMaxDays)
        )
    }
}
