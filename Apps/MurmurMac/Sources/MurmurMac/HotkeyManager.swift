import AppKit
import KeyboardShortcuts
import MurmurCore

extension KeyboardShortcuts.Name {
    /// Optional user-customizable hold-to-talk combo (alternative to right ⌘).
    static let holdToDictate = Self("holdToDictate")
    /// Clipboard history panel (PRD default ⌘⇧V).
    static let clipboardPanel = Self(
        "clipboardPanel", default: .init(.v, modifiers: [.command, .shift])
    )
}

/// Detects hold-to-talk: the default is holding right ⌘ (a bare modifier, so
/// it's watched via NSEvent flagsChanged monitors — this requires
/// Accessibility trust for events in other apps), plus an optional
/// user-recorded shortcut handled by the KeyboardShortcuts library.
@MainActor
final class HotkeyManager {
    var onHoldBegan: (() -> Void)?
    var onHoldEnded: (() -> Void)?

    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var rightCommandHeld = false
    private var shortcutHeld = false
    private let log = Log.logger(category: "Hotkey")

    private static let rightCommandKeyCode: UInt16 = 54

    func start() {
        guard globalMonitor == nil else { return }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            // Global monitor callbacks arrive on the main thread.
            MainActor.assumeIsolated { self?.handleFlagsChanged(event) }
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            MainActor.assumeIsolated { self?.handleFlagsChanged(event) }
            return event
        }

        KeyboardShortcuts.onKeyDown(for: .holdToDictate) { [weak self] in
            guard let self, !self.shortcutHeld else { return }
            self.shortcutHeld = true
            self.beginIfIdle()
        }
        KeyboardShortcuts.onKeyUp(for: .holdToDictate) { [weak self] in
            guard let self, self.shortcutHeld else { return }
            self.shortcutHeld = false
            self.endIfDone()
        }
        log.info("hotkey monitors installed")
    }

    func stop() {
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        globalMonitor = nil
        localMonitor = nil
    }

    private func handleFlagsChanged(_ event: NSEvent) {
        guard event.keyCode == Self.rightCommandKeyCode else { return }
        let isDown = event.modifierFlags.contains(.command)
        if isDown && !rightCommandHeld {
            rightCommandHeld = true
            beginIfIdle()
        } else if !isDown && rightCommandHeld {
            rightCommandHeld = false
            endIfDone()
        }
    }

    private var active = false

    private func beginIfIdle() {
        guard !active else { return }
        active = true
        onHoldBegan?()
    }

    private func endIfDone() {
        guard active, !rightCommandHeld, !shortcutHeld else { return }
        active = false
        onHoldEnded?()
    }
}
