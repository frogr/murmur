#if os(macOS)
import FluidAudio
import Foundation
import MurmurCore

/// pyannote-class speaker diarization (FluidAudio's CoreML port of the
/// community-1 pipeline, ~10.6% DER on AMI-SDM) for splitting the meeting's
/// "Them" channel into individual voices. Offline-only by design: streaming
/// diarization is 2-4x worse everywhere, and the meeting pipeline already
/// rebuilds the transcript after recording stops.
public actor MeetingDiarizer {
    /// One who-spoke-when span on the audio's own timeline.
    public struct Span: Sendable, Equatable {
        public let speaker: String
        public let start: TimeInterval
        public let end: TimeInterval

        public init(speaker: String, start: TimeInterval, end: TimeInterval) {
            self.speaker = speaker
            self.start = start
            self.end = end
        }
    }

    private let manager = OfflineDiarizerManager()
    private let log = Log.logger(category: "MeetingDiarizer")

    public init() {}

    /// Diarizes 16 kHz mono samples. The CoreML models are small (tens of
    /// MB) and auto-provision into FluidAudio's Application Support cache on
    /// first use; offline first use fails gracefully (callers fall back).
    public func diarize(samples: [Float]) async throws -> [Span] {
        try await manager.prepareModels()
        let result = try await manager.process(audio: samples)
        return result.segments.map {
            Span(
                speaker: $0.speakerId,
                start: TimeInterval($0.startTimeSeconds),
                end: TimeInterval($0.endTimeSeconds)
            )
        }
    }
}
#endif
