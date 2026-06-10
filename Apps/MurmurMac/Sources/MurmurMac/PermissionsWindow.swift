import AppKit
import ApplicationServices
import CaptureKit
import SwiftUI

/// Accessibility trust, app-side for now (full management moves to InsertKit
/// with milestone 4 — needed there for CGEvent posting; needed here already
/// for the global hotkey monitor).
enum AccessibilityPermission {
    static var isTrusted: Bool {
        AXIsProcessTrusted()
    }

    static func prompt() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
        AXIsProcessTrustedWithOptions(options as CFDictionary)
    }

    static func openSystemSettings() {
        let url = URL(string:
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        NSWorkspace.shared.open(url)
    }
}

/// Live permission state, polled so grants made in System Settings are
/// detected without relaunching.
@MainActor
final class PermissionsModel: ObservableObject {
    @Published var microphone: MicrophonePermission.Status = MicrophonePermission.status
    @Published var accessibility: Bool = AccessibilityPermission.isTrusted

    private var timer: Timer?

    var allGranted: Bool {
        if case .granted = microphone, accessibility { return true }
        return false
    }

    func startPolling() {
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    func stopPolling() {
        timer?.invalidate()
        timer = nil
    }

    func refresh() {
        microphone = MicrophonePermission.status
        accessibility = AccessibilityPermission.isTrusted
    }

    func requestMicrophone() {
        MicrophonePermission.request { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }
}

@MainActor
final class PermissionsWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let model = PermissionsModel()

    var needsOnboarding: Bool {
        !model.allGranted
    }

    func show() {
        model.refresh()
        if window == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 460, height: 300),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            window.title = "Welcome to Murmur"
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: PermissionsView(model: model))
            window.delegate = self
            self.window = window
        }
        model.startPolling()
        window?.center()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func windowWillClose(_ notification: Notification) {
        model.stopPolling()
    }
}

struct PermissionsView: View {
    @ObservedObject var model: PermissionsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Murmur needs two permissions")
                .font(.title2.bold())
            Text("Hold **right ⌘** anywhere, speak, release — your words appear at the cursor.")
                .foregroundStyle(.secondary)

            PermissionRow(
                icon: "mic.fill",
                title: "Microphone",
                detail: "Records your voice while the hotkey is held.",
                status: microphoneStatusText,
                granted: isMicGranted
            ) {
                if case .undetermined = model.microphone {
                    model.requestMicrophone()
                } else {
                    NSWorkspace.shared.open(URL(string:
                        "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
                }
            }

            PermissionRow(
                icon: "accessibility",
                title: "Accessibility",
                detail: "Lets Murmur see the hotkey in any app and type text at your cursor.",
                status: model.accessibility ? "Granted" : "Not granted",
                granted: model.accessibility
            ) {
                AccessibilityPermission.prompt()
                AccessibilityPermission.openSystemSettings()
            }

            if model.allGranted {
                Label("All set — hold right ⌘ and start talking.", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .font(.callout)
            }
        }
        .padding(24)
        .frame(width: 460)
    }

    private var isMicGranted: Bool {
        if case .granted = model.microphone { return true }
        return false
    }

    private var microphoneStatusText: String {
        switch model.microphone {
        case .undetermined: "Not requested"
        case .granted: "Granted"
        case .denied: "Denied — enable in System Settings"
        case .restricted: "Restricted by policy"
        }
    }
}

private struct PermissionRow: View {
    let icon: String
    let title: String
    let detail: String
    let status: String
    let granted: Bool
    let action: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.title2)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail).font(.caption).foregroundStyle(.secondary)
                Text(status)
                    .font(.caption.bold())
                    .foregroundStyle(granted ? .green : .orange)
            }
            Spacer()
            if !granted {
                Button(title == "Microphone" ? "Allow" : "Open Settings", action: action)
            } else {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            }
        }
    }
}
