import AppKit
import MurmurCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItemController: StatusItemController!
    private var dictation: DictationController!
    private let permissions = PermissionsWindowController()
    private let settings = SettingsWindowController()

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItemController = StatusItemController()
        statusItemController.onShowPermissions = { [weak self] in self?.permissions.show() }
        statusItemController.onShowSettings = { [weak self] in self?.settings.show() }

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
        dictation.onTranscript = { text in
            // Temporary destination until InsertKit lands in M4.
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(text, forType: .string)
        }
        dictation.start()

        if permissions.needsOnboarding {
            permissions.show()
        }
    }
}
