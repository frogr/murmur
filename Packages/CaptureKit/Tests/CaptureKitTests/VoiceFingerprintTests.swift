import Foundation
import Testing
@testable import CaptureKit

struct VoiceFingerprintTests {
    static let sr = 16_000.0

    /// A crude synthetic "voice": harmonic series at `f0` with a spectral
    /// tilt and one emphasized formant region — enough spectral identity for
    /// fingerprints to tell two of them apart, like two people on a call.
    static func voice(
        f0: Float, tilt: Float, formant: Float, seconds: Double, phase: Float = 0
    ) -> [Float] {
        let n = Int(seconds * sr)
        let harmonics = Int(4000 / f0)
        var out = [Float](repeating: 0, count: n)
        for k in 1...harmonics {
            let freq = f0 * Float(k)
            let formantBoost = 1 + 2.5 * expf(-powf((freq - formant) / 350, 2))
            let amplitude = expf(-tilt * Float(k)) * formantBoost
            for i in 0..<n {
                let t = Float(i) / Float(sr)
                out[i] += amplitude * sinf(2 * .pi * freq * t + phase * Float(k))
            }
        }
        // Normalize to a speech-like level.
        let peak = out.map(abs).max() ?? 1
        return out.map { $0 / peak * 0.3 }
    }

    static let lowVoiceA = voice(f0: 120, tilt: 0.25, formant: 600, seconds: 1.5)
    static let lowVoiceA2 = voice(f0: 124, tilt: 0.25, formant: 620, seconds: 1.5, phase: 0.7)
    static let highVoiceB = voice(f0: 230, tilt: 0.12, formant: 1800, seconds: 1.5)
    static let highVoiceB2 = voice(f0: 226, tilt: 0.12, formant: 1750, seconds: 1.5, phase: 1.3)

    @Test func sameVoiceIsCloserThanDifferentVoice() throws {
        let a1 = try #require(VoiceFingerprint.extract(from: Self.lowVoiceA, sampleRate: Self.sr))
        let a2 = try #require(VoiceFingerprint.extract(from: Self.lowVoiceA2, sampleRate: Self.sr))
        let b = try #require(VoiceFingerprint.extract(from: Self.highVoiceB, sampleRate: Self.sr))
        #expect(a1.distance(to: a2) < a1.distance(to: b))
    }

    @Test func clusteringSeparatesTwoVoices() throws {
        let prints = try [Self.lowVoiceA, Self.lowVoiceA2, Self.highVoiceB, Self.highVoiceB2].map {
            try #require(VoiceFingerprint.extract(from: $0, sampleRate: Self.sr))
        }
        let labels = SpeakerClusterer.cluster(prints)
        #expect(labels[0] == labels[1])
        #expect(labels[2] == labels[3])
        #expect(labels[0] != labels[2])
    }

    @Test func clusteringKeepsOneVoiceTogether() throws {
        let segments = [
            Self.lowVoiceA, Self.lowVoiceA2,
            Self.voice(f0: 118, tilt: 0.26, formant: 580, seconds: 1.5, phase: 2.1),
        ]
        let prints = try segments.map {
            try #require(VoiceFingerprint.extract(from: $0, sampleRate: Self.sr))
        }
        let labels = SpeakerClusterer.cluster(prints)
        #expect(Set(labels).count == 1)
    }

    @Test func tooShortAudioYieldsNoFingerprint() {
        let blip = Self.voice(f0: 120, tilt: 0.25, formant: 600, seconds: 0.2)
        #expect(VoiceFingerprint.extract(from: blip, sampleRate: Self.sr) == nil)
    }

    @Test func silenceYieldsNoFingerprint() {
        let silence = [Float](repeating: 0, count: Int(2 * Self.sr))
        #expect(VoiceFingerprint.extract(from: silence, sampleRate: Self.sr) == nil)
    }
}
