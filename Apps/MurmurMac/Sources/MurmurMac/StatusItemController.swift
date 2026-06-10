import AppKit
import MurmurCore

/// Owns the menu bar item: icon reflects the dictation state, menu exposes
/// app-level actions.
@MainActor
final class StatusItemController: NSObject {
    private let statusItem: NSStatusItem
    private let stateMenuItem = NSMenuItem(title: "Idle", action: nil, keyEquivalent: "")
    private let log = Log.logger(category: "StatusItem")

    var onShowPermissions: (() -> Void)?
    var onShowSettings: (() -> Void)?

    private(set) var state: RecordingState = .idle {
        didSet { applyState() }
    }

    override init() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()
        statusItem.menu = buildMenu()
        applyState()
    }

    func setState(_ newState: RecordingState) {
        state = newState
    }

    private func applyState() {
        let (symbol, description, label): (String, String, String) = switch state {
        case .idle: ("waveform", "Murmur idle", "Idle")
        case .recording: ("waveform.badge.mic", "Murmur recording", "Recording…")
        case .transcribing: ("waveform.badge.magnifyingglass", "Murmur transcribing", "Transcribing…")
        }
        if let button = statusItem.button {
            let image = NSImage(systemSymbolName: symbol, accessibilityDescription: description)
            image?.isTemplate = true
            button.image = image
            button.toolTip = description
        }
        stateMenuItem.title = label
        log.debug("state -> \(label, privacy: .public)")
    }

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()
        stateMenuItem.isEnabled = false
        menu.addItem(stateMenuItem)

        let hint = NSMenuItem(title: "Hold right ⌘ to dictate", action: nil, keyEquivalent: "")
        hint.isEnabled = false
        menu.addItem(hint)

        menu.addItem(.separator())

        let settings = NSMenuItem(
            title: "Settings…", action: #selector(showSettings), keyEquivalent: ","
        )
        settings.target = self
        menu.addItem(settings)

        let permissions = NSMenuItem(
            title: "Permissions…", action: #selector(showPermissions), keyEquivalent: ""
        )
        permissions.target = self
        menu.addItem(permissions)

        menu.addItem(.separator())
        let quit = NSMenuItem(
            title: "Quit Murmur",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        menu.addItem(quit)
        return menu
    }

    @objc private func showSettings() {
        onShowSettings?()
    }

    @objc private func showPermissions() {
        onShowPermissions?()
    }
}
