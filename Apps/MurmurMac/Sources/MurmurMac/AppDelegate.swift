import AppKit
import MurmurCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItemController: StatusItemController!

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItemController = StatusItemController()
    }
}
