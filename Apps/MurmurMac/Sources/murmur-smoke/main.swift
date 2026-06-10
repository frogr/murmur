// Headless end-to-end pipeline check (GATE 1 machinery, minus mic/hotkey):
//   say → WAV → WhisperKit → RuleRefiner → DictionaryRefiner → assert.
// Downloads the base.en model on first run (~290 MB).
//   swift run murmur-smoke
import AVFoundation
import Foundation
import MurmurCore
import RefineKit
import TranscribeKit

func fail(_ message: String) -> Never {
    print("FAIL: \(message)")
    exit(1)
}

// 1. Synthesize a test utterance with the system voice.
let spoken = "um, so i think the wisper app is, uh, really great"
let audioURL = URL(fileURLWithPath: NSTemporaryDirectory())
    .appendingPathComponent("murmur-smoke-\(ProcessInfo.processInfo.processIdentifier).wav")
defer { try? FileManager.default.removeItem(at: audioURL) }

let say = Process()
say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
say.arguments = ["-o", audioURL.path, "--data-format=LEI16@22050", spoken]
try say.run()
say.waitUntilExit()
guard say.terminationStatus == 0 else { fail("say exited \(say.terminationStatus)") }

// 2. Load + downsample to 16 kHz mono Float32 (CaptureKit's output format).
let file = try AVAudioFile(forReading: audioURL)
guard let target = AVAudioFormat(
    commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false
), let converter = AVAudioConverter(from: file.processingFormat, to: target) else {
    fail("could not build converter")
}
guard let inBuffer = AVAudioPCMBuffer(
    pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)
) else { fail("could not allocate read buffer") }
try file.read(into: inBuffer)

let outCapacity = AVAudioFrameCount(Double(inBuffer.frameLength) * 16_000 / file.processingFormat.sampleRate) + 64
guard let outBuffer = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: outCapacity) else {
    fail("could not allocate out buffer")
}
var fed = false
var convertError: NSError?
converter.convert(to: outBuffer, error: &convertError) { _, status in
    if fed {
        status.pointee = .endOfStream
        return nil
    }
    fed = true
    status.pointee = .haveData
    return inBuffer
}
if let convertError { fail("conversion: \(convertError)") }
let samples = Array(UnsafeBufferPointer(
    start: outBuffer.floatChannelData![0], count: Int(outBuffer.frameLength)
))
print("audio: \(String(format: "%.1f", Double(samples.count) / 16_000))s synthesized")

// 3. Transcribe (downloading the default model first if needed).
let transcriber = WhisperKitTranscriber()
let variant = WhisperModelCatalog.defaultVariant.name
if !WhisperModelCatalog.isDownloaded(variant) {
    print("downloading \(variant)…")
    try await transcriber.download(variant: variant) { _ in }
}
let started = Date()
let raw = try await transcriber.transcribe(samples: samples, sampleRate: 16_000)
print("raw:     \(raw.text)")
print(String(format: "asr:     %.2fs (includes model load)", Date().timeIntervalSince(started)))

// 4. Refine: rules + a personal-dictionary correction (GATE 1's custom word).
let chain = RefinerChain([
    RuleRefiner(),
    // The GATE 1 use case: map what the ASR hears to the user's spelling.
    DictionaryRefiner(entries: [DictionaryEntry(pattern: "whisper", replacement: "Wispr")])
])
let refined = await chain.refine(raw.text)
print("refined: \(refined)")

// 5. Assertions.
let lower = refined.lowercased()
guard lower.contains("wispr") else { fail("dictionary word missing from output") }
guard !lower.contains("um") || lower.contains("umbrella") else { fail("filler 'um' survived") }
guard refined.first?.isUppercase == true else { fail("not capitalized") }
print("PASS")
exit(0)
