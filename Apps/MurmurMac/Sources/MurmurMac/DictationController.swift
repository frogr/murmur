import AppKit
import CaptureKit
import InsertKit
import MurmurCore
import RefineKit
import TranscribeKit

extension SettingKey where Value == String {
    static let preferredInputDeviceUID = SettingKey<String>("preferredInputDeviceUID", default: "")
}

/// Glue between hotkey, capture, HUD, transcription, and (from M4 on)
/// insertion.
@MainActor
final class DictationController {
    private let hotkey = HotkeyManager()
    private let capture = AudioCapture()
    private let hud = HUDController()
    private let inserter = TextInserter()
    private let dictionaryStore = PersonalDictionaryStore()
    let transcriber: WhisperKitTranscriber
    private let log = Log.logger(category: "Dictation")

    /// UI hooks owned by the app (status icon, error surfaces).
    var onStateChange: ((RecordingState) -> Void)?
    var onPermissionProblem: (() -> Void)?
    var onError: ((String) -> Void)?
    var onTranscript: ((String) -> Void)?

    private(set) var state: RecordingState = .idle {
        didSet { onStateChange?(state) }
    }

    init(transcriber: WhisperKitTranscriber = WhisperKitTranscriber()) {
        self.transcriber = transcriber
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

        // Pre-warm the model off the latency-critical path.
        Task.detached(priority: .utility) { [transcriber] in
            try? await transcriber.prepare()
        }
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
        // Warm the model while the user is still speaking.
        Task.detached(priority: .userInitiated) { [transcriber] in
            try? await transcriber.prepare()
        }
    }

    private func endDictation() {
        guard state == .recording else { return }
        let recording = capture.stop()
        state = .transcribing
        hud.showTranscribing()

        Task { [weak self] in
            await self?.finish(recording: recording)
        }
    }

    private func finish(recording: AudioCapture.Recording) async {
        defer {
            hud.hide()
            state = .idle
        }
        do {
            let started = Date()
            let result = try await transcriber.transcribe(
                samples: recording.samples, sampleRate: recording.sampleRate
            )
            let elapsed = Date().timeIntervalSince(started)
            log.info("transcribed \(recording.duration, format: .fixed(precision: 1), privacy: .public)s of audio in \(elapsed, format: .fixed(precision: 2), privacy: .public)s")
            guard !result.text.isEmpty else { return }
            // Rules normalize first; the user's dictionary has the last word.
            let chain = RefinerChain([
                RuleRefiner(),
                DictionaryRefiner(entries: dictionaryStore.load())
            ])
            let refined = await chain.refine(result.text)
            guard !refined.isEmpty else { return }
            onTranscript?(refined)
            try await inserter.insert(refined)
        } catch TextInserter.InsertError.notTrusted {
            onPermissionProblem?()
        } catch TranscriberError.audioTooShort {
            // A tap of the hotkey; nothing to do.
        } catch TranscriberError.modelNotDownloaded {
            onError?("No transcription model downloaded yet. Open Settings → Transcription model and download one.")
        } catch {
            log.error("transcription failed: \(error, privacy: .public)")
            onError?("Transcription failed: \(error.localizedDescription)")
        }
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
