import CaptureKit
import Foundation
import MurmurCore
import RefineKit
import TranscribeKit

/// Drives long-form "meeting" recording.
///
/// The two audio channels are NEVER mixed: the mic is transcribed as "Me" and
/// the system audio (Zoom, Meet, browser) as "Them" — channel separation IS
/// the speaker attribution. While recording, small chunks are decoded for a
/// live view; that live transcript is display-only. On stop, both complete
/// channels are re-transcribed from scratch with full context (no slice
/// boundaries), the mic echo-cancelled against the system stream with
/// drift-tracked alignment, echo segments arbitrated out by waveform
/// correlation, and an on-device LLM writes a summary + action items citing
/// [m:ss] moments.
@MainActor
final class MeetingRecorder: ObservableObject {
    enum State: Equatable {
        case idle
        case recording
        /// Recording stopped; building the final transcript + summary.
        case processing
    }

    @Published private(set) var state: State = .idle
    /// Interleaved speaker turns, growing live while recording (display-only;
    /// the saved transcript comes from the full-quality pass on stop).
    @Published private(set) var liveTurns: [SpeakerTurn] = []
    @Published private(set) var elapsed: TimeInterval = 0
    @Published private(set) var level: Float = 0
    /// Rolling per-tick levels driving the live waveform (same shape the
    /// notch uses), so the recording card visibly reacts to the voice.
    @Published private(set) var levels: [Float] = Array(repeating: 0, count: 28)
    @Published var errorMessage: String?
    /// What's being captured this session (mic only vs. mic + system audio).
    @Published private(set) var captureNote: String?
    /// Human-readable step while `state == .processing`.
    @Published private(set) var processingStep: String?

    /// Called with the saved meeting so the UI can select it.
    var onSaved: ((Meeting) -> Void)?

    private let capture = AudioCapture()
    private let systemCapture = SystemAudioCapture()
    private var systemActive = false
    /// Persistent across live chunks: the filter stays converged for the
    /// whole meeting instead of re-learning the room every 10 s.
    private var echoStream: EchoCancellerStream?
    private let transcriber: WhisperKitTranscriber
    /// Conversational ASR for the final pass (used when downloaded); kept
    /// warm across meetings.
    private let parakeet = ParakeetTranscriber()
    /// ML speaker separation for the final pass; DSP fingerprints fallback.
    private let diarizer = MeetingDiarizer()
    private let engineProvider: () async -> (any LLMEngine)?
    private let store: MeetingStore
    private let log = Log.logger(category: "Meetings")
    /// The user's personal dictionary fixes names/jargon in meetings too —
    /// loaded fresh per recording so edits apply immediately.
    private let dictionaryStore = PersonalDictionaryStore()
    private var dictionary: DictionaryRefiner?

    /// How often to run a live transcription pass. Short: the first words
    /// appearing within ~5s is what makes recording feel alive (the saved
    /// transcript is rebuilt from full audio anyway, so smaller live chunks
    /// cost nothing permanent).
    private static let liveChunkSeconds: Double = 4
    /// Don't transcribe a live chunk below this much audio.
    private static let minLiveChunkSeconds: Double = 3
    private static let sampleRate = AudioCapture.targetSampleRate
    /// Reference is biased this far early so the true delay is always
    /// positive (the sample-count alignment has error in both directions).
    private static let echoBiasSeconds: Double = 0.5
    /// A mic segment whose pre-EC audio correlates this strongly with the
    /// delay-aligned system stream is the speakers' audio, not the user —
    /// regardless of how the ASR (mis)heard it.
    private static let echoCorrelationThreshold: Float = 0.45

    /// Raw per-channel live events; `liveTurns` is their interleaved view.
    private var events: [SpeakerTurn] = []
    private var micCursor = 0
    private var sysCursor = 0
    /// Mic sample count at the moment system capture began — maps the system
    /// stream onto the mic's timeline (and into echo-cancel alignment range).
    private var sysStartOffset = 0
    private var startedAt = Date()
    private var tickTimer: Timer?
    private var elapsedTimer: Timer?
    private var levelPump: Timer?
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

    private static func makeEchoParameters() -> EchoCanceller.Parameters {
        var params = EchoCanceller.Parameters()
        // Covers the deliberate alignment bias plus SCK start-measurement
        // error and the acoustic path.
        params.maxDelaySeconds = 2.0
        return params
    }

    func start() {
        guard state == .idle else { return }
        guard case .granted = MicrophonePermission.status else {
            errorMessage = "Microphone access is needed to record. Grant it in Settings → Permissions."
            return
        }
        events = []
        liveTurns = []
        levels = Array(repeating: 0, count: 28)
        micCursor = 0
        sysCursor = 0
        sysStartOffset = 0
        errorMessage = nil
        captureNote = nil
        processingStep = nil
        systemActive = false
        dictionary = DictionaryRefiner(entries: dictionaryStore.load())
        echoStream = EchoCancellerStream(parameters: Self.makeEchoParameters())
        capture.levelHandler = { [weak self] level in
            Task { @MainActor in self?.level = max(self?.level ?? 0, level) }
        }
        // NOT using the OS echo canceller (voice processing): in a real
        // meeting test it engaged cleanly but delivered a silent mic — zero
        // "Me" turns — and left the input device unusable for dictation
        // afterward. The NLMS canceller + waveform arbitration remain the
        // echo defense. The VP plumbing stays in AudioCapture behind this
        // flag for a future re-test.
        capture.voiceProcessing = false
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

    /// The biased reference slice for mic range [start, start+count): system
    /// samples mapped onto the mic timeline, zero-padded where the system
    /// stream hasn't started (or hasn't caught up).
    private func biasedReference(
        from sysSamples: [Float], micStart: Int, count: Int
    ) -> [Float] {
        let sr = Self.sampleRate
        let want = micStart - sysStartOffset - Int(sr * Self.echoBiasSeconds)
        var reference = [Float](repeating: 0, count: max(0, -want))
        let from = max(0, want)
        let upTo = min(sysSamples.count, from + max(0, count - reference.count))
        if from < upTo {
            reference += sysSamples[from..<upTo]
        }
        return reference
    }

    // MARK: - Live transcription (display-only)

    private func startTimers() {
        elapsedTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.state == .recording else { return }
                self.elapsed = Date().timeIntervalSince(self.startedAt)
            }
        }
        // ~17 Hz: scroll the captured level into the rolling waveform, then
        // decay so bars fall back between words instead of latching at max.
        levelPump = Timer.scheduledTimer(withTimeInterval: 0.06, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.state == .recording else { return }
                self.levels.removeFirst()
                self.levels.append(self.level)
                self.level *= 0.55
            }
        }
        tickTimer = Timer.scheduledTimer(withTimeInterval: Self.liveChunkSeconds, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.livePass() }
        }
    }

    private func stopTimers() {
        elapsedTimer?.invalidate(); elapsedTimer = nil
        tickTimer?.invalidate(); tickTimer = nil
        levelPump?.invalidate(); levelPump = nil
    }

    /// One live pass: consume new audio from each channel independently.
    /// Skipped if the previous pass is still running.
    private func livePass() async {
        guard !transcribing else { return }
        transcribing = true
        defer { transcribing = false }
        await consumeMic()
        await consumeSystem()
        liveTurns = SpeakerTurn.interleave(
            SpeakerTurn.trimEchoSuffixes(
                SpeakerTurn.trimEchoPrefixes(SpeakerTurn.dropEchoDuplicates(events))
            )
        )
    }

    /// Transcribes new mic audio as "Me" for the live view. The chunk is cut
    /// at a natural pause, echo-cancelled against the system stream, and its
    /// segments arbitrated against the reference waveform.
    private func consumeMic() async {
        let sr = Self.sampleRate
        var chunk = capture.snapshotSamples(from: micCursor)
        guard chunk.count >= Int(sr * Self.minLiveChunkSeconds) else { return }
        let cut = VoiceActivityGate.quietestCut(in: chunk, sampleRate: sr)
        guard cut > Int(sr * 2) else { return }
        chunk = Array(chunk[..<cut])
        let chunkStart = micCursor
        micCursor += chunk.count

        let preEC = chunk
        var reference: [Float] = []
        // With the OS canceller live the chunk is already echo-free; the
        // NLMS pass and waveform arbitration would only add artifacts.
        if systemActive, !capture.voiceProcessingActive, let stream = echoStream {
            reference = biasedReference(
                from: systemCapture.snapshotSamples(), micStart: chunkStart, count: chunk.count
            )
            // Heavy DSP — keep it off the main actor so the UI never hitches.
            let mic = chunk
            chunk = await Task.detached(priority: .userInitiated) {
                stream.process(mic: mic, reference: reference, sampleRate: sr)
            }.value
        }

        guard VoiceActivityGate.containsVoice(chunk, sampleRate: sr) else { return }
        let gated = VoiceActivityGate.gate(chunk, sampleRate: sr)
        let turns = await transcribeTurns(
            of: gated, speaker: "Me", baseTime: TimeInterval(chunkStart) / sr,
            echoCheck: reference.isEmpty ? nil : (preEC, reference, echoStream?.lockedDelay)
        )
        events.append(contentsOf: turns)
    }

    /// Transcribes new system audio as "Them" on the mic's timeline.
    private func consumeSystem() async {
        guard systemActive else { return }
        let sr = Self.sampleRate
        var chunk = systemCapture.snapshotSamples(from: sysCursor)
        guard chunk.count >= Int(sr * Self.minLiveChunkSeconds) else { return }
        let cut = VoiceActivityGate.quietestCut(in: chunk, sampleRate: sr)
        guard cut > Int(sr * 2) else { return }
        chunk = Array(chunk[..<cut])
        let chunkStart = sysCursor
        sysCursor += chunk.count

        // Skip silent stretches outright — transcribing silence is how
        // hallucinated filler ends up in transcripts.
        guard VoiceActivityGate.containsVoice(chunk, sampleRate: sr) else { return }
        let turns = await transcribeTurns(
            of: chunk, speaker: "Them",
            baseTime: TimeInterval(sysStartOffset + chunkStart) / sr
        )
        events.append(contentsOf: turns)
    }

    /// Transcribes samples into speaker turns, dropping stock hallucinations
    /// and (when `echoCheck` is provided) segments whose pre-EC waveform
    /// correlates with the reference — the speakers' audio, not the user.
    private func transcribeTurns(
        of samples: [Float], speaker: String, baseTime: TimeInterval,
        echoCheck: (preEC: [Float], reference: [Float], delay: Int?)? = nil,
        using transcriberOverride: (any SegmentTranscriber)? = nil
    ) async -> [SpeakerTurn] {
        let transcriber: any SegmentTranscriber = transcriberOverride ?? self.transcriber
        let sr = Self.sampleRate
        var turns: [SpeakerTurn] = []
        // Decode voiced regions only. A decode window that *starts* with
        // silence gets skipped whole by Whisper's no-speech check — losing
        // any speech later in it (sparse "Them" channels lost entire
        // windows) — and decoding silence is where hallucinations come from.
        for region in VoiceActivityGate.voicedRegions(samples, sampleRate: sr) {
            do {
                let segments = try await transcriber.transcribeSegments(
                    samples: Array(samples[region]), sampleRate: sr
                )
                let regionStart = TimeInterval(region.lowerBound) / sr
                for segment in segments {
                    // Collapse decoder repetition loops (speech over music
                    // beds makes Whisper stutter whole phrases), then apply
                    // the user's dictionary — names and jargon matter in
                    // meeting notes as much as in dictation.
                    var text = TranscriptSanitizer.collapseRepeatedPhrases(segment.text)
                    text = dictionary?.refineSync(text) ?? text
                    if TranscriptSanitizer.isLikelyHallucination(text) { continue }
                    if let check = echoCheck, let delay = check.delay {
                        let lo = region.lowerBound + Int(segment.start * sr)
                        let hi = region.lowerBound + Int(segment.end * sr)
                        let preEC = check.preEC
                        let reference = check.reference
                        let correlation = await Task.detached(priority: .userInitiated) {
                            EchoCanceller.echoCorrelation(
                                mic: preEC, reference: reference, range: lo..<hi, delay: delay
                            )
                        }.value
                        if correlation >= Self.echoCorrelationThreshold {
                            log.info("dropped echo segment (corr \(correlation, format: .fixed(precision: 2), privacy: .public))")
                            continue
                        }
                    }
                    turns.append(SpeakerTurn(
                        speaker: speaker,
                        start: baseTime + regionStart + segment.start,
                        end: baseTime + regionStart + segment.end,
                        text: text
                    ))
                }
            } catch TranscriberError.audioTooShort {
                continue
            } catch TranscriberError.modelNotDownloaded {
                errorMessage = "No transcription model downloaded. Open Settings → Transcription model."
                return turns
            } catch {
                log.error("transcribe failed: \(error, privacy: .public)")
                continue
            }
        }
        return turns
    }

    // MARK: - Finish: full-quality pass

    private func finish() async {
        // Let an in-flight live pass drain first.
        while transcribing {
            try? await Task.sleep(for: .milliseconds(60))
        }
        transcribing = true
        defer { transcribing = false }

        processingStep = "Finishing capture…"
        let micFull = capture.stop().samples
        let sysFull = systemActive ? await systemCapture.stop() : []
        systemActive = false

        // Re-transcribe both complete channels: the live turns were decoded
        // from 10s slices for immediacy; decoding the whole channel gives
        // Whisper full context and removes every slice boundary.
        let sr = Self.sampleRate
        var finalEvents: [SpeakerTurn] = []

        // This pass is offline — spend accuracy, not latency. Call audio in
        // particular (compressed voices, music beds, ads) is where Whisper
        // garbles; Parakeet is conversational-tuned and beats it there, so
        // it's preferred whenever downloaded. Otherwise the best Whisper on
        // disk beats the fast live model.
        var finalTranscriber: (any SegmentTranscriber)?
        if ParakeetTranscriber.isDownloaded {
            log.info("final pass using parakeet tdt v3")
            finalTranscriber = parakeet
        } else if let best = WhisperModelCatalog.bestDownloadedVariant(),
                  best != SettingsStore.shared.get(.selectedWhisperModel) {
            log.info("final pass using \(best, privacy: .public)")
            finalTranscriber = WhisperKitTranscriber(variant: best)
        }

        processingStep = "Transcribing your mic…"
        if micFull.count > Int(sr / 2) {
            // OS-cancelled audio is already clean; NLMS would re-filter it.
            let (cleaned, delay) = capture.voiceProcessingActive
                ? (micFull, nil)
                : await echoCancelFull(mic: micFull, sys: sysFull)
            if VoiceActivityGate.containsVoice(cleaned, sampleRate: sr) {
                let gated = VoiceActivityGate.gate(cleaned, sampleRate: sr)
                let reference = sysFull.isEmpty
                    ? []
                    : biasedReference(from: sysFull, micStart: 0, count: micFull.count)
                finalEvents += await transcribeTurns(
                    of: gated, speaker: "Me", baseTime: 0,
                    echoCheck: reference.isEmpty ? nil : (micFull, reference, delay),
                    using: finalTranscriber
                )
            }
        }

        processingStep = "Transcribing the call…"
        if sysFull.count > Int(sr / 2),
           VoiceActivityGate.containsVoice(sysFull, sampleRate: sr) {
            finalEvents += await transcribeTurns(
                of: sysFull, speaker: "Them",
                baseTime: TimeInterval(sysStartOffset) / sr,
                using: finalTranscriber
            )
        }

        // If the full pass produced nothing (e.g. model vanished mid-way),
        // fall back to the live events rather than saving an empty meeting.
        if finalEvents.isEmpty { finalEvents = events }

        var cleaned = SpeakerTurn.dropEchoDuplicates(finalEvents)
        cleaned = SpeakerTurn.trimEchoPrefixes(cleaned)
        cleaned = SpeakerTurn.trimEchoSuffixes(cleaned)
        processingStep = "Separating speakers…"
        cleaned = await diarizeThem(cleaned, sys: sysFull)
        let turns = SpeakerTurn.interleave(cleaned)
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
            processingStep = "Summarizing…"
            if let result = await summarize(transcript: transcript, engine: engine) {
                meeting.summary = result.summary
                meeting.actionItems = result.actionItems
                // The model names the meeting after its content ("Q3 launch
                // planning"), beating any date-based default.
                if let title = result.title, !title.isEmpty {
                    meeting.title = title
                }
            }
        }

        store.save(meeting)
        state = .idle
        elapsed = 0
        processingStep = nil
        onSaved?(meeting)
        log.info("meeting saved: \(meeting.wordCount, privacy: .public) words, \(turns.count, privacy: .public) turns")
    }

    /// Splits "Them" into "Them 1" / "Them 2"… ML diarization (pyannote-
    /// class CoreML via FluidAudio) labels turns by majority overlap with
    /// its who-spoke-when spans; if the models are unavailable (e.g. first
    /// use offline), the DSP fingerprint clusterer takes over. Either way a
    /// single detected voice stays plain "Them" — this can never make a
    /// transcript worse.
    private func diarizeThem(_ events: [SpeakerTurn], sys sysFull: [Float]) async -> [SpeakerTurn] {
        let themIndices = events.indices.filter { events[$0].speaker == "Them" }
        guard themIndices.count >= 2, !sysFull.isEmpty else { return events }
        if let labeled = await diarizeThemML(events, themIndices: themIndices, sys: sysFull) {
            return labeled
        }
        return diarizeThemDSP(events, themIndices: themIndices, sys: sysFull)
    }

    private func diarizeThemML(
        _ events: [SpeakerTurn], themIndices: [Int], sys sysFull: [Float]
    ) async -> [SpeakerTurn]? {
        let sysBase = TimeInterval(sysStartOffset) / Self.sampleRate
        let spans: [MeetingDiarizer.Span]
        do {
            spans = try await diarizer.diarize(samples: sysFull)
        } catch {
            log.error("ML diarization unavailable, falling back to DSP: \(error, privacy: .public)")
            return nil
        }
        // Stable "Them N" numbering by order of first appearance.
        var order: [String: Int] = [:]
        for span in spans.sorted(by: { $0.start < $1.start }) where order[span.speaker] == nil {
            order[span.speaker] = order.count + 1
        }
        guard order.count >= 2 else { return events } // one remote voice: keep "Them"
        var out = events
        for index in themIndices {
            let start = events[index].start - sysBase
            let end = events[index].end - sysBase
            var overlap: [String: Double] = [:]
            for span in spans {
                let shared = min(span.end, end) - max(span.start, start)
                if shared > 0 { overlap[span.speaker, default: 0] += shared }
            }
            if let best = overlap.max(by: { $0.value < $1.value })?.key, let n = order[best] {
                out[index].speaker = "Them \(n)"
            }
        }
        // Turns the diarizer had no opinion on ride with their nearest
        // labeled neighbor, same policy as the DSP path.
        for index in themIndices where out[index].speaker == "Them" {
            if let nearest = themIndices
                .filter({ out[$0].speaker != "Them" })
                .min(by: { abs(events[$0].start - events[index].start) < abs(events[$1].start - events[index].start) }) {
                out[index].speaker = out[nearest].speaker
            }
        }
        log.info("ML diarization labeled \(order.count, privacy: .public) remote voices")
        return out
    }

    /// The original fingerprint path: MFCC statistics on the clean system
    /// channel, conservatively clustered.
    private func diarizeThemDSP(
        _ events: [SpeakerTurn], themIndices: [Int], sys sysFull: [Float]
    ) -> [SpeakerTurn] {
        let sr = Self.sampleRate
        let sysBase = TimeInterval(sysStartOffset) / sr

        var printed: [(index: Int, fingerprint: VoiceFingerprint)] = []
        for index in themIndices {
            let lo = max(0, Int((events[index].start - sysBase) * sr))
            let hi = min(sysFull.count, Int((events[index].end - sysBase) * sr))
            guard hi > lo,
                  let fingerprint = VoiceFingerprint.extract(
                      from: Array(sysFull[lo..<hi]), sampleRate: sr
                  )
            else { continue }
            printed.append((index, fingerprint))
        }
        guard printed.count >= 2 else { return events }
        let labels = SpeakerClusterer.cluster(printed.map(\.fingerprint))
        guard Set(labels).count >= 2 else { return events }

        var out = events
        for (entry, label) in zip(printed, labels) {
            out[entry.index].speaker = "Them \(label + 1)"
        }
        // Short turns ride with their nearest labeled neighbor.
        for index in themIndices where out[index].speaker == "Them" {
            if let nearest = printed.min(by: {
                abs(events[$0.index].start - events[index].start)
                    < abs(events[$1.index].start - events[index].start)
            }) {
                out[index].speaker = out[nearest.index].speaker
            }
        }
        log.info("diarized Them into \(Set(labels).count, privacy: .public) voices")
        return out
    }

    /// Echo-cancels the complete mic against the complete system stream in
    /// contiguous 30s chunks through a fresh stream (so the delay lock tracks
    /// clock drift over the whole meeting). Returns the cleaned mic and the
    /// final locked delay for segment arbitration.
    private func echoCancelFull(
        mic micFull: [Float], sys sysFull: [Float]
    ) async -> (cleaned: [Float], delay: Int?) {
        guard !sysFull.isEmpty else { return (micFull, nil) }
        let sr = Self.sampleRate
        let stream = EchoCancellerStream(parameters: Self.makeEchoParameters())
        let chunkLen = Int(sr * 30)
        var cleaned: [Float] = []
        cleaned.reserveCapacity(micFull.count)
        var pos = 0
        while pos < micFull.count {
            let end = min(micFull.count, pos + chunkLen)
            let micChunk = Array(micFull[pos..<end])
            let reference = biasedReference(
                from: sysFull, micStart: pos, count: micChunk.count
            )
            let out = await Task.detached(priority: .userInitiated) {
                stream.process(mic: micChunk, reference: reference, sampleRate: sr)
            }.value
            cleaned += out
            pos = end
        }
        return (cleaned, stream.lockedDelay)
    }

    // MARK: - Summary

    /// Word budget per LLM call, conservative for a ~4k-token local context.
    private static let summaryWordBudget = 1100

    private func summarize(
        transcript: String, engine: any LLMEngine
    ) async -> (title: String?, summary: String, actionItems: [String])? {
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
        "[m:ss] Speaker: text" — "Me" is the user; "Them", "Them 1", \
        "Them 2"… are the other participants. Write 3–6 terse notes, one per \
        line starting with "- ", \
        covering the topics, decisions, and tasks in this portion. Keep the \
        [m:ss] timestamp of the supporting line on each note. No preamble.
        """
        return try? await engine.complete(system: system, user: block)
    }

    private func summarizeFinal(
        _ content: String, engine: any LLMEngine
    ) async -> (title: String?, summary: String, actionItems: [String])? {
        let system = """
        You write meeting notes. The input lines carry [m:ss] timestamps; \
        "Me" is the user; "Them", "Them 1", "Them 2"… are the other \
        participants. Reply with exactly "TITLE: " followed by 3–6 plain \
        words naming what the meeting was about (no quotes, no period). \
        Then, on a new line, a \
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

    /// Splits an LLM response into the auto-title (if the model provided
    /// one), the summary text, and the action-item list.
    static func parseSummary(
        _ response: String
    ) -> (title: String?, summary: String, actionItems: [String]) {
        var response = response
        var title: String?
        // The title line leads the response; tolerate missing/malformed.
        if let titleRange = response.range(of: #"^\s*TITLE:\s*"#, options: [.regularExpression, .caseInsensitive]) {
            let rest = response[titleRange.upperBound...]
            let line = rest.prefix(while: { !$0.isNewline })
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"'.“”"))
            if (1...8).contains(line.split(separator: " ").count) {
                title = line
            }
            response = String(rest.drop(while: { !$0.isNewline }))
        }
        let marker = "ACTION ITEMS:"
        guard let range = response.range(of: marker, options: .caseInsensitive) else {
            return (title, response.trimmingCharacters(in: .whitespacesAndNewlines), [])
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
        return (title, summary, items)
    }

    /// "Thursday evening meeting" — the row already shows the exact date and
    /// time, so the title can read like a person named it.
    private static func defaultTitle(for date: Date) -> String {
        let hour = Calendar.current.component(.hour, from: date)
        let daypart = switch hour {
        case ..<5: "late-night"
        case ..<12: "morning"
        case ..<17: "afternoon"
        default: "evening"
        }
        let formatter = DateFormatter()
        formatter.dateFormat = "EEEE"
        return "\(formatter.string(from: date)) \(daypart) meeting"
    }
}
