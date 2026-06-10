import Foundation

public struct TranscriptionResult: Sendable, Equatable {
    public let text: String

    public init(text: String) {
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

public enum TranscriberError: Error, Equatable {
    case modelNotDownloaded
    case notAuthorized
    case audioTooShort
    case engineFailure(String)
}
