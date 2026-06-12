import Foundation
import Testing
@testable import TranscribeKit

@Suite("WhisperModelCatalog")
struct WhisperModelCatalogTests {
    @Test func catalogHasVariantsAndUniqueNames() {
        let names = WhisperModelCatalog.recommendedVariants.map(\.name)
        #expect(!names.isEmpty)
        #expect(Set(names).count == names.count)
    }

    @Test func defaultVariantIsInCatalog() {
        #expect(WhisperModelCatalog.recommendedVariants
            .contains(WhisperModelCatalog.defaultVariant))
    }

    @Test func folderIsScopedUnderMurmurModels() {
        let root = URL(fileURLWithPath: "/tmp/support")
        let folder = WhisperModelCatalog.folder(for: "openai_whisper-base.en", appSupport: root)
        #expect(folder.path.hasPrefix("/tmp/support/Murmur/Models/whisperkit"))
        #expect(folder.lastPathComponent == "openai_whisper-base.en")
    }

    @Test func notDownloadedWhenFolderMissing() {
        let root = URL(fileURLWithPath: "/tmp/definitely-missing-\(UUID().uuidString)")
        #expect(!WhisperModelCatalog.isDownloaded("openai_whisper-base.en", appSupport: root))
    }

    @Test func bestDownloadedVariantPrefersMostAccurate() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("murmur-models-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }

        #expect(WhisperModelCatalog.bestDownloadedVariant(appSupport: root) == nil)

        for variant in ["openai_whisper-tiny.en", "openai_whisper-small.en"] {
            try FileManager.default.createDirectory(
                at: WhisperModelCatalog.folder(for: variant, appSupport: root)
                    .appendingPathComponent("AudioEncoder.mlmodelc"),
                withIntermediateDirectories: true
            )
        }
        #expect(
            WhisperModelCatalog.bestDownloadedVariant(appSupport: root)
                == "openai_whisper-small.en"
        )
    }

    @Test func downloadedWhenFolderHasCompiledModels() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("murmur-models-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }

        let variant = "openai_whisper-tiny.en"
        let folder = WhisperModelCatalog.folder(for: variant, appSupport: root)
        try FileManager.default.createDirectory(
            at: folder.appendingPathComponent("AudioEncoder.mlmodelc"),
            withIntermediateDirectories: true
        )
        #expect(WhisperModelCatalog.isDownloaded(variant, appSupport: root))
        #expect(!WhisperModelCatalog.isDownloaded("openai_whisper-base.en", appSupport: root))
    }
}
