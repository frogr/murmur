#if os(macOS)
import Foundation
import MurmurCore
import WhisperKit

/// WhisperKit-backed ASR. Owns model download + a lazily loaded pipeline for
/// the variant selected in settings.
public actor WhisperKitTranscriber: SegmentTranscriber {
    private var pipeline: WhisperKit?
    private var loadedVariant: String?
    private let settings: SettingsStore
    private let variantOverride: String?
    private let log = Log.logger(category: "WhisperKitTranscriber")

    /// - Parameter variant: pin a specific model (e.g. a tiny model for the
    ///   live-preview pipeline) instead of following the user's selected model.
    public init(settings: SettingsStore = .shared, variant: String? = nil) {
        self.settings = settings
        self.variantOverride = variant
    }

    private var selectedVariant: String {
        variantOverride ?? settings.get(.selectedWhisperModel)
    }

    public var isReady: Bool {
        WhisperModelCatalog.isDownloaded(selectedVariant)
    }

    /// Downloads a variant into the catalog folder, reporting 0…1 progress.
    public func download(
        variant: String,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws {
        let destination = WhisperModelCatalog.modelsRoot()
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        log.info("downloading \(variant, privacy: .public)")
        _ = try await WhisperKit.download(
            variant: variant,
            downloadBase: destination,
            useBackgroundSession: false,
            progressCallback: { item in
                progress(item.fractionCompleted)
            }
        )
        log.info("downloaded \(variant, privacy: .public)")
    }

    /// Downloads this transcriber's variant if it isn't on disk yet. Used to
    /// auto-provision the small live-preview model quietly in the background;
    /// never call this on the main model (that download is user-initiated with
    /// progress UI).
    public func ensureDownloaded() async throws {
        let variant = selectedVariant
        guard !WhisperModelCatalog.isDownloaded(variant) else { return }
        log.info("auto-provisioning preview model \(variant, privacy: .public)")
        try await download(variant: variant) { _ in }
    }

    public func prepare() async throws {
        let variant = selectedVariant
        if pipeline != nil, loadedVariant == variant { return }
        guard WhisperModelCatalog.isDownloaded(variant) else {
            throw TranscriberError.modelNotDownloaded
        }
        let folder = WhisperModelCatalog.folder(for: variant)
        // Pin downloadBase + tokenizerFolder to our Application Support tree.
        // Otherwise WhisperKit's tokenizer load falls back to the Hub default
        // (~/Documents/huggingface), which trips the macOS "access your
        // Documents folder" TCC prompt on every launch. See DECISIONS.md.
        let config = WhisperKitConfig(
            downloadBase: WhisperModelCatalog.modelsRoot(),
            modelFolder: folder.path,
            tokenizerFolder: folder,
            load: true
        )
        pipeline = try await WhisperKit(config)
        loadedVariant = variant
        log.info("loaded \(variant, privacy: .public)")
    }

    public func transcribe(
        samples: [Float], sampleRate: Double
    ) async throws -> TranscriptionResult {
        guard samples.count > Int(sampleRate / 4) else {
            throw TranscriberError.audioTooShort
        }
        try await prepare()
        guard let pipeline else { throw TranscriberError.modelNotDownloaded }

        // Force English (the turbo model is multilingual; auto-detect can
        // misfire on short/noisy clips), drop timestamps we don't need for
        // dictation, and keep WhisperKit's robust defaults for temperature
        // fallback + compression/logprob/no-speech thresholds. Multilingual is
        // a future feature; revisit `language` then.
        let options = DecodingOptions(
            task: .transcribe,
            language: "en",
            temperature: 0,
            usePrefillPrompt: true,
            detectLanguage: false,
            skipSpecialTokens: true,
            withoutTimestamps: true,
            // Split long audio at VAD boundaries and decode windows
            // concurrently — a >60s dictation took ~10s sequentially.
            chunkingStrategy: .vad
        )
        let results = try await pipeline.transcribe(
            audioArray: samples, decodeOptions: options
        )
        let joined = results.map(\.text).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // Drop "[BLANK_AUDIO]"/"(silence)"-style non-speech markers so they're
        // never inserted as literal text.
        let text = TranscriptSanitizer.clean(joined)
        return TranscriptionResult(text: text)
    }

    /// Like `transcribe`, but keeps per-segment timestamps (seconds, relative
    /// to the start of `samples`). Meeting mode uses this to interleave
    /// speakers and cite moments; dictation sticks to the flat text.
    public func transcribeSegments(
        samples: [Float], sampleRate: Double
    ) async throws -> [SpeechSegment] {
        guard samples.count > Int(sampleRate / 4) else {
            throw TranscriberError.audioTooShort
        }
        try await prepare()
        guard let pipeline else { throw TranscriberError.modelNotDownloaded }

        let options = DecodingOptions(
            task: .transcribe,
            language: "en",
            temperature: 0,
            usePrefillPrompt: true,
            detectLanguage: false,
            skipSpecialTokens: true,
            withoutTimestamps: false,
            chunkingStrategy: .vad
        )
        let results = try await pipeline.transcribe(
            audioArray: samples, decodeOptions: options
        )
        var segments: [SpeechSegment] = []
        for result in results {
            for segment in result.segments {
                let text = TranscriptSanitizer.clean(
                    segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
                )
                guard !text.isEmpty else { continue }
                segments.append(SpeechSegment(
                    start: TimeInterval(segment.start),
                    end: TimeInterval(segment.end),
                    text: text
                ))
            }
        }
        return segments
    }
}
#endif
