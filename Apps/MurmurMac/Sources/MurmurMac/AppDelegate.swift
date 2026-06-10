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
        dictation.onStateChange = { [weak self] state in
            self?.statusItemController.setState(state)
        }
        dictation.onPermissionProblem = { [weak self] in
            self?.permissions.show()
        }
        dictation.start()

        if permissions.needsOnboarding {
            permissions.show()
        }
    }
}
