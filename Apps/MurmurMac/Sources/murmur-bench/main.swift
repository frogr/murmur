// Headless accuracy + bleed-rejection benchmark. Synthesizes a battery of
// recordings with `say`, runs them through the REAL pipeline (WhisperKit +
// EchoCanceller), and reports word error rate (WER) and how well speaker bleed
// is rejected. Downloads the default model on first run (large-v3-turbo, ~1.6GB).
//
//   swift run -c release murmur-bench
//
// Exit code is nonzero if accuracy or bleed-rejection thresholds aren't met.
import AVFoundation
import CaptureKit
import Foundation
import MurmurCore
import RefineKit
import TranscribeKit

// MARK: - Audio helpers

func synthesize(_ text: String, voice: String? = nil, rate: Int? = nil) throws -> [Float] {
    let url = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("bench-\(UUID().uuidString).wav")
    defer { try? FileManager.default.removeItem(at: url) }

    let say = Process()
    say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
    var args = ["-o", url.path, "--data-format=LEI16@22050"]
    if let voice { args += ["-v", voice] }
    if let rate { args += ["-r", "\(rate)"] }
    args.append(text)
    say.arguments = args
    try say.run()
    say.waitUntilExit()

    let file = try AVAudioFile(forReading: url)
    guard let target = AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false
    ), let converter = AVAudioConverter(from: file.processingFormat, to: target),
       let inBuffer = AVAudioPCMBuffer(
        pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)
       ) else { throw BenchError.audio }
    try file.read(into: inBuffer)

    let cap = AVAudioFrameCount(Double(inBuffer.frameLength) * 16_000 / file.processingFormat.sampleRate) + 64
    guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: cap) else { throw BenchError.audio }
    var fed = false
    converter.convert(to: out, error: nil) { _, status in
        if fed { status.pointee = .endOfStream; return nil }
        fed = true; status.pointee = .haveData; return inBuffer
    }
    return Array(UnsafeBufferPointer(start: out.floatChannelData![0], count: Int(out.frameLength)))
}

enum BenchError: Error { case audio }

/// mic = near-end voice + a delayed, attenuated copy of the bleed (the echo).
func mix(voice: [Float], bleed: [Float], gain: Float, delay: Int) -> [Float] {
    let n = max(voice.count, bleed.count + delay)
    var mic = [Float](repeating: 0, count: n)
    for i in 0..<n {
        if i < voice.count { mic[i] += voice[i] }
        let j = i - delay
        if j >= 0 && j < bleed.count { mic[i] += gain * bleed[j] }
    }
    return mic
}

// MARK: - Scoring

func tokens(_ s: String) -> [String] {
    s.lowercased()
        .components(separatedBy: CharacterSet.alphanumerics.inverted)
        .filter { !$0.isEmpty }
}

/// Word error rate: Levenshtein distance over word tokens / reference length.
func wer(reference: String, hypothesis: String) -> Double {
    let r = tokens(reference), h = tokens(hypothesis)
    guard !r.isEmpty else { return h.isEmpty ? 0 : 1 }
    var prev = Array(0...h.count)
    var curr = [Int](repeating: 0, count: h.count + 1)
    for i in 1...r.count {
        curr[0] = i
        for j in 1...max(h.count, 1) where h.count > 0 {
            let cost = r[i - 1] == h[j - 1] ? 0 : 1
            curr[j] = min(prev[j] + 1, curr[j - 1] + 1, prev[j - 1] + cost)
        }
        swap(&prev, &curr)
    }
    return Double(prev[h.count]) / Double(r.count)
}

func keywordHits(_ keywords: [String], in text: String) -> Int {
    let t = Set(tokens(text))
    return keywords.filter { t.contains($0) }.count
}

// MARK: - Pipeline

let transcriber = WhisperKitTranscriber()
let variant = WhisperModelCatalog.defaultVariant.name
if !WhisperModelCatalog.isDownloaded(variant) {
    print("downloading \(variant)… (one time)")
    try await transcriber.download(variant: variant) { _ in }
}
print("model: \(variant)\n")

func transcribe(_ samples: [Float]) async throws -> String {
    let raw = try await transcriber.transcribe(samples: samples, sampleRate: 16_000)
    return await RefinerChain([RuleRefiner()]).refine(raw.text)
}

var failures = 0

// 1. Accuracy battery -------------------------------------------------------
print("── Accuracy ──")
let sentences = [
    "the weather today is sunny with a gentle breeze",
    "please remember to send the report before lunch",
    "our team is making great progress on the new design",
    "i really enjoyed the conversation we had yesterday",
    "let us schedule a quick call to discuss the roadmap"
]
var werTotal = 0.0
for s in sentences {
    let out = try await transcribe(try synthesize(s))
    let e = wer(reference: s, hypothesis: out)
    werTotal += e
    print(String(format: "  WER %5.1f%%  | %@", e * 100, out))
}
let avgWER = werTotal / Double(sentences.count)
print(String(format: "  average WER: %.1f%%\n", avgWER * 100))
if avgWER > 0.20 { print("  ✗ accuracy below bar (>20%% WER)"); failures += 1 }

// 1b. Stress accuracy --------------------------------------------------------
// Adversarial, not sunny-day: noise on the mic, fast speech, number-dense
// content. This is where transcription quality claims earn their keep.
print("── Stress accuracy ──")

func addNoise(_ samples: [Float], snrDB: Float, seed: UInt64 = 99) -> [Float] {
    var voiceEnergy: Float = 0
    for s in samples { voiceEnergy += s * s }
    let voiceRMS = sqrtf(voiceEnergy / Float(max(samples.count, 1)))
    let noiseRMS = voiceRMS / powf(10, snrDB / 20)
    var state = seed
    return samples.map { sample in
        state = state &* 6364136223846793005 &+ 1442695040888963407
        let r = Float(Int32(truncatingIfNeeded: state >> 32)) / Float(Int32.max)
        return sample + r * noiseRMS * 1.732 // uniform → matching RMS
    }
}

let stressCases: [(name: String, reference: String, audio: [Float])] = try {
    let numbers = "the meeting moved from 3:30 to 4:15 on november 12 and the budget grew by 12%"
    let plain = "please remember to send the report before lunch"
    return [
        ("noisy (10 dB SNR)", plain, addNoise(try synthesize(plain), snrDB: 10)),
        ("fast speech", plain, try synthesize(plain, rate: 230)),
        ("numbers + dates", numbers, try synthesize(numbers)),
    ]
}()

var stressTotal = 0.0
for c in stressCases {
    let out = try await transcribe(c.audio)
    let e = wer(reference: c.reference, hypothesis: out)
    stressTotal += e
    print(String(format: "  WER %5.1f%%  | %-18@ | %@", e * 100, c.name as NSString, out))
}
let stressWER = stressTotal / Double(stressCases.count)
print(String(format: "  average stress WER: %.1f%%\n", stressWER * 100))
if stressWER > 0.25 { print("  ✗ stress accuracy below bar (>25%% WER)"); failures += 1 }

// 2. Bleed rejection --------------------------------------------------------
print("── Speaker-bleed rejection ──")
let voiceText = "let us review the budget before the call begins"
let bleedText = "breaking news the championship game ended in dramatic fashion"
let bleedKeywords = ["breaking", "news", "championship", "game", "dramatic", "fashion"]

let voice = try synthesize(voiceText)
let bleed = try synthesize(bleedText, voice: "Daniel") // a distinct voice
let mic = mix(voice: voice, bleed: bleed, gain: 0.6, delay: 800)

let dirty = try await transcribe(mic)
let cleaned = EchoCanceller.cancel(mic: mic, reference: bleed, sampleRate: 16_000)
let clean = try await transcribe(cleaned)

let dirtyHits = keywordHits(bleedKeywords, in: dirty)
let cleanHits = keywordHits(bleedKeywords, in: clean)
print("  mic+bleed, no cancel : \(dirty)")
print("    bleed words present: \(dirtyHits)/\(bleedKeywords.count)")
print("  after cancellation   : \(clean)")
print("    bleed words present: \(cleanHits)/\(bleedKeywords.count)")
let voiceWER = wer(reference: voiceText, hypothesis: clean)
print(String(format: "    voice WER after cancel: %.1f%%", voiceWER * 100))

if cleanHits >= dirtyHits, dirtyHits > 0 {
    print("  ✗ cancellation did not reduce bleed"); failures += 1
}
if voiceWER > 0.34 { print("  ✗ voice not preserved through cancellation"); failures += 1 }

// 3. Meeting attribution ----------------------------------------------------
// Mirrors the meeting recorder's final pass: stream echo cancellation,
// timestamped per-channel decode, waveform echo arbitration, dedup,
// interleave — scored on whether words land on the right speaker.
print("── Meeting attribution (Me vs Them, two remote voices) ──")
let meAText = "i think we should focus on the quarterly numbers first"
let themTalkText = "the marketing campaign exceeded all of our expectations this month"
let them2Text = "i agree and i can have the slides ready by thursday afternoon"
let meBText = "great then let us finalize the budget on friday"
let meKeywords = ["quarterly", "numbers", "finalize", "budget", "friday"]
let themKeywords = ["marketing", "campaign", "exceeded", "expectations"]
let them2Keywords = ["slides", "ready", "thursday", "afternoon"]

let meA = try synthesize(meAText)
let themVoice = try synthesize(themTalkText, voice: "Daniel")
let them2Voice = try synthesize(them2Text, voice: "Flo (English (UK))")
let meB = try synthesize(meBText)

let sr = 16_000
let gapSamples = [Float](repeating: 0, count: sr)
// The remote side: two different people on the call, back to back.
let remote = themVoice + gapSamples + them2Voice
// System channel: silent while I speak, then the remote voices.
var sysChan = [Float](repeating: 0, count: meA.count + gapSamples.count) + remote
// Mic channel: my voice, then the speakers' echo of the remote voices
// (attenuated + delayed), then me again.
var micChan = meA + gapSamples
micChan += mix(
    voice: [Float](repeating: 0, count: remote.count),
    bleed: remote, gain: 0.5, delay: 900
)
micChan += gapSamples + meB
let total = max(micChan.count, sysChan.count)
micChan += [Float](repeating: 0, count: total - micChan.count)
sysChan += [Float](repeating: 0, count: total - sysChan.count)

var meetingParams = EchoCanceller.Parameters()
meetingParams.maxDelaySeconds = 0.2
let meetingStream = EchoCancellerStream(parameters: meetingParams)
let cleanedMic = meetingStream.process(
    mic: micChan, reference: sysChan, sampleRate: Double(sr)
)
print("  echo delay locked: \(meetingStream.lockedDelay.map(String.init) ?? "nil") (true 900)")

// Mirrors MeetingRecorder.transcribeTurns: voiced-region decode + stock
// hallucination filter + waveform echo arbitration.
func decodeTurns(
    _ samples: [Float], speaker: String,
    arbitration: (preEC: [Float], reference: [Float], delay: Int)? = nil
) async throws -> [SpeakerTurn] {
    var out: [SpeakerTurn] = []
    for region in VoiceActivityGate.voicedRegions(samples, sampleRate: 16_000) {
        let segments = try await transcriber.transcribeSegments(
            samples: Array(samples[region]), sampleRate: 16_000
        )
        let base = Double(region.lowerBound) / 16_000
        for segment in segments {
            if TranscriptSanitizer.isLikelyHallucination(segment.text) { continue }
            if let arb = arbitration {
                let lo = region.lowerBound + Int(segment.start * 16_000)
                let hi = region.lowerBound + Int(segment.end * 16_000)
                let corr = EchoCanceller.echoCorrelation(
                    mic: arb.preEC, reference: arb.reference, range: lo..<hi, delay: arb.delay
                )
                if corr >= 0.45 { continue }
            }
            out.append(SpeakerTurn(
                speaker: speaker, start: base + segment.start,
                end: base + segment.end, text: segment.text
            ))
        }
    }
    return out
}

var meetingEvents: [SpeakerTurn] = []
let gatedMic = VoiceActivityGate.gate(cleanedMic, sampleRate: Double(sr))
if let delay = meetingStream.lockedDelay {
    meetingEvents += try await decodeTurns(
        gatedMic, speaker: "Me", arbitration: (micChan, sysChan, delay)
    )
} else {
    meetingEvents += try await decodeTurns(gatedMic, speaker: "Me")
}
meetingEvents += try await decodeTurns(sysChan, speaker: "Them")

// Diarize the remote channel by voice fingerprint (mirrors MeetingRecorder).
var diarized = SpeakerTurn.dropEchoDuplicates(meetingEvents)
let themIdx = diarized.indices.filter { diarized[$0].speaker == "Them" }
var prints: [(index: Int, fp: VoiceFingerprint)] = []
for i in themIdx {
    let lo = max(0, Int(diarized[i].start * Double(sr)))
    let hi = min(sysChan.count, Int(diarized[i].end * Double(sr)))
    if hi > lo, let fp = VoiceFingerprint.extract(
        from: Array(sysChan[lo..<hi]), sampleRate: Double(sr)
    ) {
        prints.append((i, fp))
    }
}
if prints.count >= 2 {
    let labels = SpeakerClusterer.cluster(prints.map(\.fp))
    if Set(labels).count >= 2 {
        for (entry, label) in zip(prints, labels) {
            diarized[entry.index].speaker = "Them \(label + 1)"
        }
    }
}
let meetingTurns = SpeakerTurn.interleave(diarized)
for line in SpeakerTurn.renderTranscript(meetingTurns).split(separator: "\n") {
    print("  \(line)")
}
let meSide = meetingTurns.filter { $0.speaker == "Me" }.map(\.text).joined(separator: " ")
let themSide = meetingTurns.filter { $0.speaker.hasPrefix("Them") }.map(\.text).joined(separator: " ")
let echoLeak = keywordHits(themKeywords + them2Keywords, in: meSide)
let meHits = keywordHits(meKeywords, in: meSide)
let themHits = keywordHits(themKeywords + them2Keywords, in: themSide)
print("  them→Me echo leakage : \(echoLeak)/\(themKeywords.count + them2Keywords.count) (want 0)")
print("  my words on Me       : \(meHits)/\(meKeywords.count)")
print("  their words on Them  : \(themHits)/\(themKeywords.count + them2Keywords.count)")
if echoLeak > 0 { print("  ✗ remote speech attributed to Me"); failures += 1 }
if meHits < meKeywords.count - 1 { print("  ✗ user speech lost from Me"); failures += 1 }
if themHits < themKeywords.count + them2Keywords.count - 2 { print("  ✗ remote speech lost from Them"); failures += 1 }

// Voice separation: the two remote voices must land on different labels.
let speakersFor = { (keywords: [String]) -> Set<String> in
    Set(meetingTurns.filter { keywordHits(keywords, in: $0.text) > 0 }.map(\.speaker))
}
let voice1Speakers = speakersFor(themKeywords)
let voice2Speakers = speakersFor(them2Keywords)
print("  voice 1 labeled      : \(voice1Speakers.sorted().joined(separator: ", "))")
print("  voice 2 labeled      : \(voice2Speakers.sorted().joined(separator: ", "))")
if voice1Speakers.isEmpty || voice2Speakers.isEmpty
    || !voice1Speakers.isDisjoint(with: voice2Speakers) {
    print("  ✗ remote voices not separated"); failures += 1
}
print()

// 3b. Meeting attribution under room noise -----------------------------------
print("── Meeting attribution under room noise (~14 dB SNR) ──")
let noisyMic = addNoise(micChan, snrDB: 14, seed: 7)
let noisyStream = EchoCancellerStream(parameters: meetingParams)
let noisyCleaned = noisyStream.process(
    mic: noisyMic, reference: sysChan, sampleRate: Double(sr)
)
var noisyEvents: [SpeakerTurn] = []
let noisyGated = VoiceActivityGate.gate(noisyCleaned, sampleRate: Double(sr))
if let delay = noisyStream.lockedDelay {
    noisyEvents += try await decodeTurns(
        noisyGated, speaker: "Me", arbitration: (noisyMic, sysChan, delay)
    )
} else {
    noisyEvents += try await decodeTurns(noisyGated, speaker: "Me")
}
// The clean system channel is unchanged — reuse its decoded events.
noisyEvents += meetingEvents.filter { $0.speaker == "Them" }
let noisyTurns = SpeakerTurn.interleave(SpeakerTurn.dropEchoDuplicates(noisyEvents))
let noisyMe = noisyTurns.filter { $0.speaker == "Me" }.map(\.text).joined(separator: " ")
let noisyLeak = keywordHits(themKeywords + them2Keywords, in: noisyMe)
let noisyMeHits = keywordHits(meKeywords, in: noisyMe)
print("  them→Me leakage under noise : \(noisyLeak)/\(themKeywords.count + them2Keywords.count) (want ≤1)")
print("  my words on Me under noise  : \(noisyMeHits)/\(meKeywords.count)")
if noisyLeak > 1 { print("  ✗ noise broke echo rejection"); failures += 1 }
if noisyMeHits < meKeywords.count - 1 { print("  ✗ noise lost user speech"); failures += 1 }
print()

// 4. Latency ----------------------------------------------------------------
print("── Latency (decode time vs audio length) ──")
var latencyClip: [Float] = []
let latencySource = try synthesize(sentences.joined(separator: ". "))
while Double(latencyClip.count) / Double(sr) < 60 {
    latencyClip += latencySource + gapSamples
}
for seconds in [5.0, 15.0, 60.0] {
    let clip = Array(latencyClip.prefix(Int(seconds * Double(sr))))
    let started = Date()
    _ = try await transcriber.transcribe(samples: clip, sampleRate: Double(sr))
    let took = Date().timeIntervalSince(started)
    print(String(
        format: "  %4.0fs audio → %5.2fs decode (%.2fx real-time)",
        seconds, took, took / seconds
    ))
    if took > seconds * 0.5 {
        print("  ✗ decode slower than 0.5x real-time"); failures += 1
    }
}

// 5. Quality ceiling (informational) -----------------------------------------
// large-v3-turbo is the model class cloud dictation services run server-side;
// running the same stress battery through it shows the local quality ceiling
// available in Settings.
let turboVariant = "openai_whisper-large-v3-v20240930_turbo"
if WhisperModelCatalog.isDownloaded(turboVariant) {
    print("── Quality ceiling (large-v3-turbo, local) ──")
    let turbo = WhisperKitTranscriber(variant: turboVariant)
    var turboTotal = 0.0
    for c in stressCases {
        let raw = try await turbo.transcribe(samples: c.audio, sampleRate: 16_000)
        let out = await RefinerChain([RuleRefiner()]).refine(raw.text)
        let e = wer(reference: c.reference, hypothesis: out)
        turboTotal += e
        print(String(format: "  WER %5.1f%%  | %-18@ | %@", e * 100, c.name as NSString, out))
    }
    print(String(format: "  average stress WER (turbo): %.1f%%", turboTotal / Double(stressCases.count) * 100))
}

print()
if failures == 0 { print("PASS — accurate, attributing speakers, rejecting bleed, fast"); exit(0) }
print("FAIL — \(failures) check(s) below bar"); exit(1)
