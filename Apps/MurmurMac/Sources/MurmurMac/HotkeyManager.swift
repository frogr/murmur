import AppKit
import ApplicationServices
import KeyboardShortcuts
import MurmurCore

extension KeyboardShortcuts.Name {
    /// Optional user-customizable hold-to-talk combo (alternative to right ⌘).
    static let holdToDictate = Self("holdToDictate")
    /// Clipboard history panel. ⌥⌘V — NOT the PRD’s ⌘⇧V, which collides with
    /// "paste without formatting" in most editors and was stealing it.
    static let clipboardPanel = Self(
        "clipboardPanel", default: .init(.v, modifiers: [.command, .option])
    )
}

/// Detects the right-⌘ gesture set:
/// - **Hold** right ⌘ → push-to-talk (record while held).
/// - **Double-click** right ⌘ → toggle hands-free dictation (start/stop).
/// - **Right ⌘ + M** → toggle meeting mode.
///
/// Right ⌘ is a bare modifier, watched via NSEvent flagsChanged monitors
/// (requires Accessibility trust). The ⌘+M chord is caught with a CGEventTap so
/// the keystroke can be swallowed (otherwise it would also trigger the focused
/// app's ⌘M "minimize").
@MainActor
final class HotkeyManager {
    /// Push-to-talk (hold) began / ended.
    var onHoldBegan: (() -> Void)?
    var onHoldEnded: (() -> Void)?
    /// Double-click right ⌘ — toggle hands-free dictation.
    var onToggleDictation: (() -> Void)?
    /// Right ⌘ + M — toggle meeting mode.
    var onToggleMeeting: (() -> Void)?

    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?

    private var rightCommandDown = false
    private var pttActive = false
    private var chordUsed = false
    private var shortcutHeld = false
    private var holdWorkItem: DispatchWorkItem?
    private var lastTapAt: Date?
    private let log = Log.logger(category: "Hotkey")

    private static let rightCommandKeyCode: UInt16 = 54
    private static let mKeyCode: Int64 = 46
    /// Held longer than this → push-to-talk; shorter → a tap (for double-click).
    private static let holdThreshold: TimeInterval = 0.25
    private static let doubleClickWindow: TimeInterval = 0.4

    func start() {
        installEventMonitors()
        installChordTap()

        KeyboardShortcuts.onKeyDown(for: .holdToDictate) { [weak self] in
            guard let self, !self.shortcutHeld else { return }
            self.shortcutHeld = true
            if !self.pttActive { self.pttActive = true; self.onHoldBegan?() }
        }
        KeyboardShortcuts.onKeyUp(for: .holdToDictate) { [weak self] in
            guard let self, self.shortcutHeld else { return }
            self.shortcutHeld = false
            if self.pttActive { self.pttActive = false; self.onHoldEnded?() }
        }
    }

    /// Reinstalls the monitors + tap. A global monitor or tap added while the
    /// app is not yet Accessibility-trusted never fires, so call this right
    /// after trust is granted to make right-⌘ work without a relaunch.
    func rearm() {
        installEventMonitors()
        installChordTap()
    }

    private func installEventMonitors() {
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            MainActor.assumeIsolated { self?.handleFlagsChanged(event) }
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            MainActor.assumeIsolated { self?.handleFlagsChanged(event) }
            return event
        }
        log.info("hotkey monitors installed (trusted=\(AXIsProcessTrusted(), privacy: .public))")
    }

    /// A CGEventTap for keyDown so right ⌘ + M can be consumed (not passed to
    /// the focused app as ⌘M minimize).
    private func installChordTap() {
        if let eventTap {
            CGEvent.tapEnable(tap: eventTap, enable: false)
            if let runLoopSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes) }
        }
        eventTap = nil
        runLoopSource = nil

        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, _, event, refcon in
                guard let refcon else { return Unmanaged.passUnretained(event) }
                let manager = Unmanaged<HotkeyManager>.fromOpaque(refcon).takeUnretainedValue()
                return MainActor.assumeIsolated { manager.handleKeyDown(event) }
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            log.error("chord event tap not created (Accessibility?)")
            return
        }
        eventTap = tap
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    func stop() {
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        globalMonitor = nil
        localMonitor = nil
        if let eventTap { CGEvent.tapEnable(tap: eventTap, enable: false) }
        if let runLoopSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes) }
        eventTap = nil
        runLoopSource = nil
    }

    /// Returns nil to swallow right ⌘ + M; otherwise passes the event through.
    private func handleKeyDown(_ event: CGEvent) -> Unmanaged<CGEvent>? {
        let keycode = event.getIntegerValueField(.keyboardEventKeycode)
        if keycode == Self.mKeyCode, rightCommandDown,
           event.flags.contains(.maskCommand) {
            chordUsed = true
            holdWorkItem?.cancel(); holdWorkItem = nil
            // If a push-to-talk was already running, end it cleanly first.
            if pttActive { pttActive = false; onHoldEnded?() }
            onToggleMeeting?()
            return nil // consume so the app doesn't also minimize
        }
        return Unmanaged.passUnretained(event)
    }

    private func handleFlagsChanged(_ event: NSEvent) {
        guard event.keyCode == Self.rightCommandKeyCode else { return }
        let isDown = event.modifierFlags.contains(.command)
        if isDown && !rightCommandDown {
            rightCommandDown = true
            chordUsed = false
            // Defer the push-to-talk decision: only a real hold starts it, so a
            // quick tap can instead count toward a double-click.
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.rightCommandDown, !self.chordUsed, !self.pttActive else { return }
                self.pttActive = true
                self.onHoldBegan?()
            }
            holdWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.holdThreshold, execute: work)
        } else if !isDown && rightCommandDown {
            rightCommandDown = false
            holdWorkItem?.cancel(); holdWorkItem = nil
            if pttActive {
                pttActive = false
                onHoldEnded?()
            } else if !chordUsed {
                registerTap()
            }
            chordUsed = false
        }
    }

    /// A quick right-⌘ tap: a second one within the window is a double-click.
    private func registerTap() {
        let now = Date()
        if let last = lastTapAt, now.timeIntervalSince(last) < Self.doubleClickWindow {
            lastTapAt = nil
            onToggleDictation?()
        } else {
            lastTapAt = now
        }
    }
}
