import AppKit
import MurmurCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItemController: StatusItemController!
    private var dictation: DictationController!
    private let permissions = PermissionsWindowController()
    private let settings = SettingsWindowController()
    private let clipboard = ClipboardController()

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItemController = StatusItemController()
        statusItemController.onShowPermissions = { [weak self] in self?.permissions.show() }
        statusItemController.onShowSettings = { [weak self] in self?.settings.show() }
        statusItemController.onSelectMode = { [weak self] mode in
            // Remember per frontmost bundle ID (status-item clicks don't
            // steal frontmost from the user's app).
            let bundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
            var policy = SettingsStore.shared.get(.modePolicy)
            policy.set(mode, for: bundleID)
            SettingsStore.shared.set(.modePolicy, to: policy)
            self?.dictation.prewarmLLMIfNeeded()
        }

        dictation = DictationController()
        settings.transcriber = dictation.transcriber
        dictation.onStateChange = { [weak self] state in
            self?.statusItemController.setState(state)
        }
        dictation.onPermissionProblem = { [weak self] in
            self?.permissions.show()
        }
        dictation.onError = { message in
            let alert = NSAlert()
            alert.messageText = "Murmur"
            alert.informativeText = message
            alert.alertStyle = .warning
            NSApp.activate()
            alert.runModal()
        }
        dictation.start()
        clipboard.start()

        if permissions.needsOnboarding {
            permissions.show()
        }
    }
}
