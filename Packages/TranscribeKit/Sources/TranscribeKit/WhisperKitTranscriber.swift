#if os(macOS)
import Foundation
import MurmurCore
import WhisperKit

/// WhisperKit-backed ASR. Owns model download + a lazily loaded pipeline for
/// the variant selected in settings.
public actor WhisperKitTranscriber: Transcriber {
    private var pipeline: WhisperKit?
    private var loadedVariant: String?
    private let settings: SettingsStore
    private let log = Log.logger(category: "WhisperKitTranscriber")

    public init(settings: SettingsStore = .shared) {
        self.settings = settings
    }

    private var selectedVariant: String {
        settings.get(.selectedWhisperModel)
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

        let options = DecodingOptions(
            task: .transcribe,
            temperature: 0,
            usePrefillPrompt: true,
            skipSpecialTokens: true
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
}
#endif
