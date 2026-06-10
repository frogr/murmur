import Foundation

/// Deterministic cleanup of raw ASR output: strips filler words, fixes
/// punctuation spacing, and capitalizes sentences. Pure and synchronous.
public struct RuleRefiner: TextRefiner {
    public let name = "rules"

    /// Conservative defaults: vocalized pauses only, never real words.
    public static let defaultFillerWords: Set<String> = [
        "um", "umm", "uh", "uhh", "uhm", "er", "erm", "ah", "ahh", "hmm", "mhm"
    ]

    private let fillerWords: Set<String>

    public init(fillerWords: Set<String> = RuleRefiner.defaultFillerWords) {
        self.fillerWords = fillerWords
    }

    public func refine(_ text: String) async throws -> String {
        refineSync(text)
    }

    /// Synchronous core, exposed for tests and the latency-critical path.
    public func refineSync(_ text: String) -> String {
        var result = stripFillers(text)
        result = normalizePunctuationSpacing(result)
        result = capitalizeSentences(result)
        return result
    }

    // MARK: - Stages

    private func stripFillers(_ text: String) -> String {
        guard !fillerWords.isEmpty else { return text }
        let alternation = fillerWords
            .map(NSRegularExpression.escapedPattern(for:))
            .joined(separator: "|")
        // The filler plus any punctuation immediately attached to it
        // ("um,", "uh…") goes away; spacing is repaired in the next stage.
        let pattern = #"(?i)(?<![\p{L}\p{N}])(\#(alternation))(?![\p{L}\p{N}])[,.…]*"#
        let stripped = replace(text, pattern: pattern, with: "")
        return stripped
    }

    private func normalizePunctuationSpacing(_ text: String) -> String {
        var result = text
        // Collapse punctuation runs left behind by filler removal (", ," →
        // ","), but leave dot-runs alone — "..." is a deliberate ellipsis.
        result = replace(result, pattern: #"([,.;:!?])(\s*[,;:])+"#, with: "$1")
        // No space before closing punctuation.
        result = replace(result, pattern: #"\s+([,.;:!?])"#, with: "$1")
        // Exactly one space after sentence punctuation (not inside numbers
        // like 3.14 or 1,000, and not inside an ellipsis).
        result = replace(result, pattern: #"([,.;:!?])(?!\s|$|\d|\.)"#, with: "$1 ")
        // Collapse whitespace runs.
        result = replace(result, pattern: #"[ \t]{2,}"#, with: " ")
        // Leading punctuation orphaned by a stripped filler ("Um, hello").
        result = replace(result, pattern: #"^\s*[,.;:]+\s*"#, with: "")
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func capitalizeSentences(_ text: String) -> String {
        guard !text.isEmpty else { return text }
        var characters = Array(text)
        var capitalizeNext = true
        for index in characters.indices {
            let character = characters[index]
            if capitalizeNext, character.isLetter {
                characters[index] = Character(character.uppercased())
                capitalizeNext = false
            } else if ".!?".contains(character) {
                let previous = index > characters.startIndex
                    ? characters[characters.index(before: index)] : nil
                let next = index < characters.index(before: characters.endIndex)
                    ? characters[characters.index(after: index)] : nil
                // A period inside a number (3.14) doesn't end a sentence,
                // and neither does one inside an ellipsis ("is… a").
                let isDecimalPoint = character == "."
                    && previous?.isNumber == true && next?.isNumber == true
                let isEllipsis = character == "." && (previous == "." || next == ".")
                if !isDecimalPoint && !isEllipsis {
                    capitalizeNext = true
                }
            }
        }
        var result = String(characters)
        // Standalone pronoun "i".
        result = replace(result, pattern: #"\bi\b"#, with: "I")
        return result
    }

    private func replace(_ text: String, pattern: String, with template: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        return regex.stringByReplacingMatches(
            in: text,
            range: NSRange(text.startIndex..., in: text),
            withTemplate: template
        )
    }
}
