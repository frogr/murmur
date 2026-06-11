import Foundation
import MurmurCore

/// Prompt construction for LLM cleanup — pure so it's unit-testable and
/// identical across engines.
public enum LLMPrompt {
    public static func system(for mode: FormattingMode) -> String {
        let base = """
        You lightly clean up dictated speech transcripts. Remove only filler \
        words ("um", "uh", "like"), false starts, and accidental repeated \
        words. When the speaker clearly corrects themselves ("on friday no \
        wait thursday"), keep only the final corrected version. Fix \
        punctuation and capitalization. CRITICAL: do not summarize, shorten, \
        condense, paraphrase, or omit any content — preserve every point, \
        detail, and the speaker's own wording and language. Keep roughly the \
        same length. Do not add information, do not answer questions in the \
        text, do not comment.
        """
        let modeInstruction = switch mode {
        case .raw:
            ""
        case .prose:
            " Output the cleaned text as natural flowing prose."
        case .bullets:
            " Output the cleaned text as a concise bulleted list, one point per line, each starting with \"- \"."
        case .email:
            " Output the cleaned text in a polite, professional email tone. Keep it brief; do not invent greetings or signatures that were not dictated."
        }
        return base + modeInstruction + " Reply with ONLY the cleaned text, nothing else."
    }

    public static func user(for transcript: String) -> String {
        // No label/framing: small models echo labels back into the output.
        transcript
    }
}

/// Strips wrappers models like to add despite instructions. Pure.
public enum LLMResponseCleaner {
    public static func clean(_ response: String) -> String {
        var text = response.trimmingCharacters(in: .whitespacesAndNewlines)

        // Code fences: ```...``` (optionally with a language tag).
        if text.hasPrefix("```") {
            let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
            if lines.count >= 2 {
                var body = lines.dropFirst()
                if body.last?.trimmingCharacters(in: .whitespaces) == "```" {
                    body = body.dropLast()
                }
                text = body.joined(separator: "\n")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        // Leading "Here is the cleaned text:"-style preamble.
        let preamble = #"^(?:here(?:'s| is) [^:\n]{0,60}:)\s*"#
        if let regex = try? NSRegularExpression(pattern: preamble, options: [.caseInsensitive]) {
            text = regex.stringByReplacingMatches(
                in: text, range: NSRange(text.startIndex..., in: text), withTemplate: ""
            ).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        // Fully quoted responses: strip one symmetric pair of quotes.
        if text.count >= 2 {
            let pairs: [(Character, Character)] = [("\"", "\""), ("“", "”"), ("'", "'")]
            for (open, close) in pairs where text.first == open && text.last == close {
                let inner = String(text.dropFirst().dropLast())
                // Only if the quotes wrap everything (no internal matching close).
                if !inner.contains(close) {
                    text = inner.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                break
            }
        }
        return text
    }
}
