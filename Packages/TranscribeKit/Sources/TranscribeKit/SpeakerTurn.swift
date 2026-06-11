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

    private static func bigrams(of text: String) -> [String] {
        let words = text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
        guard words.count >= 2 else { return [] }
        return (0..<(words.count - 1)).map { words[$0] + " " + words[$0 + 1] }
    }
}
