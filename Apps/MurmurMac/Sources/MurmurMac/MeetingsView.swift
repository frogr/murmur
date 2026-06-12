import AppKit
import SwiftUI
import TranscribeKit

/// The Meetings section: a list of recorded sessions on the left and a record
/// control + detail on the right. Long-form capture with a live transcript and
/// an on-device AI summary.
struct MeetingsView: View {
    @ObservedObject var store: MeetingStore
    @ObservedObject var recorder: MeetingRecorder
    @State private var selection: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                PageHeader(icon: "person.wave.2.fill", title: "Meetings", subtitle: "Speaker-labeled transcripts and cited notes, all on-device.", tint: MainSection.meetings.hue)
                Spacer()
                recordButton
            }
            .padding(MurmurLayout.pagePadding)

            if recorder.state != .idle {
                LiveRecordingView(recorder: recorder)
                    .padding(.horizontal, MurmurLayout.pagePadding)
                    .padding(.bottom, 16)
            }

            if let error = recorder.errorMessage {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .padding(.horizontal, MurmurLayout.pagePadding)
                    .padding(.bottom, 12)
            }

            if let tip = modelTip {
                Label(tip, systemImage: "wand.and.stars")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, MurmurLayout.pagePadding)
                    .padding(.bottom, 12)
            }

            Divider()

            if store.meetings.isEmpty && recorder.state == .idle {
                emptyState
            } else {
                content
            }
        }
        .navigationTitle("Meetings")
        .onAppear {
            store.load()
            if selection == nil { selection = store.meetings.first?.id }
        }
        .onReceive(recorder.$state.dropFirst()) { state in
            if state == .idle, let latest = store.meetings.first { selection = latest.id }
        }
    }

    @ViewBuilder
    private var content: some View {
        HSplitView {
            List(selection: $selection) {
                ForEach(store.meetings) { meeting in
                    MeetingRow(meeting: meeting)
                        .tag(meeting.id)
                        .listRowSeparatorTint(MurmurTheme.hairline)
                        .contextMenu {
                            Button(role: .destructive) { store.delete(meeting) } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                }
            }
            // The transcript is the point — keep the index lean so the
            // detail pane wins the split at every window size.
            .frame(minWidth: 225, idealWidth: 260, maxWidth: 320)
            .listStyle(.inset)
            .scrollContentBackground(.hidden)

            if let id = selection, let meeting = store.meetings.first(where: { $0.id == id }) {
                MeetingDetailView(meeting: meeting, store: store)
            } else {
                Text("Select a meeting")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    /// The final transcript is rebuilt with the best model on disk; until the
    /// top model is downloaded, point at the one-time upgrade that most
    /// improves call audio (compressed voices, music beds).
    private var modelTip: String? {
        guard let best = WhisperModelCatalog.recommendedVariants.last,
              !WhisperModelCatalog.isDownloaded(best.name) else { return nil }
        let name = best.displayName.components(separatedBy: " —").first ?? best.name
        return "Sharper call transcripts: download \(name) in Settings → Transcription model — meetings automatically use the best model on this Mac."
    }

    private var recordButton: some View {
        Button {
            if recorder.isRecording { recorder.stop() } else { recorder.start() }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: recorder.isRecording ? "stop.fill" : "record.circle")
                    .symbolEffect(.pulse, isActive: recorder.isRecording)
                Text(recorder.isRecording ? "Stop" : (recorder.state == .processing ? "Processing…" : "Record"))
                    .fontWeight(.semibold)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .foregroundStyle(.white)
            .background(
                Capsule().fill(recorder.isRecording ? Color.red : MurmurTheme.accent)
            )
        }
        .buttonStyle(.plain)
        .disabled(recorder.state == .processing)
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "person.wave.2.fill")
                .font(.system(size: 36))
                .foregroundStyle(MurmurTheme.accent.opacity(0.6))
            Text("No meetings yet")
                .font(.headline)
            Text("Hit Record — Murmur transcribes you and the call live (Me / Them) and writes a summary with cited action items when you stop.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct LiveRecordingView: View {
    @ObservedObject var recorder: MeetingRecorder

    var body: some View {
        MurmurCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    if recorder.state == .recording {
                        Circle().fill(.red).frame(width: 9, height: 9)
                        Text("Recording")
                            .font(.callout.weight(.semibold))
                        WaveformView(levels: Array(repeating: recorder.level, count: 20))
                            .frame(maxWidth: 160)
                    } else {
                        ProgressView().controlSize(.small)
                        // The full-quality pass reports its step so a long
                        // meeting never looks frozen while it processes.
                        Text(recorder.processingStep ?? "Processing…")
                            .font(.callout.weight(.semibold))
                            .contentTransition(.opacity)
                            .animation(.easeInOut(duration: 0.2), value: recorder.processingStep)
                    }
                    Spacer()
                    Text(timeString(recorder.elapsed))
                        .font(.title3.monospacedDigit().weight(.semibold))
                        .foregroundStyle(MurmurTheme.accent)
                }
                if let note = recorder.captureNote, recorder.state == .recording {
                    Label(note, systemImage: note.hasPrefix("Capturing") ? "checkmark.circle" : "info.circle")
                        .font(.caption)
                        .foregroundStyle(note.hasPrefix("Capturing") ? .green : .orange)
                }
                if !recorder.liveTurns.isEmpty {
                    ScrollViewReader { proxy in
                        ScrollView {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(Array(recorder.liveTurns.enumerated()), id: \.offset) { index, turn in
                                    TurnLine(turn: turn)
                                        .id(index)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxHeight: 160)
                        .onChange(of: recorder.liveTurns.count) { _, count in
                            withAnimation { proxy.scrollTo(count - 1, anchor: .bottom) }
                        }
                    }
                    if recorder.state == .recording {
                        Text("Live preview — the saved transcript is rebuilt at full quality when you stop.")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                } else if recorder.state == .recording {
                    Text("Listening… transcript appears every few seconds.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func timeString(_ t: TimeInterval) -> String {
        let s = Int(t)
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// Stable tint per speaker, shared by the transcript chips and the
/// talk-time bars in the meeting list.
func speakerTint(_ speaker: String) -> Color {
    switch speaker {
    case "Me": MurmurTheme.accent
    case "Them", "Them 1": .blue
    case "Them 2": .orange
    case "Them 3": .purple
    default: .teal
    }
}

/// One speaker turn: timestamp, a speaker chip, and what they said. Each
/// diarized remote voice gets its own stable tint.
private struct TurnLine: View {
    let turn: SpeakerTurn

    private var chipTint: Color { speakerTint(turn.speaker) }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            Text(SpeakerTurn.timestamp(turn.start))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.tertiary)
                .frame(width: 44, alignment: .trailing)
            Text(turn.speaker)
                .font(.caption2.weight(.bold))
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Capsule().fill(chipTint.opacity(0.13)))
                .foregroundStyle(chipTint)
                .frame(width: 58, alignment: .leading)
            Text(turn.text)
                .font(.system(.callout, design: .rounded))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct MeetingRow: View {
    let meeting: Meeting

    var body: some View {
        HStack(spacing: 10) {
            // Calendar tile: the list scans by date, so make the date visual.
            VStack(spacing: -1) {
                Text(meeting.startedAt, format: .dateTime.day())
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .foregroundStyle(MurmurTheme.accent)
                Text(meeting.startedAt.formatted(.dateTime.month(.abbreviated)).uppercased())
                    .font(.system(size: 8, weight: .bold))
                    .kerning(0.8)
                    .foregroundStyle(.secondary)
            }
            .frame(width: 38, height: 38)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(MurmurTheme.accent.opacity(0.10))
            )
            VStack(alignment: .leading, spacing: 3) {
                Text(meeting.title)
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text(meeting.startedAt, format: .dateTime.hour().minute())
                    Text("·")
                    Text(durationString(meeting.duration))
                    Text("·")
                    Text("\(meeting.wordCount) words")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                if shares.count >= 2 {
                    TalkTimeBar(shares: shares)
                        .padding(.top, 1)
                }
            }
        }
        .padding(.vertical, 4)
    }

    /// Word share per speaker, in first-appearance order — the meeting's
    /// fingerprint at a glance.
    private var shares: [(speaker: String, fraction: Double)] {
        guard let turns = meeting.turns, !turns.isEmpty else { return [] }
        var counts: [String: Int] = [:]
        var order: [String] = []
        for turn in turns {
            let words = turn.text.split(whereSeparator: { $0.isWhitespace }).count
            if counts[turn.speaker] == nil { order.append(turn.speaker) }
            counts[turn.speaker, default: 0] += words
        }
        let total = counts.values.reduce(0, +)
        guard total > 0 else { return [] }
        return order.map { ($0, Double(counts[$0] ?? 0) / Double(total)) }
    }

    private func durationString(_ t: TimeInterval) -> String {
        let s = Int(t)
        return s >= 60 ? "\(s / 60)m \(s % 60)s" : "\(s)s"
    }
}

/// A thin who-talked-how-much bar: one tinted segment per speaker.
private struct TalkTimeBar: View {
    let shares: [(speaker: String, fraction: Double)]

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 1.5) {
                ForEach(shares, id: \.speaker) { share in
                    Capsule()
                        .fill(speakerTint(share.speaker).opacity(0.75))
                        .frame(width: max(3, (geo.size.width - CGFloat(shares.count - 1) * 1.5) * share.fraction))
                }
            }
        }
        .frame(height: 3.5)
        .help(shares.map {
            "\($0.speaker) \(Int(($0.fraction * 100).rounded()))%"
        }.joined(separator: " · "))
    }
}

private struct MeetingDetailView: View {
    let meeting: Meeting
    @ObservedObject var store: MeetingStore
    @State private var title: String = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline) {
                    TextField("Title", text: $title)
                        .textFieldStyle(.plain)
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                        .onSubmit { saveTitle() }
                    Spacer()
                    Button {
                        copyToClipboard(meeting)
                    } label: {
                        Label("Copy all", systemImage: "doc.on.doc")
                            .font(.caption.weight(.semibold))
                    }
                    Button(role: .destructive) {
                        store.delete(meeting)
                    } label: {
                        Image(systemName: "trash")
                            .font(.caption.weight(.semibold))
                    }
                    .help("Delete meeting")
                }

                Text(meeting.startedAt, format: .dateTime.weekday(.wide).month().day().hour().minute())
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.top, -8)

                if let summary = meeting.summary, !summary.isEmpty {
                    MurmurCard {
                        VStack(alignment: .leading, spacing: 8) {
                            StatLabel(text: "Summary")
                            Text(summary)
                                .font(.system(.body, design: .rounded))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }

                if !meeting.actionItems.isEmpty {
                    MurmurCard {
                        VStack(alignment: .leading, spacing: 9) {
                            StatLabel(text: "Action items")
                            ForEach(Array(meeting.actionItems.enumerated()), id: \.offset) { _, item in
                                HStack(alignment: .top, spacing: 9) {
                                    Image(systemName: "circle")
                                        .font(.caption2)
                                        .foregroundStyle(MurmurTheme.accent)
                                        .padding(.top, 4)
                                    Text(item).textSelection(.enabled)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }

                MurmurCard {
                    VStack(alignment: .leading, spacing: 10) {
                        StatLabel(text: "Transcript")
                        if let turns = meeting.turns, !turns.isEmpty {
                            ForEach(Array(turns.enumerated()), id: \.offset) { _, turn in
                                TurnLine(turn: turn)
                            }
                        } else {
                            Text(meeting.transcript.isEmpty ? "(no transcript)" : meeting.transcript)
                                .font(.callout)
                                .foregroundStyle(meeting.transcript.isEmpty ? .secondary : .primary)
                                .textSelection(.enabled)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(maxWidth: MurmurLayout.contentWidth, alignment: .leading)
            .padding(MurmurLayout.pagePadding)
            .frame(maxWidth: .infinity)
        }
        .onAppear { title = meeting.title }
        .onChange(of: meeting.id) { _, _ in title = meeting.title }
    }

    private func saveTitle() {
        var updated = meeting
        updated.title = title.isEmpty ? meeting.title : title
        store.save(updated)
    }

    private func copyToClipboard(_ meeting: Meeting) {
        var parts = [meeting.title]
        if let summary = meeting.summary { parts.append("\nSummary:\n" + summary) }
        if !meeting.actionItems.isEmpty {
            parts.append("\nAction items:\n" + meeting.actionItems.map { "- \($0)" }.joined(separator: "\n"))
        }
        parts.append("\nTranscript:\n" + meeting.transcript)
        let text = parts.joined(separator: "\n")
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }
}
