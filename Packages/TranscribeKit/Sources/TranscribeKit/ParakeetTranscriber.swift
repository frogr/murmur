#if os(macOS)
import FluidAudio
import Foundation
import MurmurCore

/// NVIDIA Parakeet TDT v3 via FluidAudio (CoreML, Apache-2.0) — the meeting
/// engine. Conversational-tuned: lower English WER than Whisper large-v3 on
/// call audio, ~10x faster on Apple Silicon, drops fillers instead of
/// repetition-looping on music beds. Dictation stays on Whisper, whose
/// prompt-biased custom vocabulary is stronger for names and jargon.
public actor ParakeetTranscriber: SegmentTranscriber {
    private var manager: AsrManager?
    private let log = Log.logger(category: "ParakeetTranscriber")

    public init() {}

    /// Models live in FluidAudio's Application Support cache
    /// (~/Library/Application Support/FluidAudio/Models).
    public static var isDownloaded: Bool {
        AsrModels.modelsExist(at: AsrModels.defaultCacheDirectory(for: .v3))
    }

    public var isReady: Bool { Self.isDownloaded }

    /// Explicit, user-initiated download (~1 GB). Never triggered silently.
    public static func download(progress: @escaping @Sendable (Double) -> Void) async throws {
        _ = try await AsrModels.download(version: .v3) { update in
            progress(update.fractionCompleted)
        }
    }

    public func prepare() async throws {
        guard manager == nil else { return }
        // loadFromCache would download missing files; gate it so a missing
        // model is an error, not a surprise 1 GB fetch.
        guard Self.isDownloaded else { throw TranscriberError.modelNotDownloaded }
        let models = try await AsrModels.loadFromCache(version: .v3)
        let loaded = AsrManager(config: .default)
        try await loaded.loadModels(models)
        manager = loaded
        log.info("parakeet tdt v3 loaded")
    }

    public func transcribe(samples: [Float], sampleRate: Double) async throws -> TranscriptionResult {
        let segments = try await transcribeSegments(samples: samples, sampleRate: sampleRate)
        return TranscriptionResult(text: segments.map(\.text).joined(separator: " "))
    }

    public func transcribeSegments(
        samples: [Float], sampleRate: Double
    ) async throws -> [SpeechSegment] {
        guard samples.count > Int(sampleRate / 4) else {
            throw TranscriberError.audioTooShort
        }
        try await prepare()
        guard let manager else { throw TranscriberError.modelNotDownloaded }
        var state = try TdtDecoderState()
        let result = try await manager.transcribe(samples, decoderState: &state)
        return Self.segments(from: result)
    }

    /// Groups token timings into segments on speech gaps so the meeting
    /// pipeline gets timestamped turns; one whole-audio segment when the
    /// engine returned no timings.
    static func segments(from result: ASRResult, gap: TimeInterval = 0.8) -> [SpeechSegment] {
        guard let timings = result.tokenTimings, !timings.isEmpty else {
            let text = TranscriptSanitizer.clean(result.text)
            return text.isEmpty ? [] : [SpeechSegment(start: 0, end: result.duration, text: text)]
        }
        var segments: [SpeechSegment] = []
        var run: [TokenTiming] = []
        func flush() {
            guard let first = run.first, let last = run.last else { return }
            let text = TranscriptSanitizer.clean(joined(run))
            if !text.isEmpty {
                segments.append(SpeechSegment(start: first.startTime, end: last.endTime, text: text))
            }
            run = []
        }
        for timing in timings {
            if let last = run.last, timing.startTime - last.endTime >= gap { flush() }
            run.append(timing)
        }
        flush()
        return segments
    }

    /// SentencePiece tokens concatenate directly; "▁" marks word starts.
    private static func joined(_ timings: [TokenTiming]) -> String {
        timings.map(\.token).joined()
            .replacingOccurrences(of: "\u{2581}", with: " ")
            .trimmingCharacters(in: .whitespaces)
    }
}
#endif
