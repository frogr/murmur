import LlamaEngine
import MurmurCore
import RefineKit
import SwiftUI

/// Status + download state for the LLM refinement engines.
@MainActor
final class LLMModel: ObservableObject {
    @Published var foundationModelsAvailable = false
    @Published var qwenDownloaded = LlamaModelStore.isDownloaded()
    @Published var progress: Double?
    @Published var errorMessage: String?

    private var downloader: LlamaModelDownloader?

    func refresh() {
        qwenDownloaded = LlamaModelStore.isDownloaded()
        Task { [weak self] in
            let available = await FoundationModelsEngine().isAvailable
            self?.foundationModelsAvailable = available
        }
    }

    func downloadQwen() {
        guard progress == nil else { return }
        progress = 0
        errorMessage = nil
        let downloader = LlamaModelDownloader()
        self.downloader = downloader
        downloader.download(
            progress: { fraction in
                Task { @MainActor [weak self] in self?.progress = fraction }
            },
            completion: { result in
                Task { @MainActor [weak self] in
                    self?.progress = nil
                    self?.downloader = nil
                    if case .failure(let error) = result {
                        self?.errorMessage = "Download failed: \(error.localizedDescription)"
                    }
                    self?.qwenDownloaded = LlamaModelStore.isDownloaded()
                }
            }
        )
    }

    func deleteQwen() {
        try? LlamaModelStore.delete()
        refresh()
    }
}

struct LLMSettingsSection: View {
    @ObservedObject var model: LLMModel

    var body: some View {
        Section("AI cleanup (on-device)") {
            LabeledContent("Apple Intelligence") {
                if model.foundationModelsAvailable {
                    Label("Available", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                } else if FoundationModelsEngine.isCompiledIn {
                    Text("Unavailable on this Mac")
                        .foregroundStyle(.secondary)
                } else {
                    Text("Needs a build with the macOS 26 SDK")
                        .foregroundStyle(.secondary)
                }
            }

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(LlamaModelStore.modelDisplayName)
                    Text("Fallback engine · \(LlamaModelStore.approximateSize)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let fraction = model.progress {
                    ProgressView(value: fraction)
                        .frame(width: 90)
                    Text("\(Int(fraction * 100))%")
                        .font(.caption.monospacedDigit())
                        .frame(width: 36, alignment: .trailing)
                } else if model.qwenDownloaded {
                    Label("Ready", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Button("Delete") { model.deleteQwen() }
                } else {
                    Button("Download") { model.downloadQwen() }
                }
            }

            if let errorMessage = model.errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .font(.caption)
            }

            Text("Cleans fillers and false starts and applies the formatting mode. Dictation always inserts the fast rule-based text first; AI output upgrades it only if it's ready in time.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .onAppear { model.refresh() }
    }
}
