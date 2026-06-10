import AppKit

/// Coordinates activation policy for a menu bar (`.accessory`) app that also
/// shows real windows (Settings, onboarding). Modern macOS will not let a
/// background accessory app raise a window above the active app, so while any
/// managed window is open we become a `.regular` app (Dock icon + able to
/// take focus) and drop back to `.accessory` once the last one closes.
@MainActor
final class WindowPresenter: NSObject, NSWindowDelegate {
    static let shared = WindowPresenter()

    private var managed: Set<ObjectIdentifier> = []
    /// Extra close observers, so a window can keep its own delegate.
    private var observers: [ObjectIdentifier: NSObjectProtocol] = [:]

    /// Presents `window` frontmost, becoming a regular app for the duration.
    func present(_ window: NSWindow) {
        let key = ObjectIdentifier(window)
        if !managed.contains(key) {
            managed.insert(key)
            observers[key] = NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification, object: window, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.windowClosed(window) }
            }
        }

        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        window.center()
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }

    private func windowClosed(_ window: NSWindow) {
        let key = ObjectIdentifier(window)
        if let observer = observers.removeValue(forKey: key) {
            NotificationCenter.default.removeObserver(observer)
        }
        managed.remove(key)
        if managed.isEmpty {
            // Back to menu-bar-only once nothing is on screen.
            NSApp.setActivationPolicy(.accessory)
        }
    }
}

extension NSWindow {
    /// Brings a window to the front from a menu bar app. See WindowPresenter.
    func showFrontmost() {
        WindowPresenter.shared.present(self)
    }
}
