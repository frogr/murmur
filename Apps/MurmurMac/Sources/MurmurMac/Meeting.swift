import Foundation
import MurmurCore
import TranscribeKit

/// One recorded long-form session: the full transcript plus an optional
/// AI-generated summary and action items.
struct Meeting: Identifiable, Codable, Equatable {
    var id: UUID
    var title: String
    var startedAt: Date
    var duration: TimeInterval
    var transcript: String
    var summary: String?
    var actionItems: [String]
    /// Speaker-attributed turns (mic = "Me", system audio = "Them"). Nil for
    /// meetings recorded before turns existed — `transcript` is the fallback.
    var turns: [SpeakerTurn]?

    init(
        id: UUID = UUID(),
        title: String,
        startedAt: Date,
        duration: TimeInterval = 0,
        transcript: String = "",
        summary: String? = nil,
        actionItems: [String] = [],
        turns: [SpeakerTurn]? = nil
    ) {
        self.id = id
        self.title = title
        self.startedAt = startedAt
        self.duration = duration
        self.transcript = transcript
        self.summary = summary
        self.actionItems = actionItems
        self.turns = turns
    }

    var wordCount: Int {
        transcript.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
    }
}

/// Persists meetings as individual JSON files under Application Support, so a
/// corrupt or partial write can never take down the whole history.
@MainActor
final class MeetingStore: ObservableObject {
    @Published private(set) var meetings: [Meeting] = []

    private let directory: URL
    private let log = Log.logger(category: "Meetings")

    init() {
        let base = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Murmur/Meetings", isDirectory: true)
        directory = base
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        load()
    }

    func load() {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil
        )) ?? []
        let decoder = JSONDecoder()
        meetings = files
            .filter { $0.pathExtension == "json" }
            .compactMap { url in
                guard let data = try? Data(contentsOf: url) else { return nil }
                return try? decoder.decode(Meeting.self, from: data)
            }
            .sorted { $0.startedAt > $1.startedAt }
    }

    func save(_ meeting: Meeting) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        let url = directory.appendingPathComponent("\(meeting.id.uuidString).json")
        do {
            try encoder.encode(meeting).write(to: url, options: .atomic)
        } catch {
            log.error("meeting save failed: \(error, privacy: .public)")
        }
        if let index = meetings.firstIndex(where: { $0.id == meeting.id }) {
            meetings[index] = meeting
        } else {
            meetings.insert(meeting, at: 0)
        }
        meetings.sort { $0.startedAt > $1.startedAt }
    }

    func delete(_ meeting: Meeting) {
        let url = directory.appendingPathComponent("\(meeting.id.uuidString).json")
        try? FileManager.default.removeItem(at: url)
        meetings.removeAll { $0.id == meeting.id }
    }
}
