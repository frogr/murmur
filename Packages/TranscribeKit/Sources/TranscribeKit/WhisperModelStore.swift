import Foundation
import MurmurCore

/// A WhisperKit model variant the UI can offer for download.
public struct WhisperModelVariant: Identifiable, Equatable, Sendable {
    public let name: String
    public let displayName: String
    public let approximateSize: String

    public var id: String { name }

    public init(name: String, displayName: String, approximateSize: String) {
        self.name = name
        self.displayName = displayName
        self.approximateSize = approximateSize
    }
}

public extension SettingKey where Value == String {
    static let selectedWhisperModel = SettingKey<String>(
        "selectedWhisperModel", default: WhisperModelCatalog.defaultVariant.name
    )
}

/// Static catalog of recommended variants plus on-disk layout. Download and
/// loading live in WhisperKitTranscriber; this part is pure and unit-tested.
public enum WhisperModelCatalog {
    public static let recommendedVariants: [WhisperModelVariant] = [
        WhisperModelVariant(
            name: "openai_whisper-tiny.en",
            displayName: "Tiny (English) — fastest",
            approximateSize: "~150 MB"
        ),
        WhisperModelVariant(
            name: "openai_whisper-base.en",
            displayName: "Base (English) — fast",
            approximateSize: "~290 MB"
        ),
        WhisperModelVariant(
            name: "openai_whisper-small.en",
            displayName: "Small (English) — recommended",
            approximateSize: "~950 MB"
        ),
        WhisperModelVariant(
            name: "openai_whisper-large-v3-v20240930_turbo",
            displayName: "Large v3 Turbo — most accurate (slower, one-time setup)",
            approximateSize: "~1.6 GB"
        )
    ]

    public static var defaultVariant: WhisperModelVariant {
        recommendedVariants[2] // small.en: best accuracy/speed balance
    }

    /// Root folder for downloaded models.
    public static func modelsRoot(appSupport: URL? = nil) -> URL {
        let support = appSupport ?? FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask
        )[0]
        return support.appendingPathComponent("Murmur/Models/whisperkit", isDirectory: true)
    }

    /// Folder a given variant lives in once downloaded. Mirrors WhisperKit's
    /// download layout: <root>/models/<hub repo>/<variant>.
    public static func folder(for variantName: String, appSupport: URL? = nil) -> URL {
        modelsRoot(appSupport: appSupport)
            .appendingPathComponent("models/argmaxinc/whisperkit-coreml", isDirectory: true)
            .appendingPathComponent(variantName, isDirectory: true)
    }

    /// The most accurate variant already on disk (the catalog is ordered
    /// fastest → most accurate). Offline work like the meeting final pass
    /// uses this: it costs no download and no live latency, only some
    /// processing time after the recording stops.
    public static func bestDownloadedVariant(appSupport: URL? = nil) -> String? {
        recommendedVariants.reversed()
            .first { isDownloaded($0.name, appSupport: appSupport) }?
            .name
    }

    /// A variant counts as downloaded when its folder contains CoreML bundles.
    public static func isDownloaded(_ variantName: String, appSupport: URL? = nil) -> Bool {
        let folder = folder(for: variantName, appSupport: appSupport)
        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil
        ) else { return false }
        return contents.contains { $0.pathExtension == "mlmodelc" }
    }
}
