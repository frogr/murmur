import AppKit
import CaptureKit
import InsertKit
import MurmurCore
import SwiftUI

/// Live permission state, polled so grants made in System Settings are
/// detected without relaunching. Fires edge callbacks when a permission
/// flips to granted so the app can react immediately (rearm hotkeys,
/// dismiss the window) instead of waiting for a relaunch.
@MainActor
final class PermissionsModel: ObservableObject {
    @Published var microphone: MicrophonePermission.Status = MicrophonePermission.status
    @Published var accessibility: Bool = AccessibilityPermission.isTrusted

    /// Fired the moment Accessibility transitions untrusted → trusted.
    var onAccessibilityGranted: (() -> Void)?
    /// Fired the moment the last missing permission is granted.
    var onAllGranted: (() -> Void)?

    private var timer: Timer?
    /// Pure, unit-tested edge detection (see PermissionGate in MurmurCore).
    private var gate = PermissionGate()

    var allGranted: Bool {
        if case .granted = microphone, accessibility { return true }
        return false
    }

    func startPolling() {
        refresh()
        guard timer == nil else { return }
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

        let micGranted = { if case .granted = microphone { return true } else { return false } }()
        let transitions = gate.update(
            microphoneGranted: micGranted, accessibilityTrusted: accessibility
        )
        if transitions.accessibilityJustGranted { onAccessibilityGranted?() }
        if transitions.becameAllGranted { onAllGranted?() }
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
    private var dismissTask: Task<Void, Never>?

    /// Called once when Accessibility is granted, so the app can rearm the
    /// global hotkey monitors (monitors installed before trust never fire).
    var onAccessibilityGranted: (() -> Void)? {
        get { model.onAccessibilityGranted }
        set { model.onAccessibilityGranted = newValue }
    }

    override init() {
        super.init()
        // Once everything is granted, briefly show the confirmation, then
        // dismiss the window on its own — no manual close, no relaunch.
        model.onAllGranted = { [weak self] in
            self?.scheduleAutoDismiss()
        }
    }

    var needsOnboarding: Bool {
        !model.allGranted
    }

    func show() {
        dismissTask?.cancel()
        dismissTask = nil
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
        window?.showFrontmost()
    }

    private func scheduleAutoDismiss() {
        dismissTask?.cancel()
        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled else { return }
            self?.model.stopPolling()
            self?.window?.close()
        }
    }

    func windowWillClose(_ notification: Notification) {
        dismissTask?.cancel()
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
            } else if !model.accessibility {
                Text("Toggled Murmur on but still \"Not granted\"? Remove Murmur from the list (select it, click −), then add it again. To make the grant survive rebuilds, run `make setup-signing` once.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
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
