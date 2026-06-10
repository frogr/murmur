import AppKit
import ApplicationServices

/// Accessibility (AXIsProcessTrusted) management. Needed both for posting
/// the synthetic ⌘V (CGEvent) and for the app's global hotkey monitor.
public enum AccessibilityPermission {
    public static var isTrusted: Bool {
        AXIsProcessTrusted()
    }

    /// Shows the system "wants to control this computer" prompt once.
    public static func prompt() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
        AXIsProcessTrustedWithOptions(options as CFDictionary)
    }

    public static func openSystemSettings() {
        let url = URL(string:
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        NSWorkspace.shared.open(url)
    }
}
