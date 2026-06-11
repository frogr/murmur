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
        .background(MurmurBackground())
    }
}

struct GeneralSettingsView: View {
    @ObservedObject var models: ModelsModel
    @ObservedObject var llm: LLMModel
    @State private var devices: [AudioInputDevice] = []
    @State private var selectedUID: String = SettingsStore.shared.get(.preferredInputDeviceUID)
    @State private var defaultMode: FormattingMode = SettingsStore.shared.get(.modePolicy).defaultMode
    @State private var showFloatingMic: Bool = SettingsStore.shared.get(.showFloatingMic)
    @State private var cancelBleed: Bool = SettingsStore.shared.get(.cancelSpeakerBleed)
    @State private var autoStop: Bool = SettingsStore.shared.get(.handsFreeAutoStop)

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
                Toggle("Auto-stop hands-free after a pause", isOn: $autoStop)
                    .onChange(of: autoStop) { _, newValue in
                        SettingsStore.shared.set(.handsFreeAutoStop, to: newValue)
                    }
                Text("In hands-free mode, finish automatically a couple of seconds after you stop talking — no need to press the key again. Push-to-talk always stops on release.")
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
                Toggle("Cancel speaker audio (echo)", isOn: $cancelBleed)
                    .onChange(of: cancelBleed) { _, newValue in
                        SettingsStore.shared.set(.cancelSpeakerBleed, to: newValue)
                        if newValue {
                            Task { await ScreenRecordingPermission.registerAndRequest() }
                        }
                    }
                Text("Stops music, calls, or video playing on your speakers from bleeding into dictation — it's read only as a cancellation reference (never stored) and subtracted after you release. Doesn't lower the volume of anything. Needs Screen Recording permission.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if cancelBleed && !ScreenRecordingPermission.isGranted {
                    Button("Grant Screen Recording…") {
                        Task {
                            // Forces Murmur to appear in the Screen Recording
                            // list and prompts, then opens the settings pane.
                            await ScreenRecordingPermission.registerAndRequest()
                            ScreenRecordingPermission.openSystemSettings()
                        }
                    }
                }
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
