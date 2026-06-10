import AppKit

// Top-level code runs on the main thread; assumeIsolated bridges into the
// main-actor-isolated AppKit setup.
MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    // Menu bar utility: no Dock icon, no app switcher entry (matches LSUIElement).
    app.setActivationPolicy(.accessory)
    app.run()
}
