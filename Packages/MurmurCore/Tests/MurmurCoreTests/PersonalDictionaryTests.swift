import Foundation
import Testing
@testable import MurmurCore

@Suite("PersonalDictionaryStore")
struct PersonalDictionaryTests {
    private let tempURL: URL

    init() {
        tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("murmur-tests-\(UUID().uuidString)/dictionary.json")
    }

    private func cleanUp() {
        try? FileManager.default.removeItem(at: tempURL.deletingLastPathComponent())
    }

    @Test func loadFromMissingFileReturnsEmpty() {
        defer { cleanUp() }
        let store = PersonalDictionaryStore(fileURL: tempURL)
        #expect(store.load() == [])
    }

    @Test func saveThenLoadRoundTrips() throws {
        defer { cleanUp() }
        let store = PersonalDictionaryStore(fileURL: tempURL)
        let entries = [
            DictionaryEntry(pattern: "wispr", replacement: "Wispr"),
            DictionaryEntry(pattern: "k8s", replacement: "Kubernetes", isRegex: false, isEnabled: false),
            DictionaryEntry(pattern: #"\bgrdb\b"#, replacement: "GRDB", isRegex: true)
        ]
        try store.save(entries)
        #expect(store.load() == entries)
    }

    @Test func saveCreatesIntermediateDirectories() throws {
        defer { cleanUp() }
        let store = PersonalDictionaryStore(fileURL: tempURL)
        try store.save([DictionaryEntry(pattern: "a", replacement: "b")])
        #expect(FileManager.default.fileExists(atPath: tempURL.path))
    }

    @Test func corruptFileLoadsAsEmpty() throws {
        defer { cleanUp() }
        try FileManager.default.createDirectory(
            at: tempURL.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try Data("not json".utf8).write(to: tempURL)
        let store = PersonalDictionaryStore(fileURL: tempURL)
        #expect(store.load() == [])
    }
}
