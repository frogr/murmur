import Foundation
import Testing
@testable import ClipKit

@Suite("ClipStore")
struct ClipStoreTests {
    private let store: ClipStore

    init() throws {
        store = try ClipStore.inMemory()
    }

    @Test func insertAndFetchRoundTrips() throws {
        let stored = try store.insert(ClipItem(type: .text, textContent: "hello"))
        #expect(stored.id != nil)

        let items = try store.items()
        #expect(items.count == 1)
        #expect(items[0].textContent == "hello")
        #expect(items[0].type == .text)
    }

    @Test func newestFirst() throws {
        try store.insert(ClipItem(type: .text, textContent: "old", createdAt: Date(timeIntervalSinceNow: -100)))
        try store.insert(ClipItem(type: .text, textContent: "new", createdAt: Date()))
        let items = try store.items()
        #expect(items.map(\.textContent) == ["new", "old"])
    }

    @Test func pinnedFloatToTop() throws {
        try store.insert(ClipItem(type: .text, textContent: "recent", createdAt: Date()))
        let pinned = try store.insert(ClipItem(
            type: .text, textContent: "pinned-old", createdAt: Date(timeIntervalSinceNow: -1000)
        ))
        try store.togglePin(id: pinned.id!)

        let items = try store.items()
        #expect(items.map(\.textContent) == ["pinned-old", "recent"])
    }

    @Test func duplicateContentBumpsInsteadOfDuplicating() throws {
        try store.insert(ClipItem(type: .text, textContent: "dup", createdAt: Date(timeIntervalSinceNow: -500)))
        try store.insert(ClipItem(type: .text, textContent: "other", createdAt: Date(timeIntervalSinceNow: -100)))
        try store.insert(ClipItem(type: .text, textContent: "dup", createdAt: Date()))

        let items = try store.items()
        #expect(items.count == 2)
        #expect(items.map(\.textContent) == ["dup", "other"])
    }

    @Test func searchFiltersBySubstringCaseInsensitive() throws {
        try store.insert(ClipItem(type: .text, textContent: "Deploy the server"))
        try store.insert(ClipItem(type: .text, textContent: "grocery list"))
        try store.insert(ClipItem(type: .link, textContent: "https://server.example.com"))

        let hits = try store.items(matching: "SERVER")
        #expect(hits.count == 2)
        #expect(try store.items(matching: "grocery").count == 1)
        #expect(try store.items(matching: "nomatch").isEmpty)
    }

    @Test func togglePinFlips() throws {
        let item = try store.insert(ClipItem(type: .text, textContent: "x"))
        try store.togglePin(id: item.id!)
        #expect(try store.items()[0].isPinned)
        try store.togglePin(id: item.id!)
        #expect(!(try store.items()[0].isPinned))
    }

    @Test func deleteRemoves() throws {
        let item = try store.insert(ClipItem(type: .text, textContent: "bye"))
        try store.delete(id: item.id!)
        #expect(try store.items().isEmpty)
    }

    @Test func retentionByAgeSparesPinned() throws {
        let old = Date(timeIntervalSinceNow: -40 * 86_400)
        try store.insert(ClipItem(type: .text, textContent: "ancient", createdAt: old))
        let keeper = try store.insert(ClipItem(type: .text, textContent: "ancient-pinned", createdAt: old.addingTimeInterval(1)))
        try store.togglePin(id: keeper.id!)
        try store.insert(ClipItem(type: .text, textContent: "fresh"))

        try store.applyRetention(maxItems: 500, maxAgeDays: 30)

        let remaining = try store.items().map(\.textContent)
        #expect(remaining == ["ancient-pinned", "fresh"])
    }

    @Test func retentionByCountDropsOldestUnpinned() throws {
        for index in 0..<10 {
            try store.insert(ClipItem(
                type: .text, textContent: "item\(index)",
                createdAt: Date(timeIntervalSinceNow: TimeInterval(index - 10))
            ))
        }
        try store.applyRetention(maxItems: 3, maxAgeDays: 365)

        let remaining = try store.items().map(\.textContent)
        #expect(remaining == ["item9", "item8", "item7"])
    }

    @Test func deleteAllKeepsPinnedWhenAsked() throws {
        let pinned = try store.insert(ClipItem(type: .text, textContent: "keep"))
        try store.togglePin(id: pinned.id!)
        try store.insert(ClipItem(type: .text, textContent: "drop"))

        try store.deleteAll(keepPinned: true)
        #expect(try store.items().map(\.textContent) == ["keep"])

        try store.deleteAll(keepPinned: false)
        #expect(try store.count() == 0)
    }

    @Test func imageItemsPersistData() throws {
        let png = Data([0x89, 0x50, 0x4E, 0x47, 1, 2, 3])
        try store.insert(ClipItem(type: .image, imageData: png))
        let items = try store.items()
        #expect(items[0].type == .image)
        #expect(items[0].imageData == png)
    }

    @Test func persistsAcrossReopen() throws {
        let path = FileManager.default.temporaryDirectory
            .appendingPathComponent("clipkit-test-\(UUID().uuidString).sqlite").path
        defer { try? FileManager.default.removeItem(atPath: path) }

        let first = try ClipStore(path: path)
        try first.insert(ClipItem(type: .text, textContent: "durable"))

        let second = try ClipStore(path: path)
        #expect(try second.items().map(\.textContent) == ["durable"])
    }
}
