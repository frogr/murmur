import SwiftUI
import MurmurCore
import TranscribeKit

/// Download/select state for the WhisperKit model list in Settings.
@MainActor
final class ModelsModel: ObservableObject {
    struct Row: Identifiable {
        let variant: WhisperModelVariant
        var downloaded: Bool
        var id: String { variant.id }
    }

    @Published var rows: [Row] = []
    @Published var selected: String = SettingsStore.shared.get(.selectedWhisperModel)
    @Published var progress: [String: Double] = [:]
    @Published var errorMessage: String?

    private let transcriber: WhisperKitTranscriber

    init(transcriber: WhisperKitTranscriber) {
        self.transcriber = transcriber
        refresh()
    }

    func refresh() {
        rows = WhisperModelCatalog.recommendedVariants.map {
            Row(variant: $0, downloaded: WhisperModelCatalog.isDownloaded($0.name))
        }
    }

    func download(_ name: String) {
        guard progress[name] == nil else { return }
        progress[name] = 0
        errorMessage = nil
        Task {
            do {
                try await transcriber.download(variant: name) { fraction in
                    Task { @MainActor [weak self] in
                        self?.progress[name] = fraction
                    }
                }
            } catch {
                errorMessage = "Download failed: \(error.localizedDescription)"
            }
            progress[name] = nil
            refresh()
        }
    }

    func select(_ name: String) {
        SettingsStore.shared.set(.selectedWhisperModel, to: name)
        selected = name
    }
}

struct ModelsSettingsSection: View {
    @ObservedObject var model: ModelsModel

    var body: some View {
        Section("Transcription model") {
            ForEach(model.rows) { row in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.variant.displayName)
                        Text(row.variant.approximateSize)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let fraction = model.progress[row.id] {
                        ProgressView(value: fraction)
                            .frame(width: 90)
                        Text("\(Int(fraction * 100))%")
                            .font(.caption.monospacedDigit())
                            .frame(width: 36, alignment: .trailing)
                    } else if row.downloaded {
                        if model.selected == row.id {
                            Label("Active", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                                .labelStyle(.titleAndIcon)
                        } else {
                            Button("Use") { model.select(row.id) }
                        }
                    } else {
                        Button("Download") { model.download(row.id) }
                    }
                }
            }
            if let errorMessage = model.errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .font(.caption)
            }
            Text("Models run fully on-device. The active model loads on first use after launch.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        Section("Meeting engine") {
            ParakeetRow()
        }
    }
}

/// Download row for the meeting-mode ASR (Parakeet TDT v3 via FluidAudio).
/// Meetings automatically use it for the full-quality pass once downloaded;
/// dictation stays on the Whisper model above.
private struct ParakeetRow: View {
    @State private var downloaded = ParakeetTranscriber.isDownloaded
    @State private var progress: Double?
    @State private var errorMessage: String?

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Parakeet v3 — best for meetings")
                Text("~1 GB · conversational speech specialist; meetings use it automatically once downloaded")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if let progress {
                ProgressView(value: progress)
                    .frame(width: 90)
                Text("\(Int(progress * 100))%")
                    .font(.caption.monospacedDigit())
                    .frame(width: 36, alignment: .trailing)
            } else if downloaded {
                Label("Active for meetings", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .labelStyle(.titleAndIcon)
            } else {
                Button("Download") { download() }
            }
        }
        if let errorMessage {
            Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .font(.caption)
        }
    }

    private func download() {
        guard progress == nil else { return }
        progress = 0
        errorMessage = nil
        Task {
            do {
                try await ParakeetTranscriber.download { fraction in
                    Task { @MainActor in progress = fraction }
                }
            } catch {
                errorMessage = "Download failed: \(error.localizedDescription)"
            }
            progress = nil
            downloaded = ParakeetTranscriber.isDownloaded
        }
    }
}
