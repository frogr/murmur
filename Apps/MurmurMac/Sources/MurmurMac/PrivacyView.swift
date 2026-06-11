import Foundation
import SwiftUI

/// Gathers the verifiable facts behind Murmur's privacy claims: where each
/// kind of data physically lives, so the user can inspect it themselves.
@MainActor
final class PrivacyModel: ObservableObject {
    struct Location: Identifiable {
        let id = UUID()
        let label: String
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
                PageHeader(icon: "lock.shield.fill", title: "Privacy", subtitle: "Your voice and words stay on this Mac.")

                hero

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 240), spacing: 14)], spacing: 14) {
                    ForEach(guarantees, id: \.title) { g in
                        guaranteeCard(g)
                    }
                }

                exception
                verify
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle("Privacy")
        .onAppear { model.refresh() }
    }

    private var hero: some View {
        HStack(spacing: 18) {
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 44, weight: .semibold))
                .foregroundStyle(.white)
            VStack(alignment: .leading, spacing: 4) {
                Text("100% on-device")
                    .font(.system(.title, design: .rounded).weight(.bold))
                    .foregroundStyle(.white)
                Text("No cloud. No accounts. No API keys. Your audio is transcribed and cleaned up entirely on your own machine.")
                    .font(.callout)
                    .foregroundStyle(.white.opacity(0.9))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(22)
        .background(MurmurTheme.brandGradient, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
    }

    private func guaranteeCard(_ g: (icon: String, title: String, detail: String)) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: g.icon)
                .font(.title3)
                .foregroundStyle(MurmurTheme.accent)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(g.title).font(.callout.weight(.semibold))
                Text(g.detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(MurmurTheme.surface))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(MurmurTheme.hairline, lineWidth: 1))
    }

    private var exception: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("The one and only network use", systemImage: "arrow.down.circle")
                .font(.headline)
            Text("Downloading the speech and AI models — which you trigger yourself in Settings, once. The models come from Hugging Face. After that, Murmur never needs the network again, and nothing you say or type is ever uploaded.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(MurmurTheme.surface))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(MurmurTheme.hairline, lineWidth: 1))
    }

    private var verify: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Verify it yourself", systemImage: "checkmark.seal")
                .font(.headline)
            Text("Don't take our word for it. Everything Murmur uses is a local file you can open:")
                .font(.callout)
                .foregroundStyle(.secondary)

            ForEach(model.locations) { loc in
                HStack(spacing: 10) {
                    Image(systemName: loc.exists ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(loc.exists ? .green : .secondary)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(loc.label).font(.callout.weight(.medium))
                        Text(loc.path).font(.caption.monospaced()).foregroundStyle(.secondary)
                        Text(loc.detail).font(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
            }

            Text("Want proof there's no traffic? Run `nettop -p $(pgrep Murmur)` in Terminal, or watch Murmur in Little Snitch — you'll see no connections while you dictate.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.top, 4)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(MurmurTheme.surface))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(MurmurTheme.hairline, lineWidth: 1))
    }
}
