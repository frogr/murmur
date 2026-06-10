import AppKit
import CaptureKit
import MurmurCore

extension SettingKey where Value == String {
    static let preferredInputDeviceUID = SettingKey<String>("preferredInputDeviceUID", default: "")
}

/// Glue between hotkey, capture, HUD, and (from M3 on) transcription.
@MainActor
final class DictationController {
    private let hotkey = HotkeyManager()
    private let capture = AudioCapture()
    private let hud = HUDController()
    private let log = Log.logger(category: "Dictation")

    /// UI hooks owned by the app (status icon, error surfaces).
    var onStateChange: ((RecordingState) -> Void)?
    var onPermissionProblem: (() -> Void)?

    private(set) var state: RecordingState = .idle {
        didSet { onStateChange?(state) }
    }

    func start() {
        capture.levelHandler = { [weak self] level in
            DispatchQueue.main.async {
                self?.hud.push(level: level)
            }
        }
        hotkey.onHoldBegan = { [weak self] in self?.beginDictation() }
        hotkey.onHoldEnded = { [weak self] in self?.endDictation() }
        hotkey.start()
    }

    private func beginDictation() {
        guard state == .idle else { return }
        guard case .granted = MicrophonePermission.status else {
            onPermissionProblem?()
            return
        }
        applyPreferredDevice()
        do {
            try capture.start()
        } catch {
            log.error("capture failed to start: \(error, privacy: .public)")
            onPermissionProblem?()
            return
        }
        state = .recording
        hud.show()
    }

    private func endDictation() {
        guard state == .recording else { return }
        let recording = capture.stop()
        state = .idle
        hud.hide()
        // M3 wires this into TranscribeKit; for now just log what we captured.
        log.info("captured \(recording.duration, format: .fixed(precision: 2), privacy: .public)s of audio")
    }

    private func applyPreferredDevice() {
        let uid = SettingsStore.shared.get(.preferredInputDeviceUID)
        guard !uid.isEmpty,
              let device = AudioDeviceManager.inputDevices().first(where: { $0.uid == uid })
        else {
            capture.preferredDeviceID = nil
            return
        }
        capture.preferredDeviceID = device.id
    }
}
