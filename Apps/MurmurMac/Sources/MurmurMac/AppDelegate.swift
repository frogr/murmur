import AppKit
import KeyboardShortcuts
import MurmurCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItemController: StatusItemController!
    private var dictation: DictationController!
    private var clipboardPanel: ClipboardPanelController!
    private let permissions = PermissionsWindowController()
    private let settings = SettingsWindowController()
    private let mainWindow = MainWindowController()
    private let clipboard = ClipboardController()
    private let meetingStore = MeetingStore()
    private var meetingRecorder: MeetingRecorder!

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItemController = StatusItemController()
        // Granting Accessibility makes a global event monitor that was
        // installed before trust start receiving events only after a
        // reinstall — rearm so right-⌘ works without a relaunch.
        permissions.onAccessibilityGranted = { [weak self] in
            self?.dictation.rearmHotkeys()
        }
        statusItemController.onShowPermissions = { [weak self] in self?.permissions.show() }
        statusItemController.onShowSettings = { [weak self] in self?.settings.show() }
        statusItemController.onShowMain = { [weak self] in self?.mainWindow.show() }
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
        settings.clipStore = clipboard.store
        meetingRecorder = MeetingRecorder(
            transcriber: dictation.transcriber,
            engineProvider: { [weak self] in await self?.dictation.bestLLMEngine() },
            store: meetingStore
        )
        mainWindow.transcriber = dictation.transcriber
        mainWindow.clipStore = clipboard.store
        mainWindow.meetingStore = meetingStore
        mainWindow.meetingRecorder = meetingRecorder
        // Right ⌘ + M toggles meeting recording (and surfaces the window).
        dictation.onToggleMeeting = { [weak self] in self?.toggleMeeting() }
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
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
        dictation.onTranscript = { [weak self] text in
            // M11: transcripts land in clipboard history (toggleable in
            // Settings → Clipboard); the live insertion itself is marked
            // transient so the monitor never double-captures it.
            self?.clipboard.saveTranscript(text)
        }
        dictation.start()
        clipboard.start()

        clipboardPanel = ClipboardPanelController(store: clipboard.store)
        clipboardPanel.onPermissionProblem = { [weak self] in self?.permissions.show() }
        statusItemController.onShowClipboard = { [weak self] in self?.clipboardPanel.show() }
        KeyboardShortcuts.onKeyDown(for: .clipboardPanel) { [weak self] in
            self?.clipboardPanel.toggle()
        }

        if permissions.needsOnboarding {
            // After the user grants everything, drop them into the app.
            permissions.onCompleted = { [weak self] in self?.mainWindow.show() }
            permissions.show()
        } else {
            mainWindow.show()
        }
    }

    /// Right ⌘ + M — toggles meeting recording and opens the window on the
    /// Meetings tab so the live transcript is visible.
    private func toggleMeeting() {
        if meetingRecorder.isRecording {
            meetingRecorder.stop()
        } else {
            meetingRecorder.start()
        }
        mainWindow.show(section: .meetings)
    }
}
