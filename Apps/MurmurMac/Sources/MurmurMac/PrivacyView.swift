import AppKit
import Foundation
import SwiftUI

/// Gathers the verifiable facts behind Murmur's privacy claims: where each
/// kind of data physically lives, so the user can inspect it themselves.
@MainActor
final class PrivacyModel: ObservableObject {
    struct Location: Identifiable {
        let id = UUID()
        let label: String
        let url: URL
        let path: String
        let exists: Bool
        let detail: String
    }

    @Published var locations: [Location] = []

    private var appSupport: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Murmur", isDirectory: true)
    }

    func refresh() {
        let fm = FileManager.default
        let models = appSupport.appendingPathComponent("Models", isDirectory: true)
        let clips = appSupport.appendingPathComponent("clips.sqlite")
        let dictionary = appSupport.appendingPathComponent("dictionary.json")
        let meetings = appSupport.appendingPathComponent("Meetings", isDirectory: true)

        func loc(_ label: String, _ url: URL, _ detail: String) -> Location {
            Location(
                label: label,
                url: url,
                path: url.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"),
                exists: fm.fileExists(atPath: url.path),
                detail: detail
            )
        }

        locations = [
            loc("Speech & AI models", models, "Whisper + the optional local LLM — plain files, loaded from disk, never a server."),
            loc("Transcript & clipboard history", clips, "A local SQLite database on this Mac."),
            loc("Personal dictionary", dictionary, "Your word replacements, stored as local JSON."),
            loc("Meeting notes", meetings, "Each meeting summary saved as a local file."),
        ]
    }
}

struct PrivacyView: View {
    @StateObject private var model = PrivacyModel()

    private let guarantees: [(icon: String, title: String, detail: String)] = [
        ("waveform", "Speech → text on-device", "WhisperKit / Apple Speech run locally."),
        ("sparkles", "AI cleanup on-device", "Apple Intelligence or a local Qwen model."),
        ("internaldrive", "Stored on your Mac", "History and notes live in local files."),
        ("person.crop.circle.badge.xmark", "No account, ever", "No sign-in, no API keys, no profile."),
        ("antenna.radiowaves.left.and.right.slash", "No telemetry", "Murmur sends no analytics or usage data."),
        ("airplane", "Works fully offline", "After models download, pull the plug — it still works."),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                PageHeader(icon: "lock.shield.fill", title: "Privacy", subtitle: "The receipts, not the promises.")

                statement
                guaranteesCard
                exception
                verify
            }
            .padding(24)
            .frame(maxWidth: 820, alignment: .leading)
        }
        .navigationTitle("Privacy")
        .onAppear { model.refresh() }
    }

    /// The claim as a typographic statement, not a marketing banner.
    private var statement: some View {
        VStack(alignment: .leading, spacing: 8) {
            (Text("Nothing you say ")
                + Text("leaves this Mac").foregroundStyle(MurmurTheme.accent)
                + Text("."))
                .font(.system(size: 30, weight: .bold, design: .rounded))
            Text("Transcription, cleanup, and meeting notes all run on your own machine. No cloud, no accounts, no API keys.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 4)
    }

    private var guaranteesCard: some View {
        MurmurCard {
            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: 22), GridItem(.flexible())],
                alignment: .leading, spacing: 18
            ) {
                ForEach(guarantees, id: \.title) { g in
                    HStack(alignment: .top, spacing: 11) {
                        Image(systemName: g.icon)
                            .font(.callout)
                            .foregroundStyle(MurmurTheme.accent)
                            .frame(width: 22, alignment: .center)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(g.title).font(.callout.weight(.semibold))
                            Text(g.detail).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                }
            }
        }
    }

    private var exception: some View {
        MurmurCard(padding: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Label("The one and only network use", systemImage: "arrow.down.circle")
                    .font(.headline)
                Text("Downloading the speech and AI models — which you trigger yourself in Settings, once. The models come from Hugging Face. After that, Murmur never needs the network again, and nothing you say or type is ever uploaded.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var verify: some View {
        MurmurCard(padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                Label("Verify it yourself", systemImage: "checkmark.seal")
                    .font(.headline)
                Text("Don't take our word for it. Everything Murmur uses is a local file — click one to see it in Finder:")
                    .font(.callout)
                    .foregroundStyle(.secondary)

                ForEach(model.locations) { loc in
                    LocationRow(location: loc)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("Want proof there's no traffic? Watch it live while you dictate:")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("nettop -p $(pgrep Murmur)")
                        .font(.caption.monospaced())
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(.primary.opacity(0.06))
                        )
                }
                .padding(.top, 4)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// One verifiable file location: click to reveal it in Finder.
private struct LocationRow: View {
    let location: PrivacyModel.Location
    @State private var hovering = false

    var body: some View {
        Button {
            guard location.exists else { return }
            NSWorkspace.shared.activateFileViewerSelecting([location.url])
        } label: {
            HStack(spacing: 10) {
                Image(systemName: location.exists ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(location.exists ? AnyShapeStyle(MurmurTheme.accent) : AnyShapeStyle(.secondary))
                VStack(alignment: .leading, spacing: 1) {
                    Text(location.label).font(.callout.weight(.medium))
                    Text(location.path).font(.caption.monospaced()).foregroundStyle(.secondary)
                    Text(location.detail).font(.caption2).foregroundStyle(.secondary)
                }
                Spacer()
                if hovering, location.exists {
                    Text("Reveal in Finder")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Image(systemName: "arrow.up.forward.square")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(8)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(.primary.opacity(hovering && location.exists ? 0.05 : 0))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeInOut(duration: 0.12), value: hovering)
    }
}
