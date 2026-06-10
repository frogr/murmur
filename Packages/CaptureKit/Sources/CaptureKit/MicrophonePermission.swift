import AVFoundation

/// Microphone TCC permission, wrapped so UI can render every state
/// (the PRD requires a visible, actionable error for each denied path).
public enum MicrophonePermission {
    public enum Status: Sendable {
        case undetermined
        case granted
        case denied
        case restricted
    }

    public static var status: Status {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .notDetermined: .undetermined
        case .authorized: .granted
        case .denied: .denied
        case .restricted: .restricted
        @unknown default: .denied
        }
    }

    /// Triggers the system prompt when undetermined; completion on main queue.
    public static func request(_ completion: @escaping @Sendable (Bool) -> Void) {
        AVCaptureDevice.requestAccess(for: .audio) { granted in
            DispatchQueue.main.async { completion(granted) }
        }
    }
}
