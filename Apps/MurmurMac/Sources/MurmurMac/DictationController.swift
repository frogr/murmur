import AppKit
import CaptureKit
import InsertKit
import LlamaEngine
import MurmurCore
import RefineKit
import TranscribeKit

extension SettingKey where Value == Bool {
    /// Cancel speaker audio (music/calls/video) bleeding into dictation by
    /// using what's playing as a reference and subtracting it offline after
    /// release. Needs Screen Recording permission; the reference is used
    /// transiently and never stored. Doesn't duck any audio.
    static let cancelSpeakerBleed = SettingKey<Bool>("cancelSpeakerBleed", default: true)
    /// In hands-free (toggle) dictation, finish automatically after a short
    /// pause instead of requiring a second key press.
    static let handsFreeAutoStop = SettingKey<Bool>("handsFreeAutoStop", default: true)
}

extension SettingKey where Value == String {
    static let preferredInputDeviceUID = SettingKey<String>("preferredInputDeviceUID", default: "")
    /// Comma-separated bundle IDs of apps recently dictated into (most recent
    /// first), so the Styles page can offer per-app overrides for them.
    static let recentDictationApps = SettingKey<String>("recentDictationApps", default: "")
}

/// Glue between hotkey, capture, HUD, transcription, refinement, and
/// insertion. Owns the PRD's hard latency rule: insertion NEVER waits for
/// the LLM — rule-refined text goes in fast, an LLM upgrade is offered via
/// the HUD only if it lands within budget.
@MainActor
final class DictationController {
    private let hotkey = HotkeyManager()
    private let capture = AudioCapture()
    private let hud = HUDController()
    private let inserter = TextInserter()
    private let dictionaryStore = PersonalDictionaryStore()
    let transcriber: WhisperKitTranscriber

    /// Separate tiny-model pipeline for the live preview, so the authoritative
    /// transcribe (the user's chosen, accurate model) never contends with the
    /// rolling re-transcribes or loses accuracy. Auto-provisioned in the
    /// background; previews simply don't appear until it's ready.
    private let previewTranscriber = WhisperKitTranscriber(variant: "openai_whisper-tiny.en")

    /// Captures what's playing during dictation, used transiently as the echo-
    /// cancellation reference and then discarded. Only runs when the user
    /// enabled speaker-bleed cancellation and granted Screen Recording.
    private let referenceCapture = SystemAudioCapture()
    private var referenceActive = false
    /// The in-flight reference start, so stop paths can await it instead of
    /// racing start/stop on the same SCStream (true = started OK).
    private var referenceStartTask: Task<Bool, Never>?

    private let foundationModels = FoundationModelsEngine()
    private let llama = LlamaEngine()

    /// LLM result must land within this window after key release (PRD: 3s).
    private static let llmBudget: TimeInterval = 3.0

    private let log = Log.logger(category: "Dictation")

    /// UI hooks owned by the app (status icon, error surfaces).
    var onStateChange: ((RecordingState) -> Void)?
    var onPermissionProblem: (() -> Void)?
    var onError: ((String) -> Void)?
    var onTranscript: ((String) -> Void)?
    /// Right ⌘ + M — forwarded to the app to toggle meeting mode.
    var onToggleMeeting: (() -> Void)?

    private var targetBundleID: String?

    /// Rolling live-preview loop while recording (streaming preview).
    private var previewTask: Task<Void, Never>?
    /// Don't re-transcribe until at least this much audio has accumulated.
    private static let streamingMinSeconds: Double = 0.6
    /// Pause between rolling re-transcriptions of the preview window.
    private static let streamingIntervalMS: UInt64 = 450
    /// The preview re-transcribes at most this much trailing audio per pass;
    /// once the window grows past this, the last transcribed tail is frozen
    /// as committed text and the window restarts after it. Smaller window =
    /// faster passes = snappier streaming, at any recording length.
    private static let previewWindowSeconds: Double = 8
    private var committedPreview = ""
    private var previewCursor = 0
    /// The most recent tail transcription and the sample index it covered up
    /// to — committing reuses it instead of re-decoding a long head slice
    /// (which stalled the preview with decoder fallback storms).
    private var lastTailText = ""
    private var lastTailEnd = 0

    /// Fast watcher for voice activity + hands-free auto-stop. Deliberately a
    /// separate loop from the preview: a preview transcribe takes seconds on
    /// long recordings, and sharing a loop made the auto-stop check read a
    /// stale `lastVoiceAt` and end hands-free dictation mid-sentence at ~30s.
    private var monitorTask: Task<Void, Never>?
    private static let monitorIntervalMS: UInt64 = 250

    /// Hands-free (toggle) recording auto-stops after a pause; push-to-talk
    /// stops on key release and ignores these.
    private var isHandsFree = false
    private var recordingStartedAt: Date?
    private var lastVoiceAt: Date?
    /// Finish this long after the last detected voice (hands-free).
    private static let autoStopSilence: TimeInterval = 2.5
    /// If no voice is ever detected, give up after this long (hands-free).
    private static let autoStopNoVoice: TimeInterval = 7

    /// The most recent inserted text, so the notch's Copy / Insert buttons can
    /// act on it.
    private var lastInserted: String = ""

    private(set) var state: RecordingState = .idle {
        didSet { onStateChange?(state) }
    }

    init(transcriber: WhisperKitTranscriber = WhisperKitTranscriber()) {
        self.transcriber = transcriber
    }

    /// Reinstalls the global hotkey monitor after Accessibility is granted,
    /// so right-⌘ works without a relaunch.
    func rearmHotkeys() {
        hotkey.rearm()
    }

    /// Remembers the app just dictated into (most-recent-first, capped) so the
    /// Styles page can list it for a per-app style override.
    private func recordTargetApp() {
        guard let bundleID = targetBundleID, bundleID != Bundle.main.bundleIdentifier
        else { return }
        var list = SettingsStore.shared.get(.recentDictationApps)
            .split(separator: ",").map(String.init)
        list.removeAll { $0 == bundleID }
        list.insert(bundleID, at: 0)
        list = Array(list.prefix(12))
        SettingsStore.shared.set(.recentDictationApps, to: list.joined(separator: ","))
    }

    /// Applies the "Show floating mic" setting to the HUD (live).
    func applyFloatingMic() {
        let on = SettingsStore.shared.get(.showFloatingMic)
        hud.configurePersistent(on) { [weak self] in self?.toggleDictation() }
    }

    /// Double-click right ⌘ — starts hands-free dictation if idle, stops it if
    /// recording (same begin/end path as push-to-talk).
    func toggleDictation() {
        switch state {
        case .idle: beginDictation(handsFree: true)
        case .recording: endDictation()
        case .transcribing: break
        }
    }

    func start() {
        capture.levelHandler = { [weak self] level in
            DispatchQueue.main.async {
                self?.hud.push(level: level)
            }
        }
        hotkey.onHoldBegan = { [weak self] in self?.beginDictation() }
        hotkey.onHoldEnded = { [weak self] in self?.endDictation() }
        hotkey.onToggleDictation = { [weak self] in self?.toggleDictation() }
        hotkey.onToggleMeeting = { [weak self] in self?.onToggleMeeting?() }
        hotkey.start()

        // Notch Stop / Cancel controls.
        hud.setRecordingControls(
            onStop: { [weak self] in self?.toggleDictation() },
            onCancel: { [weak self] in self?.cancelDictation() }
        )

        // The always-visible floating mic pill: click it to start/stop.
        applyFloatingMic()
        NotificationCenter.default.addObserver(
            forName: .murmurFloatingMicChanged, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.applyFloatingMic() }
        }

        // Pre-warm the ASR model off the latency-critical path.
        Task.detached(priority: .utility) { [transcriber] in
            try? await transcriber.prepare()
        }
        // Quietly provision + warm the tiny preview model in the background.
        Task.detached(priority: .utility) { [previewTranscriber] in
            try? await previewTranscriber.ensureDownloaded()
            try? await previewTranscriber.prepare()
        }
        prewarmLLMIfNeeded()
    }

    /// Loads the local LLM in the background when any mode actually uses it
    /// (keeps ~2 GB out of memory for raw-only users).
    func prewarmLLMIfNeeded() {
        let policy = SettingsStore.shared.get(.modePolicy)
        guard policy.defaultMode != .raw || !policy.perApp.isEmpty else { return }
        Task.detached(priority: .utility) { [foundationModels, llama] in
            if await foundationModels.isAvailable { return }
            try? await llama.prepare()
        }
    }

    private func beginDictation(handsFree: Bool = false) {
        guard state == .idle else { return }
        guard case .granted = MicrophonePermission.status else {
            onPermissionProblem?()
            return
        }
        isHandsFree = handsFree
        recordingStartedAt = Date()
        lastVoiceAt = nil
        targetBundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        applyPreferredDevice()
        do {
            try capture.start()
        } catch {
            // Mic permission is already confirmed granted above, so a start
            // failure here is a device/engine problem — surface it as an error,
            // not as the (misleading) "grant permission" screen.
            log.error("capture failed to start: \(error, privacy: .public)")
            onError?("Couldn’t start the microphone. Try selecting a different input in Settings, or reconnect your mic.")
            return
        }
        state = .recording
        hud.show()
        startReferenceCaptureIfEnabled()
        // Warm models while the user is still speaking.
        Task.detached(priority: .userInitiated) { [transcriber] in
            try? await transcriber.prepare()
        }
        prewarmLLMIfNeeded()
        startPreview()
        startMonitor()
    }

    /// Live preview: while recording, periodically transcribe the trailing
    /// window and show committed + live text in the notch. Sequential (awaits
    /// each transcribe) so slow runs never pile up. Display-only — the
    /// authoritative transcript is the final transcribe on release.
    private func startPreview() {
        committedPreview = ""
        previewCursor = 0
        lastTailText = ""
        lastTailEnd = 0
        previewTask?.cancel()
        previewTask = Task { [weak self] in
            guard let self else { return }
            let sr = AudioCapture.targetSampleRate
            while !Task.isCancelled, self.state == .recording {
                // Window grown past the budget: freeze the last transcribed
                // tail as committed text and restart the window right after
                // the audio it covered. No extra decode — re-transcribing a
                // long gated head caused decoder fallback storms that froze
                // the preview.
                if self.lastTailEnd - self.previewCursor >= Int(sr * Self.previewWindowSeconds),
                   !self.lastTailText.isEmpty {
                    self.committedPreview = Self.joinPreview(
                        self.committedPreview, self.lastTailText
                    )
                    self.previewCursor = self.lastTailEnd
                    self.lastTailText = ""
                }
                let window = self.capture.snapshotSamples(from: self.previewCursor)
                if window.count >= Int(sr * Self.streamingMinSeconds) {
                    // Transcribe the raw window — punching zeros into the
                    // audio (gating) made Whisper hallucinate/repeat. Bleed-
                    // only windows are skipped by the voice check instead.
                    if VoiceActivityGate.containsVoice(window, sampleRate: sr) {
                        let result = try? await self.previewTranscriber.transcribe(
                            samples: window, sampleRate: sr
                        )
                        if let result, self.state == .recording {
                            self.lastTailText = result.text
                            self.lastTailEnd = self.previewCursor + window.count
                            self.hud.showPartial(
                                Self.joinPreview(self.committedPreview, result.text)
                            )
                        }
                    } else if !self.committedPreview.isEmpty, self.state == .recording {
                        self.hud.showPartial(self.committedPreview)
                    }
                }
                try? await Task.sleep(nanoseconds: Self.streamingIntervalMS * 1_000_000)
            }
        }
    }

    private static func joinPreview(_ committed: String, _ tail: String) -> String {
        let t = tail.trimmingCharacters(in: .whitespacesAndNewlines)
        if committed.isEmpty { return t }
        if t.isEmpty { return committed }
        return committed + " " + t
    }

    /// Watches the most recent audio for voice on a fast cadence and finishes
    /// hands-free dictation after a pause. Cheap (no transcription), so the
    /// silence measurement stays accurate however long the recording gets.
    private func startMonitor() {
        monitorTask?.cancel()
        monitorTask = Task { [weak self] in
            guard let self else { return }
            let sr = AudioCapture.targetSampleRate
            while !Task.isCancelled, self.state == .recording {
                let recent = self.capture.snapshotSuffix(Int(sr * 1.2))
                if VoiceActivityGate.containsVoice(recent, sampleRate: sr) {
                    self.lastVoiceAt = Date()
                }
                if self.isHandsFree, self.shouldAutoStop() {
                    self.endDictation()
                    break
                }
                try? await Task.sleep(nanoseconds: Self.monitorIntervalMS * 1_000_000)
            }
        }
    }

    /// Starts the transient system-audio reference capture if the user enabled
    /// bleed cancellation and granted Screen Recording. Best-effort: if it
    /// can't start, dictation just proceeds on the raw mic.
    private func startReferenceCaptureIfEnabled() {
        referenceActive = false
        guard SettingsStore.shared.get(.cancelSpeakerBleed),
              ScreenRecordingPermission.isGranted else { return }
        referenceActive = true
        referenceStartTask = Task { [referenceCapture, log] in
            do {
                try await referenceCapture.start()
                return true
            } catch {
                log.error("reference capture failed to start: \(error, privacy: .public)")
                return false
            }
        }
    }

    /// Stops the reference capture and, if it captured audio, returns the mic
    /// with the speaker echo cancelled. Falls back to the raw mic on any issue,
    /// so this can never make a dictation worse.
    private func echoCancelledSamples(
        mic: [Float], sampleRate: Double
    ) async -> [Float] {
        guard referenceActive else { return mic }
        referenceActive = false
        // Never stop a stream whose start is still in flight (or failed).
        let started = await referenceStartTask?.value ?? false
        referenceStartTask = nil
        guard started else { return mic }
        let reference = await referenceCapture.stop()
        guard reference.count > Int(sampleRate / 2) else { return mic }
        var params = EchoCanceller.Parameters()
        // Wider delay search: the SCK reference stream starts a little after the
        // mic, so the bulk offset can be a few hundred ms.
        params.maxDelaySeconds = 0.8
        // Heavy DSP — keep it off the main actor so the notch stays fluid.
        let cleaned = await Task.detached(priority: .userInitiated) {
            EchoCanceller.cancel(
                mic: mic, reference: reference, sampleRate: sampleRate, parameters: params
            )
        }.value
        log.info("echo cancellation applied (ref \(reference.count, privacy: .public) samples)")
        return cleaned
    }

    /// Whether hands-free recording should auto-finish: a pause after speech,
    /// or no speech at all for a while. Off when the setting is disabled.
    private func shouldAutoStop() -> Bool {
        guard SettingsStore.shared.get(.handsFreeAutoStop) else { return false }
        let now = Date()
        if let last = lastVoiceAt {
            return now.timeIntervalSince(last) > Self.autoStopSilence
        }
        if let start = recordingStartedAt {
            return now.timeIntervalSince(start) > Self.autoStopNoVoice
        }
        return false
    }

    /// Discards the in-progress recording without inserting (notch Cancel).
    func cancelDictation() {
        guard state == .recording else { return }
        stopRecordingTasks()
        _ = capture.stop()
        if referenceActive {
            referenceActive = false
            let startTask = referenceStartTask
            referenceStartTask = nil
            Task { [referenceCapture] in
                if await startTask?.value == true {
                    _ = await referenceCapture.stop()
                }
            }
        }
        state = .idle
        hud.hide()
    }

    private func stopRecordingTasks() {
        previewTask?.cancel()
        previewTask = nil
        monitorTask?.cancel()
        monitorTask = nil
    }

    private func endDictation() {
        guard state == .recording else { return }
        // Stop streaming first so its in-flight transcribe doesn't delay the
        // authoritative one (and no stale partial overwrites the result).
        stopRecordingTasks()
        let recording = capture.stop()
        state = .transcribing
        hud.showTranscribing()

        let released = Date()
        Task { [weak self] in
            await self?.finish(recording: recording, releasedAt: released)
        }
    }

    private func finish(recording: AudioCapture.Recording, releasedAt: Date) async {
        let dictionary = DictionaryRefiner(entries: dictionaryStore.load())
        let mode = SettingsStore.shared.get(.modePolicy).mode(for: targetBundleID)

        // Clean the audio before transcribing: cancel speaker bleed via the
        // system-audio reference (no-op if off / nothing to cancel), then gate
        // out quiet background so only the user's voice is transcribed.
        let cancelled = await echoCancelledSamples(
            mic: recording.samples, sampleRate: recording.sampleRate
        )
        let samples = VoiceActivityGate.gate(cancelled, sampleRate: recording.sampleRate)

        do {
            let result = try await transcriber.transcribe(
                samples: samples, sampleRate: recording.sampleRate
            )
            let fast = await RefinerChain([RuleRefiner(), dictionary]).refine(result.text)
            guard !fast.isEmpty else {
                hud.hide()
                state = .idle
                return
            }

            // Spoken editing commands: "scratch that" discards the whole take,
            // "send it" presses Return after inserting, "new line"/"new
            // paragraph" become real breaks. Detected on the rule-cleaned text
            // (pre-LLM) so the structural intent is robust; line breaks are
            // applied last so they survive any LLM reflow.
            let command = VoiceCommand.parse(fast)
            if command.discard {
                log.info("voice command: discard")
                hud.hide()
                state = .idle
                return
            }

            // Decide the single text to insert. In AI modes we clean it up
            // BEFORE inserting (the notch keeps showing "Transcribing…" during
            // the brief wait) so there is exactly one paste — no fast-then-
            // replace double insertion. Falls back to the accurate transcript
            // if the LLM isn't ready in time or fails, so dictation never
            // blocks on or gets truncated by the model.
            var finalText = command.text
            if mode != .raw, !finalText.isEmpty, let engine = await currentEngine() {
                let upgraded = await withTimeout(seconds: Self.llmBudget) {
                    try await LLMRefiner(engine: engine, mode: mode).refine(command.text)
                }.map(dictionary.refineSync) // user's dictionary wins over the LLM
                if let upgraded, !upgraded.isEmpty { finalText = upgraded }
            }
            finalText = VoiceCommand.formatLineBreaks(finalText)
                .trimmingCharacters(in: .whitespacesAndNewlines)

            // "send it" with nothing else (e.g. just submitting a typed draft):
            // no text to paste, just press Return.
            if finalText.isEmpty {
                if command.pressReturnAfter { try? await inserter.pressReturn() }
                hud.hide()
                state = .idle
                return
            }

            try await inserter.insert(finalText)
            if command.pressReturnAfter {
                try? await Task.sleep(for: .milliseconds(60))
                try? await inserter.pressReturn()
            }
            lastInserted = finalText
            let elapsed = Date().timeIntervalSince(releasedAt)
            log.info("inserted after \(elapsed, format: .fixed(precision: 2), privacy: .public)s")
            onTranscript?(finalText)
            recordTargetApp()
            // The text always lands on the clipboard automatically, ready to
            // paste anywhere even if no field was focused. (The insert above
            // restored the prior clipboard; this is the final word.) Dedupes
            // against the saved transcript by content hash.
            copyBestToPasteboard()
            hud.showResult(
                transcript: finalText,
                onCopy: { [weak self] in self?.copyBestToPasteboard() },
                onInsert: { [weak self] in self?.insertBestAtCursor() }
            )
        } catch TextInserter.InsertError.notTrusted {
            onPermissionProblem?()
            hud.hide()
            state = .idle
            return
        } catch TranscriberError.audioTooShort {
            hud.hide()
            state = .idle
            return
        } catch TranscriberError.modelNotDownloaded {
            onError?("No transcription model downloaded yet. Open Settings → Transcription model and download one.")
            hud.hide()
            state = .idle
            return
        } catch {
            log.error("dictation failed: \(error, privacy: .public)")
            onError?("Transcription failed: \(error.localizedDescription)")
            hud.hide()
            state = .idle
            return
        }

        state = .idle
    }

    /// Copies the inserted text to the clipboard — also the notch's Copy button.
    private func copyBestToPasteboard() {
        guard !lastInserted.isEmpty else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(lastInserted, forType: .string)
    }

    /// Re-inserts the text at the current cursor — the notch's Insert button,
    /// for when no field was focused during dictation.
    private func insertBestAtCursor() {
        guard !lastInserted.isEmpty else { return }
        let text = lastInserted
        Task { [weak self] in
            do {
                try await self?.inserter.insert(text)
            } catch {
                self?.onError?("Could not insert the text: \(error.localizedDescription)")
            }
        }
    }

    private func currentEngine() async -> (any LLMEngine)? {
        if await foundationModels.isAvailable { return foundationModels }
        if await llama.isAvailable { return llama }
        return nil
    }

    /// The best available on-device LLM engine, shared with dictation so other
    /// features (meeting summaries) reuse the already-loaded model instead of
    /// loading a second ~2 GB instance.
    func bestLLMEngine() async -> (any LLMEngine)? {
        await currentEngine()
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

/// Runs `operation` with a wall-clock budget; returns nil on timeout or
/// error. (llama.cpp decode isn't cancellable mid-loop — on timeout the
/// task finishes in the background and its result is discarded.)
private func withTimeout<T: Sendable>(
    seconds: TimeInterval,
    _ operation: @escaping @Sendable () async throws -> T
) async -> T? {
    await withTaskGroup(of: T?.self) { group in
        group.addTask { try? await operation() }
        group.addTask {
            try? await Task.sleep(for: .seconds(seconds))
            return nil
        }
        let first = await group.next() ?? nil
        group.cancelAll()
        return first
    }
}
