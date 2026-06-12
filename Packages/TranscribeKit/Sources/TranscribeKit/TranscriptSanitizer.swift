import Foundation

/// Strips the non-speech markers WhisperKit emits when audio has no speech
/// (e.g. "[BLANK_AUDIO]", "(silence)", "[ Music ]"). These are textual hints,
/// not tokenizer special tokens, so `skipSpecialTokens` does not remove them —
/// without this they would be inserted verbatim into the user's document.
///
/// Pure and synchronous so it can be unit-tested without the ASR pipeline.
public enum TranscriptSanitizer {
    /// Marker words that, when they make up the *entire* bracketed/parenthesized
    /// chunk, indicate non-speech audio rather than dictated content.
    static let nonSpeechWords: Set<String> = [
        "blank_audio", "blank audio", "silence", "silent", "no audio",
        "inaudible", "unintelligible", "noise", "background noise",
        "music", "music playing", "intro music", "outro music",
        "music fades", "music fades out", "applause", "laughter", "laughs",
        "clears throat", "coughing", "beep", "static"
    ]

    /// Whisper's notorious silence hallucinations — phrases it invents on
    /// faint or residual audio (trained-in from YouTube outros). Only ever
    /// compared against a segment's *entire* text, so a real sentence that
    /// contains these words is never touched.
    static let hallucinationPhrases: Set<String> = [
        "thank you", "thank you.", "thanks for watching",
        "thanks for watching!", "thank you for watching",
        "thank you for watching!", "you", "bye.", "bye bye."
    ]

    /// Whether an entire segment is one of Whisper's stock silence
    /// hallucinations. Meeting mode drops such segments — on faint game/music
    /// audio they appear constantly and outnumber any genuine use by far.
    public static func isLikelyHallucination(_ text: String) -> Bool {
        hallucinationPhrases.contains(
            text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    /// Removes non-speech markers and collapses the whitespace they leave behind.
    public static func clean(_ text: String) -> String {
        // Match a [...], (...), or *...* chunk and drop it only if its inner
        // text is a known non-speech marker — so legitimate parentheticals
        // are preserved.
        let pattern = #"[\[(]\s*([^\])]*?)\s*[\])]|\*\s*([^*]*?)\s*\*"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let ns = text as NSString
        var result = ""
        var cursor = 0
        for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let innerRange = match.range(at: 1).location != NSNotFound
                ? match.range(at: 1) : match.range(at: 2)
            let inner = ns.substring(with: innerRange)
                .lowercased()
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if nonSpeechWords.contains(inner) {
                // Keep text before this marker; skip the marker itself.
                result += ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
                cursor = match.range.location + match.range.length
            }
        }
        result += ns.substring(from: cursor)

        // Collapse the doubled spaces / stray spacing left by removals.
        result = result.replacingOccurrences(
            of: #"[ \t]{2,}"#, with: " ", options: .regularExpression
        )
        result = result.replacingOccurrences(
            of: #"\s+([,.!?;:])"#, with: "$1", options: .regularExpression
        )
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Collapses immediate repetitions of multi-word phrases — the signature
    /// of a decoder repetition loop on hard audio (speech over music beds):
    /// "the future looks like the future looks like the future looks like
    /// collection" → "the future looks like collection". Only *consecutive*
    /// repeats of 2+ word phrases are collapsed, so genuine refrains used
    /// apart from each other are never touched. Longest phrases collapse
    /// first so a looped sentence doesn't get nibbled into a wrong shorter
    /// collapse.
    public static func collapseRepeatedPhrases(
        _ text: String, maxPhraseWords: Int = 8
    ) -> String {
        var words = text.split(separator: " ").map(String.init)
        guard words.count >= 4 else { return text }
        func norm(_ w: String) -> String {
            w.lowercased().filter { $0.isLetter || $0.isNumber }
        }
        var changed = true
        while changed {
            changed = false
            for n in stride(from: min(maxPhraseWords, words.count / 2), through: 2, by: -1) {
                var i = 0
                while i + 2 * n <= words.count {
                    let a = words[i..<(i + n)].map(norm)
                    let b = words[(i + n)..<(i + 2 * n)].map(norm)
                    if a == b, !a.joined().isEmpty {
                        words.removeSubrange((i + n)..<(i + 2 * n))
                        changed = true
                    } else {
                        i += 1
                    }
                }
            }
        }
        return words.joined(separator: " ")
    }
}
