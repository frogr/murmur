/// Pure state machine for permission onboarding. Tracks microphone +
/// Accessibility grant state and reports the rising-edge transitions the UI
/// reacts to — Accessibility just-granted (rearm hotkeys) and
/// everything-now-granted (dismiss the onboarding window). Kept free of any
/// system API so it can be unit tested.
public struct PermissionGate: Equatable, Sendable {
    public private(set) var microphoneGranted: Bool
    public private(set) var accessibilityTrusted: Bool

    public init(microphoneGranted: Bool = false, accessibilityTrusted: Bool = false) {
        self.microphoneGranted = microphoneGranted
        self.accessibilityTrusted = accessibilityTrusted
    }

    public var allGranted: Bool {
        microphoneGranted && accessibilityTrusted
    }

    /// What changed as a result of an `update`.
    public struct Transitions: Equatable, Sendable {
        /// Accessibility flipped untrusted → trusted this update.
        public var accessibilityJustGranted: Bool
        /// The last missing permission was granted this update.
        public var becameAllGranted: Bool
    }

    /// Applies new readings and returns the rising-edge transitions. Falling
    /// edges (a permission revoked) produce no transition but update state.
    public mutating func update(
        microphoneGranted newMic: Bool, accessibilityTrusted newAccessibility: Bool
    ) -> Transitions {
        let wasAllGranted = allGranted
        let wasAccessibility = accessibilityTrusted

        microphoneGranted = newMic
        accessibilityTrusted = newAccessibility

        return Transitions(
            accessibilityJustGranted: newAccessibility && !wasAccessibility,
            becameAllGranted: allGranted && !wasAllGranted
        )
    }
}
