import Foundation

/// One speaker's contiguous stretch of a meeting, on the meeting's absolute
/// timeline. Built by transcribing each audio channel separately (mic = "Me",
/// system audio = "Them") — channel separation is what makes the speaker
/// attribution reliable, where a mixed-down recording destroys it.
public struct SpeakerTurn: Sendable, Equatable, Codable {
    public var speaker: String
    /// Seconds from the start of the meeting.
    public var start: TimeInterval
    public var end: TimeInterval
    public var text: String

    public init(speaker: String, start: TimeInterval, end: TimeInterval, text: String) {
        self.speaker = speaker
        self.start = start
        self.end = end
        self.text = text
    }

    /// "12:34" / "1:02:34" for citations and transcript lines.
    public static func timestamp(_ t: TimeInterval) -> String {
        let s = max(0, Int(t.rounded()))
        if s >= 3600 {
            return String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
        }
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    /// Sorts raw per-channel segments into meeting order and merges runs by
    /// the same speaker (gaps below `maxGap`) into single readable turns.
    public static func interleave(
        _ events: [SpeakerTurn], maxGap: TimeInterval = 2.5
    ) -> [SpeakerTurn] {
        let sorted = events
            .filter { !$0.text.isEmpty }
            .sorted { $0.start == $1.start ? $0.end < $1.end : $0.start < $1.start }
        var merged: [SpeakerTurn] = []
        for event in sorted {
            if var last = merged.last, last.speaker == event.speaker,
               event.start - last.end <= maxGap {
                last.text += " " + event.text
                last.end = max(last.end, event.end)
                merged[merged.count - 1] = last
            } else {
                merged.append(event)
            }
        }
        return merged
    }

    /// The flat transcript: one "[m:ss] Speaker: text" line per turn. This is
    /// what gets summarized (the LLM cites these timestamps) and copied.
    public static func renderTranscript(_ turns: [SpeakerTurn]) -> String {
        turns
            .map { "[\(timestamp($0.start))] \($0.speaker): \($0.text)" }
            .joined(separator: "\n")
    }

    /// Drops mic ("Me") events whose words are mostly contained in
    /// time-overlapping system ("Them") events — residual speaker echo the
    /// DSP couldn't fully cancel. The system channel is digitally clean, so
    /// when both channels say the same thing at the same moment, the mic copy
    /// is the echo. Matching is on word bigrams: echo shares long runs of
    /// consecutive words, where genuine brief replies ("yeah, that's true")
    /// share vocabulary but not runs.
    public static func dropEchoDuplicates(
        _ events: [SpeakerTurn],
        micSpeaker: String = "Me", referenceSpeaker: String = "Them",
        window: TimeInterval = 4, threshold: Double = 0.6
    ) -> [SpeakerTurn] {
        let references = events.filter { $0.speaker == referenceSpeaker }
        guard !references.isEmpty else { return events }
        return events.filter { event in
            guard event.speaker == micSpeaker else { return true }
            let mine = bigrams(of: event.text)
            guard mine.count >= 2 else { return true } // too short to judge
            var nearby = Set<String>()
            for ref in references
            where ref.start < event.end + window && ref.end > event.start - window {
                nearby.formUnion(bigrams(of: ref.text))
            }
            guard !nearby.isEmpty else { return true }
            let overlap = mine.filter { nearby.contains($0) }.count
            return Double(overlap) / Double(mine.count) < threshold
        }
    }

    /// Trims the other speaker's words off the FRONT of mic turns. When the
    /// user starts talking right as the call audio ends, the echo tail and
    /// the genuine speech land in one voiced region: the turn is mostly real
    /// (so `dropEchoDuplicates` keeps it, correctly) and the region's overall
    /// echo correlation is diluted below the drop threshold — yet its first
    /// words belong to "Them". Those words are verbatim in the reference
    /// channel, so strip the longest run of leading mic words that appears
    /// contiguously in a time-adjacent reference turn. A turn whose remainder
    /// after trimming is negligible was all echo and is dropped.
    public static func trimEchoPrefixes(
        _ events: [SpeakerTurn],
        micSpeaker: String = "Me", referenceSpeaker: String = "Them",
        window: TimeInterval = 6, minRun: Int = 2
    ) -> [SpeakerTurn] {
        let references = events.filter { $0.speaker.hasPrefix(referenceSpeaker) }
        guard !references.isEmpty else { return events }
        var out: [SpeakerTurn] = []
        for event in events {
            guard event.speaker == micSpeaker else { out.append(event); continue }
            var refWords: [String] = []
            for ref in references
            where ref.start < event.start + window && ref.end > event.start - window {
                refWords += tokens(of: ref.text).map(\.normalized).suffix(60)
            }
            guard !refWords.isEmpty else { out.append(event); continue }
            let micTokens = tokens(of: event.text)
            let run = longestPrefixRun(micTokens.map(\.normalized), in: refWords)
            guard run >= minRun else { out.append(event); continue }
            // ≤2 words riding on a confirmed-echo head are echo debris the
            // ASR misheard (so they don't match the reference text verbatim).
            guard micTokens.count - run > 2 else { continue }
            var trimmed = event
            trimmed.text = micTokens[run...].map { String($0.original) }.joined(separator: " ")
            let fraction = Double(run) / Double(micTokens.count)
            trimmed.start = event.start + (event.end - event.start) * fraction
            out.append(trimmed)
        }
        return out
    }

    /// Trims the other speaker's words off the END of mic turns — the
    /// mirror of `trimEchoPrefixes`. When the user stops talking and the
    /// call answers immediately, the echo of the reply lands in the same
    /// mic voiced region before it closes, so the turn ends with words that
    /// belong to "Them" (and the matching "Them" turn then reads as a
    /// duplicate). Strip the longest run of trailing mic words that appears
    /// contiguously near the START of a reference turn beginning around the
    /// mic turn's end. `minRun` is 3 here (vs 2 for prefixes): people do
    /// genuinely echo a couple of words back ("sounds good"), but three+
    /// consecutive shared words at exactly the handoff moment is echo.
    public static func trimEchoSuffixes(
        _ events: [SpeakerTurn],
        micSpeaker: String = "Me", referenceSpeaker: String = "Them",
        window: TimeInterval = 6, minRun: Int = 3
    ) -> [SpeakerTurn] {
        let references = events.filter { $0.speaker.hasPrefix(referenceSpeaker) }
        guard !references.isEmpty else { return events }
        var out: [SpeakerTurn] = []
        for event in events {
            guard event.speaker == micSpeaker else { out.append(event); continue }
            var refWords: [String] = []
            for ref in references
            where ref.start < event.end + window && ref.end > event.end - window {
                refWords += tokens(of: ref.text).map(\.normalized).prefix(60)
            }
            guard !refWords.isEmpty else { out.append(event); continue }
            let micTokens = tokens(of: event.text)
            // A suffix run is a prefix run of the reversed sequences.
            let run = longestPrefixRun(
                Array(micTokens.map(\.normalized).reversed()), in: Array(refWords.reversed())
            )
            guard run >= minRun else { out.append(event); continue }
            guard micTokens.count - run > 2 else { continue }
            var trimmed = event
            trimmed.text = micTokens[..<(micTokens.count - run)]
                .map { String($0.original) }.joined(separator: " ")
            let fraction = Double(run) / Double(micTokens.count)
            trimmed.end = event.end - (event.end - event.start) * fraction
            out.append(trimmed)
        }
        return out
    }

    /// Longest k such that `prefix[0..<k]` appears as a contiguous run
    /// somewhere in `words`.
    private static func longestPrefixRun(_ prefix: [String], in words: [String]) -> Int {
        guard let first = prefix.first else { return 0 }
        var best = 0
        for start in words.indices where words[start] == first {
            var k = 0
            while k < prefix.count, start + k < words.count, words[start + k] == prefix[k] {
                k += 1
            }
            best = max(best, k)
        }
        return best
    }

    /// Whitespace tokens paired with a case/punctuation-insensitive form, so
    /// matching is forgiving but the kept text preserves the original.
    private static func tokens(of text: String) -> [(original: Substring, normalized: String)] {
        text.split(whereSeparator: { $0.isWhitespace }).map { token in
            (token, token.lowercased().filter { $0.isLetter || $0.isNumber })
        }
    }

    private static func bigrams(of text: String) -> [String] {
        let words = text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
        guard words.count >= 2 else { return [] }
        return (0..<(words.count - 1)).map { words[$0] + " " + words[$0 + 1] }
    }
}
