import Foundation
import Testing
@testable import CaptureKit

struct VoiceActivityGateTests {
    static let sr = 16_000.0

    final class LCG {
        var s: UInt64
        init(_ seed: UInt64) { s = seed }
        func next() -> Float {
            s = s &* 6364136223846793005 &+ 1442695040888963407
            return Float(Int32(truncatingIfNeeded: s >> 32)) / Float(Int32.max)
        }
    }

    static func loudVoice(_ count: Int) -> [Float] {
        (0..<count).map { i in 0.25 * sinf(2 * .pi * 200 * Float(i) / Float(sr)) }
    }

    static func quietNoise(_ count: Int, seed: UInt64 = 7) -> [Float] {
        let g = LCG(seed)
        return (0..<count).map { _ in g.next() * 0.012 } // RMS ≈ 0.007
    }

    /// A near-field voice from a quiet/distant mic: speech below the gate's
    /// absolute floor, with silent pauses between phrases. Loud relative to
    /// the silence, so it clears the dynamic-range guard.
    static func quietVoice(_ count: Int) -> [Float] {
        (0..<count).map { i in 0.004 * sinf(2 * .pi * 200 * Float(i) / Float(sr)) }
    }

    static func energy(_ x: ArraySlice<Float>) -> Float { x.reduce(0) { $0 + $1 * $1 } }

    @Test func gatesQuietBackgroundButKeepsVoice() {
        let v = Int(0.4 * Self.sr), q = Int(1.0 * Self.sr)
        let samples = Self.loudVoice(v) + Self.quietNoise(q) + Self.loudVoice(v)
        let out = VoiceActivityGate.gate(samples, sampleRate: Self.sr)

        // Center of the quiet stretch (past hangover/lookback) is silenced.
        let center = v + q / 2
        #expect(abs(out[center]) < 1e-6)

        // The voice up front is preserved.
        let voiceEnergyIn = Self.energy(samples[0..<v])
        let voiceEnergyOut = Self.energy(out[0..<v])
        #expect(voiceEnergyOut > 0.9 * voiceEnergyIn)
    }

    @Test func leavesUniformQuietSignalUntouched() {
        // No loud component ⇒ can't tell quiet speech from background ⇒ no gate.
        let samples = Self.quietNoise(Int(1.0 * Self.sr))
        let out = VoiceActivityGate.gate(samples, sampleRate: Self.sr)
        #expect(out == samples)
    }

    @Test func keepsQuietVoiceBelowAbsoluteFloor() {
        // Regression: a quiet/distant mic whose speech sits under the absolute
        // floor, with pauses, used to be gated to total silence — the
        // transcriber then hallucinated over the whole take. The gate must
        // leave it (largely) intact rather than zero everything.
        let v = Int(0.6 * Self.sr), gap = Int(0.4 * Self.sr)
        let samples = Self.quietVoice(v)
            + [Float](repeating: 0, count: gap)
            + Self.quietVoice(v)
        let out = VoiceActivityGate.gate(samples, sampleRate: Self.sr)
        #expect(Self.energy(out[0..<v]) > 0.9 * Self.energy(samples[0..<v]))
    }

    @Test func containsVoiceTrueForLoudSpeech() {
        #expect(VoiceActivityGate.containsVoice(Self.loudVoice(Int(0.5 * Self.sr)), sampleRate: Self.sr))
    }

    @Test func containsVoiceFalseForQuietBackground() {
        #expect(!VoiceActivityGate.containsVoice(Self.quietNoise(Int(0.5 * Self.sr)), sampleRate: Self.sr))
    }

    @Test func containsVoiceFalseForSilence() {
        let silence = [Float](repeating: 0, count: Int(0.5 * Self.sr))
        #expect(!VoiceActivityGate.containsVoice(silence, sampleRate: Self.sr))
    }

    @Test func quietestCutLandsInThePause() {
        // 10s voice, 0.5s near-silence, 1.5s voice — the cut should land inside
        // the pause (which sits in the trailing 3s search window).
        let v1 = Self.loudVoice(Int(10.0 * Self.sr))
        let gap = Self.quietNoise(Int(0.5 * Self.sr)).map { $0 * 0.1 }
        let v2 = Self.loudVoice(Int(1.5 * Self.sr))
        let samples = v1 + gap + v2
        let cut = VoiceActivityGate.quietestCut(in: samples, sampleRate: Self.sr)
        #expect(cut >= v1.count)
        #expect(cut < v1.count + gap.count)
    }

    @Test func quietestCutTooShortReturnsCount() {
        let samples = Self.loudVoice(Int(0.05 * Self.sr))
        #expect(VoiceActivityGate.quietestCut(in: samples, sampleRate: Self.sr) == samples.count)
    }

    @Test func voicedRegionsFindSpeechAfterLeadingSilence() {
        let silence = [Float](repeating: 0, count: Int(6 * Self.sr))
        let voice = Self.loudVoice(Int(4 * Self.sr))
        let samples = silence + voice + silence
        let regions = VoiceActivityGate.voicedRegions(samples, sampleRate: Self.sr)
        #expect(regions.count == 1)
        if let region = regions.first {
            // Region covers the voice (with padding slack under half a second).
            #expect(abs(region.lowerBound - silence.count) < Int(0.5 * Self.sr))
            #expect(abs(region.upperBound - (silence.count + voice.count)) < Int(0.5 * Self.sr))
        }
    }

    @Test func voicedRegionsMergeShortGaps() {
        let voice = Self.loudVoice(Int(2 * Self.sr))
        let shortGap = [Float](repeating: 0, count: Int(0.5 * Self.sr))
        let samples = voice + shortGap + voice
        #expect(VoiceActivityGate.voicedRegions(samples, sampleRate: Self.sr).count == 1)
    }

    @Test func voicedRegionsSplitLongGaps() {
        let voice = Self.loudVoice(Int(2 * Self.sr))
        let longGap = [Float](repeating: 0, count: Int(3 * Self.sr))
        let samples = voice + longGap + voice
        #expect(VoiceActivityGate.voicedRegions(samples, sampleRate: Self.sr).count == 2)
    }

    @Test func voicedRegionsEmptyForSilence() {
        let silence = [Float](repeating: 0, count: Int(5 * Self.sr))
        #expect(VoiceActivityGate.voicedRegions(silence, sampleRate: Self.sr).isEmpty)
    }
}
