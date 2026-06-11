import ClipKit
import KeyboardShortcuts
import MurmurCore
import SwiftUI

struct ClipboardSettingsView: View {
    @State private var captureEnabled = SettingsStore.shared.get(.clipCaptureEnabled)
    @State private var saveTranscripts = SettingsStore.shared.get(.saveTranscriptsToHistory)
    @State private var maxItems = SettingsStore.shared.get(.clipRetentionMaxItems)
    @State private var maxDays = SettingsStore.shared.get(.clipRetentionMaxDays)

    let store: ClipStore?

    var body: some View {
        Form {
            Section {
                KeyboardShortcuts.Recorder("Open panel:", name: .clipboardPanel)
                Toggle("Capture clipboard history", isOn: $captureEnabled)
                    .onChange(of: captureEnabled) { _, newValue in
                        SettingsStore.shared.set(.clipCaptureEnabled, to: newValue)
                    }
                Toggle("Save dictation transcripts to history", isOn: $saveTranscripts)
                    .onChange(of: saveTranscripts) { _, newValue in
                        SettingsStore.shared.set(.saveTranscriptsToHistory, to: newValue)
                    }
                Text("Passwords are never captured: anything marked concealed or transient by the source app is skipped.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Retention (pinned items always kept)") {
                Picker("Keep at most:", selection: $maxItems) {
                    ForEach([100, 250, 500, 1000, 2000], id: \.self) { count in
                        Text("\(count) items").tag(count)
                    }
                }
                .onChange(of: maxItems) { _, newValue in
                    SettingsStore.shared.set(.clipRetentionMaxItems, to: newValue)
                }
                Picker("Delete after:", selection: $maxDays) {
                    ForEach([7, 14, 30, 90, 365], id: \.self) { days in
                        Text("\(days) days").tag(days)
                    }
                }
                .onChange(of: maxDays) { _, newValue in
                    SettingsStore.shared.set(.clipRetentionMaxDays, to: newValue)
                }
                Button("Clear history (keep pinned)…", role: .destructive) {
                    try? store?.deleteAll(keepPinned: true)
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }
}
