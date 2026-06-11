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

func synthesize(_ text: String, voice: String? = nil) throws -> [Float] {
    let url = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("bench-\(UUID().uuidString).wav")
    defer { try? FileManager.default.removeItem(at: url) }

    let say = Process()
    say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
    var args = ["-o", url.path, "--data-format=LEI16@22050"]
    if let voice { args += ["-v", voice] }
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

print()
if failures == 0 { print("PASS — accurate and rejecting bleed"); exit(0) }
print("FAIL — \(failures) check(s) below bar"); exit(1)
