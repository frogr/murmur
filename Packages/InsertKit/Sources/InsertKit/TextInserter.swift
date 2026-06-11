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
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        try await paste([item])
        log.info("inserted \(text.count, privacy: .public) chars")
        return true
    }

    /// Pastes a PNG image at the cursor.
    public func insertImage(png: Data) async throws {
        let item = NSPasteboardItem()
        item.setData(png, forType: .png)
        try await paste([item])
    }

    /// Pastes file references (e.g. into Finder or an attachment field).
    public func insertFileReferences(paths: [String]) async throws {
        let items = paths.map { path -> NSPasteboardItem in
            let item = NSPasteboardItem()
            item.setString(URL(fileURLWithPath: path).absoluteString, forType: .fileURL)
            return item
        }
        guard !items.isEmpty else { return }
        try await paste(items)
    }

    /// Core flow: snapshot clipboard → write items (transient-marked) →
    /// synthetic ⌘V → restore previous clipboard.
    private func paste(_ items: [NSPasteboardItem]) async throws {
        guard AccessibilityPermission.isTrusted else {
            throw InsertError.notTrusted
        }

        let pasteboard = NSPasteboard.general
        let snapshot = PasteboardSnapshot(of: pasteboard)

        pasteboard.clearContents()
        items.first?.setData(Data(), forType: Self.transientType)
        pasteboard.writeObjects(items)

        do {
            try postCommandV()
        } catch {
            snapshot.restore(to: pasteboard)
            throw error
        }

        try? await Task.sleep(for: restoreDelay)
        snapshot.restore(to: pasteboard)
    }

    /// Replaces the just-inserted text with an upgraded version: ⌘Z undoes
    /// the paste in the target app, then the new text is inserted. Used by
    /// the LLM upgrade flow; only valid right after a successful insert.
    public func replaceLastInsertion(with text: String) async throws {
        guard AccessibilityPermission.isTrusted else {
            throw InsertError.notTrusted
        }
        try postKeystroke(CGKeyCode(kVK_ANSI_Z), flags: .maskCommand)
        try? await Task.sleep(for: .milliseconds(150))
        try await insert(text)
    }

    /// Synthesizes a Return keypress — used by the "send it" voice command to
    /// submit a message after the text is inserted.
    public func pressReturn() async throws {
        guard AccessibilityPermission.isTrusted else {
            throw InsertError.notTrusted
        }
        try postKeystroke(CGKeyCode(kVK_Return), flags: [])
    }

    private func postCommandV() throws {
        try postKeystroke(CGKeyCode(kVK_ANSI_V), flags: .maskCommand)
    }

    private func postKeystroke(_ key: CGKeyCode, flags: CGEventFlags) throws {
        let source = CGEventSource(stateID: .combinedSessionState)
        // Don't let the user's still-held hotkey modifiers leak in.
        source?.setLocalEventsFilterDuringSuppressionState(
            [.permitLocalKeyboardEvents, .permitLocalMouseEvents],
            state: .eventSuppressionStateSuppressionInterval
        )
        guard
            let keyDown = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: true),
            let keyUp = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: false)
        else {
            throw InsertError.eventCreationFailed
        }
        keyDown.flags = flags
        keyUp.flags = flags
        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
    }
}
