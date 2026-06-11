import Foundation

/// The outcome of scanning a dictation transcript for spoken editing commands.
public struct VoiceCommandResult: Equatable, Sendable {
    /// Text to carry forward (with the recognized command phrases removed).
    /// Line-break commands are left as words here so they survive LLM cleanup;
    /// apply ``VoiceCommand/formatLineBreaks(_:)`` as the final step.
    public var text: String
    /// "scratch that" / "never mind" — discard this dictation, insert nothing.
    public var discard: Bool
    /// "send it" / "press enter" — press Return after inserting the text.
    public var pressReturnAfter: Bool

    public init(text: String, discard: Bool = false, pressReturnAfter: Bool = false) {
        self.text = text
        self.discard = discard
        self.pressReturnAfter = pressReturnAfter
    }
}

/// Detects a small, high-value set of spoken editing commands in dictated text.
///
/// Conservative by design: each command only fires on a clear, bounded phrase,
/// so ordinary speech that happens to contain these words is rarely misread.
/// The risky-but-useful ones (line breaks) require a sentence boundary so
/// "a new line of code" is left alone while "…done. New line. Next item" is not.
public enum VoiceCommand {
    /// Whole-utterance discards. Matched against the normalized full transcript
    /// (so we never throw away real content that merely ends with these words).
    static let discardPhrases: Set<String> = [
        "scratch that", "scratch all that", "scratch all of that",
        "never mind", "nevermind", "cancel that", "delete that",
        "delete all that", "forget that", "forget all that"
    ]

    /// Trailing "send" commands. Stripped from the end; sets `pressReturnAfter`.
    static let sendPhrases = [
        "send the message", "send message", "send it", "send that",
        "press enter", "hit enter", "press return", "hit return"
    ]

    static let leadingHesitations = ["okay ", "ok ", "no ", "wait ", "oops ", "uh ", "um "]

    public static func parse(_ raw: String) -> VoiceCommandResult {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return VoiceCommandResult(text: text) }

        if isDiscard(text) {
            return VoiceCommandResult(text: "", discard: true)
        }

        var working = text
        var pressReturn = false
        if let stripped = stripTrailingSend(working) {
            working = stripped.trimmingCharacters(in: .whitespacesAndNewlines)
            pressReturn = true
        }

        return VoiceCommandResult(text: working, pressReturnAfter: pressReturn)
    }

    /// Converts spoken "new line" / "new paragraph" commands into real breaks.
    /// Run this as the final formatting step (after any LLM cleanup), so the
    /// breaks land in the inserted text regardless of formatting mode.
    public static func formatLineBreaks(_ text: String) -> String {
        var result = text
        // Longer phrase first. Fire only when the command sits at a clause
        // boundary (string start or just after sentence punctuation), so a
        // phrase like "a new line of code" is left untouched.
        result = regexReplace(
            result,
            #"(?i)(?:^|(?<=[.!?,;:]))[ \t]*\bnew paragraph\b[ \t]*[.!?,;:]*[ \t]*"#,
            with: "\n\n"
        )
        result = regexReplace(
            result,
            #"(?i)(?:^|(?<=[.!?,;:]))[ \t]*\bnew line\b[ \t]*[.!?,;:]*[ \t]*"#,
            with: "\n"
        )
        return result
    }

    // MARK: - Helpers

    static func normalizedForMatch(_ s: String) -> String {
        s.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " \t\n.,!?…\""))
    }

    static func isDiscard(_ text: String) -> Bool {
        var t = normalizedForMatch(text)
        var changed = true
        while changed {
            changed = false
            for lead in leadingHesitations where t.hasPrefix(lead) {
                t = String(t.dropFirst(lead.count))
                changed = true
            }
        }
        return discardPhrases.contains(t)
    }

    /// Removes a trailing send command, returning the text before it. Returns
    /// "" when the whole utterance is just a send command. nil if none found.
    static func stripTrailingSend(_ text: String) -> String? {
        if sendPhrases.contains(normalizedForMatch(text)) { return "" }
        // Longest phrases first so "send the message" wins over "send message".
        for phrase in sendPhrases.sorted(by: { $0.count > $1.count }) {
            // Require a separator before the phrase so "godsend it" doesn't match.
            let pattern = #"[\s,;:.!?]+"# + NSRegularExpression.escapedPattern(for: phrase) + #"[\s.!?]*$"#
            guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
            else { continue }
            let ns = text as NSString
            if let m = re.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
               m.range.location != NSNotFound {
                return ns.substring(to: m.range.location)
            }
        }
        return nil
    }

    static func regexReplace(_ text: String, _ pattern: String, with replacement: String) -> String {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return text }
        let ns = text as NSString
        return re.stringByReplacingMatches(
            in: text, range: NSRange(location: 0, length: ns.length), withTemplate: replacement
        )
    }
}
