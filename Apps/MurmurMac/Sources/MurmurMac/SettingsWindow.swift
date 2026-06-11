import AppKit
import CaptureKit
import ClipKit
import KeyboardShortcuts
import MurmurCore
import SwiftUI
import TranscribeKit

@MainActor
final class SettingsWindowController {
    private var window: NSWindow?
    private var modelsModel: ModelsModel?

    /// Injected by the app delegate so model downloads share the dictation
    /// pipeline's transcriber.
    var transcriber: WhisperKitTranscriber?
    var clipStore: ClipStore?

    func show() {
        if window == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 520, height: 480),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            window.title = "Murmur Settings"
            window.isReleasedWhenClosed = false
            let models = ModelsModel(transcriber: transcriber ?? WhisperKitTranscriber())
            modelsModel = models
            window.contentView = NSHostingView(
                rootView: SettingsRootView(
                    models: models, dictionary: DictionaryModel(), clipStore: clipStore
                )
            )
            self.window = window
        }
        modelsModel?.refresh()
        window?.showFrontmost()
    }
}

struct SettingsRootView: View {
    @ObservedObject var models: ModelsModel
    @ObservedObject var dictionary: DictionaryModel
    let clipStore: ClipStore?
    @StateObject private var llm = LLMModel()

    var body: some View {
        TabView {
            GeneralSettingsView(models: models, llm: llm)
                .tabItem { Label("General", systemImage: "gearshape") }
            DictionaryEditorView(model: dictionary)
                .tabItem { Label("Dictionary", systemImage: "character.book.closed") }
            ClipboardSettingsView(store: clipStore)
                .tabItem { Label("Clipboard", systemImage: "doc.on.clipboard") }
        }
        .frame(width: 560, height: 600)
    }
}

struct GeneralSettingsView: View {
    @ObservedObject var models: ModelsModel
    @ObservedObject var llm: LLMModel
    @State private var devices: [AudioInputDevice] = []
    @State private var selectedUID: String = SettingsStore.shared.get(.preferredInputDeviceUID)
    @State private var defaultMode: FormattingMode = SettingsStore.shared.get(.modePolicy).defaultMode
    @State private var showFloatingMic: Bool = SettingsStore.shared.get(.showFloatingMic)
    @State private var reduceEcho: Bool = SettingsStore.shared.get(.reduceEcho)

    var body: some View {
        Form {
            Section {
                Picker("Default mode:", selection: $defaultMode) {
                    ForEach(FormattingMode.allCases, id: \.self) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .onChange(of: defaultMode) { _, newValue in
                    var policy = SettingsStore.shared.get(.modePolicy)
                    policy.set(newValue, for: nil)
                    SettingsStore.shared.set(.modePolicy, to: policy)
                }
                Text("Raw inserts the rule-cleaned transcript as-is. Other modes also run on-device AI cleanup. Per-app overrides: menu bar → Mode while that app is active.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section {
                LabeledContent("Hold-to-talk") {
                    Text("Right ⌘ (built-in)")
                        .foregroundStyle(.secondary)
                }
                KeyboardShortcuts.Recorder("Extra shortcut:", name: .holdToDictate)
                Text("Hold either one to dictate; release to insert. Double-click right ⌘ for hands-free; right ⌘ + M to record a meeting.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section {
                Toggle("Show floating mic", isOn: $showFloatingMic)
                    .onChange(of: showFloatingMic) { _, newValue in
                        SettingsStore.shared.set(.showFloatingMic, to: newValue)
                        NotificationCenter.default.post(name: .murmurFloatingMicChanged, object: nil)
                    }
                Text("An always-visible pill at the top of the screen — click it to start or stop dictating.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section {
                Picker("Microphone:", selection: $selectedUID) {
                    Text("System default").tag("")
                    ForEach(devices) { device in
                        Text(device.name).tag(device.uid)
                    }
                }
                .onChange(of: selectedUID) { _, newValue in
                    SettingsStore.shared.set(.preferredInputDeviceUID, to: newValue)
                }
                Toggle("Reduce echo & background audio", isOn: $reduceEcho)
                    .onChange(of: reduceEcho) { _, newValue in
                        SettingsStore.shared.set(.reduceEcho, to: newValue)
                    }
                Text("Uses macOS voice processing to cancel sound from your speakers (music, calls, video) so it doesn't bleed into what you dictate. Turn off if your voice sounds over-processed. Applies to your next dictation.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            ModelsSettingsSection(model: models)
            LLMSettingsSection(model: llm)
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .onAppear {
            devices = AudioDeviceManager.inputDevices()
        }
    }
}
