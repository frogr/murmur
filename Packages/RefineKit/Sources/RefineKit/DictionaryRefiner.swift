import Foundation
import MurmurCore

/// Applies the user's personal dictionary: literal entries are
/// case-insensitive whole-word replacements; regex entries are applied
/// verbatim with template substitution ($1 …). Invalid patterns are skipped.
public struct DictionaryRefiner: TextRefiner {
    public let name = "dictionary"

    private let entries: [DictionaryEntry]

    public init(entries: [DictionaryEntry]) {
        self.entries = entries
    }

    public func refine(_ text: String) async throws -> String {
        refineSync(text)
    }

    /// Synchronous core, exposed for tests and the latency-critical path.
    public func refineSync(_ text: String) -> String {
        var result = text
        for entry in entries where entry.isEnabled && !entry.pattern.isEmpty {
            guard let regex = Self.regex(for: entry) else { continue }
            let template = entry.isRegex
                ? entry.replacement
                : NSRegularExpression.escapedTemplate(for: entry.replacement)
            result = regex.stringByReplacingMatches(
                in: result,
                range: NSRange(result.startIndex..., in: result),
                withTemplate: template
            )
        }
        return result
    }

    static func regex(for entry: DictionaryEntry) -> NSRegularExpression? {
        if entry.isRegex {
            return try? NSRegularExpression(pattern: entry.pattern)
        }
        let escaped = NSRegularExpression.escapedPattern(for: entry.pattern)
        // Word boundaries only where the pattern edge is a word character —
        // "k8s" gets them, "c++" must not (no boundary after '+').
        let leading = entry.pattern.first.map(isWordCharacter) == true ? #"\b"# : ""
        let trailing = entry.pattern.last.map(isWordCharacter) == true ? #"\b"# : ""
        return try? NSRegularExpression(
            pattern: leading + escaped + trailing,
            options: [.caseInsensitive]
        )
    }

    private static func isWordCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character == "_"
    }
}
