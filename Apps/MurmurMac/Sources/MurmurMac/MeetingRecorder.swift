import CaptureKit
import Foundation
import MurmurCore
import RefineKit
import TranscribeKit

/// Drives long-form "meeting" recording: captures continuously, transcribes
/// incrementally so a live transcript grows on screen, and on stop produces an
/// AI summary + action items. Reuses the shared transcriber and LLM engine so
/// no extra models load.
@MainActor
final class MeetingRecorder: ObservableObject {
    enum State: Equatable {
        case idle
        case recording
        /// Recording stopped; transcribing the tail and summarizing.
        case processing
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var liveTranscript = ""
    @Published private(set) var elapsed: TimeInterval = 0
    @Published private(set) var level: Float = 0
    @Published var errorMessage: String?

    /// Called with the saved meeting so the UI can select it.
    var onSaved: ((Meeting) -> Void)?

    private let capture = AudioCapture()
    private let transcriber: WhisperKitTranscriber
    private let engineProvider: () async -> (any LLMEngine)?
    private let store: MeetingStore
    private let log = Log.logger(category: "Meetings")

    /// How much new audio (seconds) to accumulate before each live pass.
    private static let liveChunkSeconds: Double = 10

    private var cursor = 0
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
        liveTranscript = ""
        cursor = 0
        errorMessage = nil
        capture.levelHandler = { [weak self] level in
            Task { @MainActor in self?.level = level }
        }
        do {
            try capture.start()
        } catch {
            errorMessage = "Couldn't start recording: \(error.localizedDescription)"
            return
        }
        startedAt = Date()
        state = .recording
        // Make sure the ASR model is warm.
        Task.detached(priority: .utility) { [transcriber] in try? await transcriber.prepare() }
        startTimers()
        log.info("meeting recording started")
    }

    func stop() {
        guard state == .recording else { return }
        stopTimers()
        let recording = capture.stop()
        state = .processing
        Task { await finish(recording: recording) }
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
            Task { @MainActor in await self?.transcribeNew() }
        }
    }

    private func stopTimers() {
        elapsedTimer?.invalidate(); elapsedTimer = nil
        tickTimer?.invalidate(); tickTimer = nil
    }

    /// Transcribes audio captured since the last cursor, appending to the live
    /// transcript. Skips if a pass is already running or too little is new.
    private func transcribeNew() async {
        guard !transcribing else { return }
        transcribing = true
        defer { transcribing = false }

        let all = capture.snapshotSamples()
        let newCount = all.count - cursor
        let minSamples = Int(AudioCapture.targetSampleRate * 8)
        guard newCount >= minSamples else { return }

        let chunk = Array(all[cursor..<all.count])
        do {
            let result = try await transcriber.transcribe(
                samples: chunk, sampleRate: AudioCapture.targetSampleRate
            )
            append(result.text)
            cursor = all.count
        } catch TranscriberError.audioTooShort {
            // Wait for more audio.
        } catch TranscriberError.modelNotDownloaded {
            errorMessage = "No transcription model downloaded. Open Settings → Transcription model."
        } catch {
            log.error("live transcribe failed: \(error, privacy: .public)")
        }
    }

    private func append(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        liveTranscript += (liveTranscript.isEmpty ? "" : " ") + trimmed
    }

    // MARK: - Finish

    private func finish(recording: AudioCapture.Recording) async {
        // Transcribe whatever audio came after the last live pass.
        if recording.samples.count > cursor {
            let tail = Array(recording.samples[cursor...])
            if tail.count > Int(AudioCapture.targetSampleRate * 0.5),
               let result = try? await transcriber.transcribe(
                   samples: tail, sampleRate: AudioCapture.targetSampleRate
               ) {
                append(result.text)
            }
        }

        var meeting = Meeting(
            title: Self.defaultTitle(for: startedAt),
            startedAt: startedAt,
            duration: Date().timeIntervalSince(startedAt),
            transcript: liveTranscript
        )

        // Summarize on-device if an LLM is available and there's content.
        if !liveTranscript.isEmpty, let engine = await engineProvider(),
           await engine.isAvailable {
            if let result = await summarize(liveTranscript, engine: engine) {
                meeting.summary = result.summary
                meeting.actionItems = result.actionItems
            }
        }

        store.save(meeting)
        state = .idle
        elapsed = 0
        onSaved?(meeting)
        log.info("meeting saved: \(meeting.wordCount, privacy: .public) words")
    }

    private func summarize(
        _ transcript: String, engine: any LLMEngine
    ) async -> (summary: String, actionItems: [String])? {
        let system = """
        You summarize meeting transcripts. Reply with a concise 2–4 sentence \
        summary of what was discussed and decided. Then, on a new line, write \
        exactly "ACTION ITEMS:" followed by one bullet per line starting with \
        "- ". If there are no action items, write "- none". Do not add anything \
        else.
        """
        guard let response = try? await engine.complete(system: system, user: transcript) else {
            return nil
        }
        return Self.parseSummary(response)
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
