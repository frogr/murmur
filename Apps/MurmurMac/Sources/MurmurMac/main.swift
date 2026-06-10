import AppKit

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
// Menu bar utility: no Dock icon, no app switcher entry (matches LSUIElement).
app.setActivationPolicy(.accessory)
app.run()
