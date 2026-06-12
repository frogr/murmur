import Foundation

public struct TranscriptionResult: Sendable, Equatable {
    public let text: String

    public init(text: String) {
        self.text = text
    }
}

/// One decoded span of speech, with offsets in seconds relative to the start
/// of the audio passed in. Produced by timestamp-aware transcription (meeting
/// mode), where dictation only needs the flat text.
public struct SpeechSegment: Sendable, Equatable {
    public let start: TimeInterval
    public let end: TimeInterval
    public let text: String

    public init(start: TimeInterval, end: TimeInterval, text: String) {
        self.start = start
        self.end = end
        self.text = text
    }
}

/// ASR engine abstraction. Implementations: WhisperKitTranscriber (macOS),
/// AppleSpeechTranscriber (SFSpeechRecognizer, on-device — primary on iOS).
public protocol Transcriber: Sendable {
    /// Whether the engine can transcribe right now (model downloaded,
    /// permission granted, …). Cheap; safe to poll from UI.
    var isReady: Bool { get async }

    /// Loads models/resources. Idempotent; call before first transcribe
    /// to keep key-release latency down.
    func prepare() async throws

    /// Transcribes mono PCM samples (typically 16 kHz from CaptureKit).
    func transcribe(samples: [Float], sampleRate: Double) async throws -> TranscriptionResult
}

/// Timestamp-aware engines (meeting mode): decode into time-offset
/// segments. Both Whisper and Parakeet conform, so the meeting pipeline
/// can pick the best engine per pass.
public protocol SegmentTranscriber: Transcriber {
    func transcribeSegments(samples: [Float], sampleRate: Double) async throws -> [SpeechSegment]
}

public enum TranscriberError: Error, Equatable {
    case modelNotDownloaded
    case notAuthorized
    case audioTooShort
    case engineFailure(String)
}
