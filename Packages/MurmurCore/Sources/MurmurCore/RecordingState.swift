/// Lifecycle of a dictation session, shared between UI (menu bar icon, HUD)
/// and the capture/transcription pipeline.
public enum RecordingState: Equatable, Sendable {
    /// Waiting for the user to press the hotkey.
    case idle
    /// Hotkey held, audio is being captured.
    case recording
    /// Hotkey released, ASR is running.
    case transcribing
}
