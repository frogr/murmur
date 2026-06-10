import Foundation

/// One user-defined find→replace rule applied to transcribed text.
public struct DictionaryEntry: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    /// Literal text or a regular expression, depending on `isRegex`.
    public var pattern: String
    public var replacement: String
    public var isRegex: Bool
    public var isEnabled: Bool

    public init(
        id: UUID = UUID(),
        pattern: String,
        replacement: String,
        isRegex: Bool = false,
        isEnabled: Bool = true
    ) {
        self.id = id
        self.pattern = pattern
        self.replacement = replacement
        self.isRegex = isRegex
        self.isEnabled = isEnabled
    }
}

/// JSON-file persistence for the personal dictionary. Lives in MurmurCore so
/// macOS, iOS, and the keyboard extension all share one model and format.
public final class PersonalDictionaryStore: @unchecked Sendable {
    private let fileURL: URL
    private let queue = DispatchQueue(label: "com.murmur.dictionary")

    /// - Parameter fileURL: Override for tests; defaults to
    ///   `~/Library/Application Support/Murmur/dictionary.json`.
    public init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? Self.defaultURL()
    }

    public static func defaultURL() -> URL {
        let support = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask
        )[0]
        return support.appendingPathComponent("Murmur/dictionary.json")
    }

    public func load() -> [DictionaryEntry] {
        queue.sync {
            guard let data = try? Data(contentsOf: fileURL) else { return [] }
            return (try? JSONDecoder().decode([DictionaryEntry].self, from: data)) ?? []
        }
    }

    public func save(_ entries: [DictionaryEntry]) throws {
        try queue.sync {
            let dir = fileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(
                at: dir, withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(entries).write(to: fileURL, options: .atomic)
        }
    }
}
