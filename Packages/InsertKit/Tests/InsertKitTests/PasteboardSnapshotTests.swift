import AppKit
import Testing
@testable import InsertKit

/// Uses uniquely named pasteboards, so tests don't touch the user clipboard
/// and can run headless.
@Suite("PasteboardSnapshot", .serialized)
struct PasteboardSnapshotTests {
    private func makePasteboard() -> NSPasteboard {
        NSPasteboard(name: NSPasteboard.Name("com.murmur.tests.\(UUID().uuidString)"))
    }

    @Test func restoresStringContents() {
        let pasteboard = makePasteboard()
        pasteboard.clearContents()
        pasteboard.setString("original", forType: .string)

        let snapshot = PasteboardSnapshot(of: pasteboard)
        pasteboard.clearContents()
        pasteboard.setString("replacement", forType: .string)

        snapshot.restore(to: pasteboard)
        #expect(pasteboard.string(forType: .string) == "original")
    }

    @Test func restoresMultipleTypesOnOneItem() {
        let pasteboard = makePasteboard()
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setString("plain", forType: .string)
        item.setString("<b>rich</b>", forType: .html)
        pasteboard.writeObjects([item])

        let snapshot = PasteboardSnapshot(of: pasteboard)
        pasteboard.clearContents()
        snapshot.restore(to: pasteboard)

        let restored = pasteboard.pasteboardItems?.first
        #expect(restored?.string(forType: .string) == "plain")
        #expect(restored?.string(forType: .html) == "<b>rich</b>")
    }

    @Test func restoresMultipleItems() {
        let pasteboard = makePasteboard()
        pasteboard.clearContents()
        let first = NSPasteboardItem()
        first.setString("one", forType: .string)
        let second = NSPasteboardItem()
        second.setString("two", forType: .string)
        pasteboard.writeObjects([first, second])

        let snapshot = PasteboardSnapshot(of: pasteboard)
        pasteboard.clearContents()
        snapshot.restore(to: pasteboard)

        let strings = pasteboard.pasteboardItems?.map { $0.string(forType: .string) }
        #expect(strings == ["one", "two"])
    }

    @Test func emptySnapshotRestoresToEmpty() {
        let pasteboard = makePasteboard()
        pasteboard.clearContents()

        let snapshot = PasteboardSnapshot(of: pasteboard)
        #expect(snapshot.isEmpty)

        pasteboard.setString("junk", forType: .string)
        snapshot.restore(to: pasteboard)
        #expect(pasteboard.pasteboardItems?.isEmpty ?? true)
    }

    @Test func restoresBinaryData() {
        let pasteboard = makePasteboard()
        pasteboard.clearContents()
        let bytes = Data([0xDE, 0xAD, 0xBE, 0xEF])
        let type = NSPasteboard.PasteboardType("com.murmur.tests.blob")
        let item = NSPasteboardItem()
        item.setData(bytes, forType: type)
        pasteboard.writeObjects([item])

        let snapshot = PasteboardSnapshot(of: pasteboard)
        pasteboard.clearContents()
        snapshot.restore(to: pasteboard)

        #expect(pasteboard.pasteboardItems?.first?.data(forType: type) == bytes)
    }
}
