import AppKit
import Carbon.HIToolbox
import MurmurCore

/// Inserts text at the cursor of the frontmost app: snapshot the clipboard,
/// put the text on it, synthesize ⌘V, then restore the previous clipboard.
public final class TextInserter: @unchecked Sendable {
    /// Marks our temporary pasteboard write so clipboard managers (including
    /// ClipKit) ignore it.
    public static let transientType = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")

    private let log = Log.logger(category: "TextInserter")

    public init() {}

    public enum InsertError: Error, Equatable {
        case notTrusted
        case eventCreationFailed
    }

    /// How long after ⌘V before the previous clipboard is restored. The paste
    /// is consumed by the target app asynchronously; restoring too early
    /// pastes the old contents instead.
    public var restoreDelay: Duration = .milliseconds(300)

    @discardableResult
    public func insert(_ text: String) async throws -> Bool {
        guard AccessibilityPermission.isTrusted else {
            throw InsertError.notTrusted
        }

        let pasteboard = NSPasteboard.general
        let snapshot = PasteboardSnapshot(of: pasteboard)

        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        item.setData(Data(), forType: Self.transientType)
        pasteboard.writeObjects([item])

        do {
            try postCommandV()
        } catch {
            snapshot.restore(to: pasteboard)
            throw error
        }

        try? await Task.sleep(for: restoreDelay)
        snapshot.restore(to: pasteboard)
        log.info("inserted \(text.count, privacy: .public) chars")
        return true
    }

    private func postCommandV() throws {
        let source = CGEventSource(stateID: .combinedSessionState)
        // Don't let the user's still-held hotkey modifiers leak into ⌘V.
        source?.setLocalEventsFilterDuringSuppressionState(
            [.permitLocalKeyboardEvents, .permitLocalMouseEvents],
            state: .eventSuppressionStateSuppressionInterval
        )
        guard
            let keyDown = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
            let keyUp = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false)
        else {
            throw InsertError.eventCreationFailed
        }
        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand
        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
    }
}
