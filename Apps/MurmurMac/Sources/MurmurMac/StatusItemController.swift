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
    var onShowClipboard: (() -> Void)?
    var onShowMain: (() -> Void)?
    var onSelectMode: ((FormattingMode) -> Void)?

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

        for line in [
            "Hold right ⌘ to dictate",
            "Double-click right ⌘ to toggle hands-free",
            "Right ⌘ + M to record a meeting",
        ] {
            let hint = NSMenuItem(title: line, action: nil, keyEquivalent: "")
            hint.isEnabled = false
            menu.addItem(hint)
        }

        menu.addItem(.separator())

        let main = NSMenuItem(
            title: "Open Murmur", action: #selector(showMain), keyEquivalent: "o"
        )
        main.target = self
        menu.addItem(main)

        menu.addItem(.separator())

        let modeItem = NSMenuItem(title: "Mode", action: nil, keyEquivalent: "")
        let modeMenu = NSMenu(title: "Mode")
        modeMenu.delegate = self
        modeMenu.identifier = NSUserInterfaceItemIdentifier("modeMenu")
        modeItem.submenu = modeMenu
        menu.addItem(modeItem)

        menu.addItem(.separator())

        let clipboardItem = NSMenuItem(
            title: "Clipboard History…", action: #selector(showClipboard), keyEquivalent: ""
        )
        clipboardItem.target = self
        menu.addItem(clipboardItem)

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

    @objc private func showClipboard() {
        onShowClipboard?()
    }

    @objc private func showMain() {
        onShowMain?()
    }

    @objc private func selectMode(_ sender: NSMenuItem) {
        guard let mode = sender.representedObject as? FormattingMode else { return }
        onSelectMode?(mode)
    }
}

extension StatusItemController: NSMenuDelegate {
    /// Rebuilds the Mode submenu on open so the checkmark reflects the
    /// frontmost app's remembered mode (per-app defaults, PRD M7).
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu.identifier?.rawValue == "modeMenu" else { return }
        menu.removeAllItems()

        let frontmost = NSWorkspace.shared.frontmostApplication
        let bundleID = frontmost?.bundleIdentifier
        let policy = SettingsStore.shared.get(.modePolicy)
        let current = policy.mode(for: bundleID)

        let target = NSMenuItem(
            title: "For \(frontmost?.localizedName ?? "all apps")",
            action: nil, keyEquivalent: ""
        )
        target.isEnabled = false
        menu.addItem(target)

        for mode in FormattingMode.allCases {
            let item = NSMenuItem(
                title: mode.displayName, action: #selector(selectMode(_:)), keyEquivalent: ""
            )
            item.target = self
            item.representedObject = mode
            item.state = mode == current ? .on : .off
            menu.addItem(item)
        }
    }
}
