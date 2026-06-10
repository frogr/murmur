import AppKit
import CaptureKit
import KeyboardShortcuts
import MurmurCore
import SwiftUI

@MainActor
final class SettingsWindowController {
    private var window: NSWindow?

    func show() {
        if window == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 480, height: 220),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            window.title = "Murmur Settings"
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: GeneralSettingsView())
            self.window = window
        }
        window?.center()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }
}

struct GeneralSettingsView: View {
    @State private var devices: [AudioInputDevice] = []
    @State private var selectedUID: String = SettingsStore.shared.get(.preferredInputDeviceUID)

    var body: some View {
        Form {
            Section {
                LabeledContent("Hold-to-talk") {
                    Text("Right ⌘ (built-in)")
                        .foregroundStyle(.secondary)
                }
                KeyboardShortcuts.Recorder("Extra shortcut:", name: .holdToDictate)
                Text("Hold either one to dictate; release to insert.")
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
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .onAppear {
            devices = AudioDeviceManager.inputDevices()
        }
    }
}
