import CaptureKit
import Foundation
import MurmurCore
import RefineKit
import TranscribeKit

/// Drives long-form "meeting" recording.
///
/// The two audio channels are NEVER mixed: the mic is transcribed as "Me" and
/// the system audio (Zoom, Meet, browser) as "Them". Mixing them — the old
/// design — turned overlapping speech into garbage and destroyed speaker
/// identity. Each channel is consumed in chunks cut at natural pauses, the mic
/// chunk is echo-cancelled against the system stream (so remote voices coming
/// out of the speakers aren't attributed to "Me"), and the per-channel
/// timestamped segments are interleaved into speaker turns. On stop, an
/// on-device LLM writes a summary + action items citing [m:ss] moments.
@MainActor
final class MeetingRecorder: ObservableObject {
    enum State: Equatable {
        case idle
        case recording
        /// Recording stopped; transcribing the tail and summarizing.
        case processing
    }

    @Published private(set) var state: State = .idle
    /// Interleaved speaker turns, growing live while recording.
    @Published private(set) var liveTurns: [SpeakerTurn] = []
    @Published private(set) var elapsed: TimeInterval = 0
    @Published private(set) var level: Float = 0
    @Published var errorMessage: String?
    /// What's being captured this session (mic only vs. mic + system audio).
    @Published private(set) var captureNote: String?

    /// Called with the saved meeting so the UI can select it.
    var onSaved: ((Meeting) -> Void)?

    private let capture = AudioCapture()
    private let systemCapture = SystemAudioCapture()
    private var systemActive = false
    /// Persistent across chunks: the filter stays converged for the whole
    /// meeting instead of re-learning the room every 10 s (re-convergence is
    /// where echo leaked into "Me").
    private var echoStream: EchoCancellerStream?
    private let transcriber: WhisperKitTranscriber
    private let engineProvider: () async -> (any LLMEngine)?
    private let store: MeetingStore
    private let log = Log.logger(category: "Meetings")

    /// How often to run a live transcription pass.
    private static let liveChunkSeconds: Double = 10
    /// Don't transcribe a live chunk below this much audio.
    private static let minLiveChunkSeconds: Double = 8
    private static let sampleRate = AudioCapture.targetSampleRate

    /// Raw per-channel events; `liveTurns` is their interleaved view.
    private var events: [SpeakerTurn] = []
    private var micCursor = 0
    private var sysCursor = 0
    /// Mic sample count at the moment system capture began — maps the system
    /// stream onto the mic's timeline (and into echo-cancel alignment range).
    private var sysStartOffset = 0
    private var startedAt = Date()
    private var tickTimer: Timer?
    private var elapsedTimer: Timer?
    private var transcribing = false

    init(
        transcriber: WhisperKitTranscriber,
        engineProvider: @escaping () async -> (any LLMEngine)?,
        store: MeetingStore
    ) {
        self.transcriber = transcriber
        self.engineProvider = engineProvider
        self.store = store
    }

    var isRecording: Bool { state == .recording }

    func start() {
        guard state == .idle else { return }
        guard case .granted = MicrophonePermission.status else {
            errorMessage = "Microphone access is needed to record. Grant it in Settings → Permissions."
            return
        }
        events = []
        liveTurns = []
        micCursor = 0
        sysCursor = 0
        sysStartOffset = 0
        errorMessage = nil
        captureNote = nil
        systemActive = false
        var echoParams = EchoCanceller.Parameters()
        // Covers the deliberate alignment bias (0.5 s, see consumeMic) plus
        // SCK start-measurement error and the acoustic path.
        echoParams.maxDelaySeconds = 2.0
        echoStream = EchoCancellerStream(parameters: echoParams)
        capture.levelHandler = { [weak self] level in
            Task { @MainActor in self?.level = max(self?.level ?? 0, level) }
        }
        do {
            try capture.start()
        } catch {
            errorMessage = "Couldn't start recording: \(error.localizedDescription)"
            return
        }
        startedAt = Date()
        state = .recording
        // Also capture system audio (Zoom, Meet, browser video) so the other
        // side of the conversation is transcribed — as its own "Them" channel.
        startSystemCapture()
        // Make sure the ASR model is warm.
        Task.detached(priority: .utility) { [transcriber] in try? await transcriber.prepare() }
        startTimers()
        log.info("meeting recording started")
    }

    func stop() {
        guard state == .recording else { return }
        stopTimers()
        state = .processing
        Task { await finish() }
    }

    /// Starts ScreenCaptureKit system-audio capture in the background; on
    /// permission failure, records mic-only and tells the user how to enable
    /// call/video audio.
    private func startSystemCapture() {
        if !ScreenRecordingPermission.isGranted {
            // Register + prompt now so it's granted for next time.
            Task { await ScreenRecordingPermission.registerAndRequest() }
        }
        systemCapture.levelHandler = { [weak self] level in
            Task { @MainActor in self?.level = max(self?.level ?? 0, level) }
        }
        Task { [weak self] in
            guard let self else { return }
            do {
                try await self.systemCapture.start()
                // Aligns the system stream's index 0 onto the mic timeline.
                self.sysStartOffset = self.capture.sampleCount
                self.systemActive = true
                self.captureNote = "Capturing your mic (Me) + system audio (Them)."
            } catch CaptureError.screenRecordingDenied {
                self.systemActive = false
                self.captureNote = "Mic only. Enable Screen Recording in System Settings to capture and label the other side of calls."
            } catch {
                self.systemActive = false
                self.captureNote = "Mic only — system audio unavailable (\(error.localizedDescription))."
            }
        }
    }

    // MARK: - Live transcription

    private func startTimers() {
        elapsedTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.state == .recording else { return }
                self.elapsed = Date().timeIntervalSince(self.startedAt)
            }
        }
        tickTimer = Timer.scheduledTimer(withTimeInterval: Self.liveChunkSeconds, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.livePass() }
        }
    }

    private func stopTimers() {
        elapsedTimer?.invalidate(); elapsedTimer = nil
        tickTimer?.invalidate(); tickTimer = nil
    }

    /// One live pass: consume new audio from each channel independently.
    /// Skipped if the previous pass is still running.
    private func livePass() async {
        guard !transcribing else { return }
        transcribing = true
        defer { transcribing = false }
        await consumeMic(final: false)
        await consumeSystem(final: false)
        liveTurns = SpeakerTurn.interleave(SpeakerTurn.dropEchoDuplicates(events))
    }

    /// Transcribes new mic audio as "Me". The chunk is cut at a natural pause
    /// (never mid-word), and echo-cancelled against the system stream so
    /// whatever the speakers were playing isn't attributed to the user.
    private func consumeMic(final: Bool) async {
        let sr = Self.sampleRate
        var chunk = capture.snapshotSamples(from: micCursor)
        let minSamples = Int(sr * (final ? 0.5 : Self.minLiveChunkSeconds))
        guard chunk.count >= minSamples else { return }
        if !final {
            let cut = VoiceActivityGate.quietestCut(in: chunk, sampleRate: sr)
            guard cut > Int(sr * 2) else { return }
            chunk = Array(chunk[..<cut])
        }
        let chunkStart = micCursor
        micCursor += chunk.count

        // Pre-EC mic and the aligned reference are kept for per-segment echo
        // arbitration below.
        let preEC = chunk
        var reference: [Float] = []
        if systemActive, let stream = echoStream {
            // Bias the reference half a second early so the true delay is
            // always positive (the sample-count alignment has error in both
            // directions), and zero-pad where the system stream hasn't
            // started yet — the stream needs contiguous, 1:1-aligned slices.
            let bias = Int(sr * 0.5)
            let want = chunkStart - sysStartOffset - bias
            reference = [Float](repeating: 0, count: max(0, -want))
            reference += systemCapture.snapshotSamples(from: max(0, want))
            // Heavy DSP — keep it off the main actor so the UI never hitches.
            let mic = chunk
            chunk = await Task.detached(priority: .userInitiated) {
                stream.process(mic: mic, reference: reference, sampleRate: sr)
            }.value
        }

        guard VoiceActivityGate.containsVoice(chunk, sampleRate: sr) else { return }
        let gated = VoiceActivityGate.gate(chunk, sampleRate: sr)
        await appendSegments(
            of: gated, speaker: "Me", baseTime: TimeInterval(chunkStart) / sr,
            echoCheck: (preEC: preEC, reference: reference,
                        delay: echoStream?.lockedDelay)
        )
    }

    /// Transcribes new system audio as "Them" on the mic's timeline.
    private func consumeSystem(final: Bool) async {
        guard systemActive else { return }
        let sr = Self.sampleRate
        var chunk = systemCapture.snapshotSamples(from: sysCursor)
        let minSamples = Int(sr * (final ? 0.5 : Self.minLiveChunkSeconds))
        guard chunk.count >= minSamples else { return }
        if !final {
            let cut = VoiceActivityGate.quietestCut(in: chunk, sampleRate: sr)
            guard cut > Int(sr * 2) else { return }
            chunk = Array(chunk[..<cut])
        }
        let chunkStart = sysCursor
        sysCursor += chunk.count

        // Skip silent stretches outright — transcribing silence is how
        // hallucinated filler ends up in transcripts.
        guard VoiceActivityGate.containsVoice(chunk, sampleRate: sr) else { return }
        await appendSegments(
            of: chunk, speaker: "Them",
            baseTime: TimeInterval(sysStartOffset + chunkStart) / sr
        )
    }

    /// A mic segment whose pre-EC audio correlates this strongly with the
    /// delay-aligned system stream is the speakers' audio, not the user —
    /// regardless of how the ASR (mis)heard it.
    private static let echoCorrelationThreshold: Float = 0.45

    private func appendSegments(
        of samples: [Float], speaker: String, baseTime: TimeInterval,
        echoCheck: (preEC: [Float], reference: [Float], delay: Int?)? = nil
    ) async {
        do {
            let segments = try await transcriber.transcribeSegments(
                samples: samples, sampleRate: Self.sampleRate
            )
            for segment in segments {
                // Stock Whisper silence-hallucinations ("Thank you.") show up
                // constantly on faint residual audio — drop them outright.
                if TranscriptSanitizer.isLikelyHallucination(segment.text) { continue }
                // Audio-level echo arbitration: text dedup can't catch echo
                // that Whisper misheard, but the waveform still correlates.
                if let check = echoCheck, let delay = check.delay,
                   !check.reference.isEmpty {
                    let sr = Self.sampleRate
                    let range = Int(segment.start * sr)..<Int(segment.end * sr)
                    let preEC = check.preEC
                    let reference = check.reference
                    let correlation = await Task.detached(priority: .userInitiated) {
                        EchoCanceller.echoCorrelation(
                            mic: preEC, reference: reference,
                            range: range, delay: delay
                        )
                    }.value
                    if correlation >= Self.echoCorrelationThreshold {
                        log.info("dropped echo segment (corr \(correlation, format: .fixed(precision: 2), privacy: .public))")
                        continue
                    }
                }
                events.append(SpeakerTurn(
                    speaker: speaker,
                    start: baseTime + segment.start,
                    end: baseTime + segment.end,
                    text: segment.text
                ))
            }
        } catch TranscriberError.audioTooShort {
            // Wait for more audio.
        } catch TranscriberError.modelNotDownloaded {
            errorMessage = "No transcription model downloaded. Open Settings → Transcription model."
        } catch {
            log.error("live transcribe failed: \(error, privacy: .public)")
        }
    }

    // MARK: - Finish

    private func finish() async {
        // Let an in-flight live pass drain before consuming the tails.
        while transcribing {
            try? await Task.sleep(for: .milliseconds(60))
        }
        transcribing = true
        defer { transcribing = false }

        _ = capture.stop()
        if systemActive {
            _ = await systemCapture.stop()
        }
        await consumeMic(final: true)
        await consumeSystem(final: true)
        systemActive = false

        let turns = SpeakerTurn.interleave(SpeakerTurn.dropEchoDuplicates(events))
        liveTurns = turns
        let transcript = SpeakerTurn.renderTranscript(turns)

        var meeting = Meeting(
            title: Self.defaultTitle(for: startedAt),
            startedAt: startedAt,
            duration: Date().timeIntervalSince(startedAt),
            transcript: transcript,
            turns: turns
        )

        // Summarize on-device if an LLM is available and there's content.
        if !turns.isEmpty, let engine = await engineProvider(),
           await engine.isAvailable {
            if let result = await summarize(transcript: transcript, engine: engine) {
                meeting.summary = result.summary
                meeting.actionItems = result.actionItems
            }
        }

        store.save(meeting)
        state = .idle
        elapsed = 0
        onSaved?(meeting)
        log.info("meeting saved: \(meeting.wordCount, privacy: .public) words, \(turns.count, privacy: .public) turns")
    }

    // MARK: - Summary

    /// Word budget per LLM call, conservative for a ~4k-token local context.
    private static let summaryWordBudget = 1100

    private func summarize(
        transcript: String, engine: any LLMEngine
    ) async -> (summary: String, actionItems: [String])? {
        let blocks = Self.splitTranscript(transcript, wordBudget: Self.summaryWordBudget)
        if blocks.count <= 1 {
            return await summarizeFinal(transcript, engine: engine)
        }
        // Map-reduce: condense each block into cited notes, then summarize the
        // notes — keeps any meeting length within the local model's context.
        var notes: [String] = []
        for block in blocks {
            if let condensed = await condense(block, engine: engine) {
                notes.append(condensed)
            }
        }
        guard !notes.isEmpty else { return nil }
        return await summarizeFinal(notes.joined(separator: "\n"), engine: engine)
    }

    private func condense(_ block: String, engine: any LLMEngine) async -> String? {
        let system = """
        You condense one portion of a meeting transcript. Lines look like \
        "[m:ss] Speaker: text" — "Me" is the user, "Them" is the other \
        participants. Write 3–6 terse notes, one per line starting with "- ", \
        covering the topics, decisions, and tasks in this portion. Keep the \
        [m:ss] timestamp of the supporting line on each note. No preamble.
        """
        return try? await engine.complete(system: system, user: block)
    }

    private func summarizeFinal(
        _ content: String, engine: any LLMEngine
    ) async -> (summary: String, actionItems: [String])? {
        let system = """
        You write meeting notes. The input lines carry [m:ss] timestamps; \
        "Me" is the user, "Them" is the other participants. Reply with a \
        concise summary (2–5 sentences) of what was discussed and decided, \
        citing the supporting moment inline like [12:34] after each claim. \
        Then, on a new line, write exactly "ACTION ITEMS:" followed by one \
        bullet per line starting with "- " — each a concrete next step with \
        who owns it and its [m:ss] citation. If there are none, write \
        "- none". Do not add anything else.
        """
        guard let response = try? await engine.complete(system: system, user: content) else {
            return nil
        }
        return Self.parseSummary(response)
    }

    /// Splits a transcript into line-aligned blocks of at most `wordBudget`
    /// words (a single overlong line still becomes its own block).
    static func splitTranscript(_ transcript: String, wordBudget: Int) -> [String] {
        var blocks: [String] = []
        var current: [Substring] = []
        var words = 0
        for line in transcript.split(separator: "\n") {
            let lineWords = line.split(whereSeparator: { $0.isWhitespace }).count
            if words + lineWords > wordBudget, !current.isEmpty {
                blocks.append(current.joined(separator: "\n"))
                current = []
                words = 0
            }
            current.append(line)
            words += lineWords
        }
        if !current.isEmpty {
            blocks.append(current.joined(separator: "\n"))
        }
        return blocks
    }

    /// Splits an LLM response into the summary text and the action-item list.
    static func parseSummary(_ response: String) -> (summary: String, actionItems: [String]) {
        let marker = "ACTION ITEMS:"
        guard let range = response.range(of: marker, options: .caseInsensitive) else {
            return (response.trimmingCharacters(in: .whitespacesAndNewlines), [])
        }
        let summary = String(response[..<range.lowerBound])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let items = response[range.upperBound...]
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .map { line -> String in
                var l = line
                while l.hasPrefix("-") || l.hasPrefix("•") || l.hasPrefix("*") {
                    l = String(l.dropFirst())
                }
                return l.trimmingCharacters(in: .whitespaces)
            }
            .filter { !$0.isEmpty && $0.lowercased() != "none" }
        return (summary, items)
    }

    private static func defaultTitle(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "EEE MMM d · h:mm a"
        return "Meeting · \(formatter.string(from: date))"
    }
}
