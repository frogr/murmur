import Foundation
import Testing
@testable import CaptureKit

struct EchoCancellerStreamTests {
    static let sr = 16_000.0

    final class LCG {
        var s: UInt64
        init(_ seed: UInt64) { s = seed }
        func next() -> Float {
            s = s &* 6364136223846793005 &+ 1442695040888963407
            return Float(Int32(truncatingIfNeeded: s >> 32)) / Float(Int32.max)
        }
    }

    static func noise(_ count: Int, seed: UInt64 = 11, amplitude: Float = 0.3) -> [Float] {
        let g = LCG(seed)
        return (0..<count).map { _ in g.next() * amplitude }
    }

    /// Simple echo path: attenuated, delayed copy with a short 2-tap smear.
    static func echo(of reference: [Float], delay: Int, gain: Float = 0.7) -> [Float] {
        var out = [Float](repeating: 0, count: reference.count)
        for i in 0..<reference.count {
            let j = i - delay
            if j >= 0, j < reference.count { out[i] += gain * reference[j] }
            if j - 3 >= 0, j - 3 < reference.count { out[i] += gain * 0.35 * reference[j - 3] }
        }
        return out
    }

    static func energy(_ x: [Float]) -> Float { x.reduce(0) { $0 + $1 * $1 } }

    static func erle(mic: [Float], cleaned: [Float]) -> Float {
        10 * log10f(max(energy(mic), 1e-12) / max(energy(cleaned), 1e-12))
    }

    @Test func locksDelayWhenReferenceStartsSilent() {
        // Meetings usually open with the user talking: reference silent up
        // front. The estimator must anchor its window where the reference
        // has energy, not blindly at the start (where it found zero
        // correlation and never locked).
        let silence = [Float](repeating: 0, count: Int(6 * Self.sr))
        let voice = Self.noise(Int(5 * Self.sr), seed: 17)
        let ref = silence + voice + silence
        let mic = Self.echo(of: ref, delay: 900)
        let found = EchoCanceller.estimateDelay(mic: mic, reference: ref, lags: 0...3200)
        #expect(found != nil)
        if let found { #expect(abs(found - 900) < 8) }
    }

    @Test func estimatesNegativeDelay() {
        // Echo *leads* the reference slice (caller's alignment overshot):
        // mic[n] echoes reference[n + 1600], i.e. delay = -1600.
        let ref = Self.noise(Int(4 * Self.sr))
        let mic = Self.echo(of: ref, delay: -1600)
        let found = EchoCanceller.estimateDelay(mic: mic, reference: ref, lags: -3200...3200)
        #expect(found != nil)
        if let found { #expect(abs(found - (-1600)) < 8) }
    }

    @Test func weightsPersistAcrossChunks() {
        // Warm the stream on two 4s chunks, then hand both a warm stream and
        // a cold (zero-weight) filter the same short chunk — too short for a
        // cold filter to fully converge in. The carried-over weights must
        // cancel clearly deeper: that's the whole point of the stream (a
        // per-chunk restart leaked echo at the start of every meeting chunk).
        let warmLen = Int(4 * Self.sr)
        let shortLen = Int(0.3 * Self.sr)
        let ref = Self.noise(warmLen * 2 + shortLen, seed: 23)
        let mic = Self.echo(of: ref, delay: 480)

        var params = EchoCanceller.Parameters()
        params.maxDelaySeconds = 0.2
        let stream = EchoCancellerStream(parameters: params)
        for c in 0..<2 {
            let lo = c * warmLen, hi = lo + warmLen
            _ = stream.process(
                mic: Array(mic[lo..<hi]), reference: Array(ref[lo..<hi]),
                sampleRate: Self.sr
            )
        }

        let lo = warmLen * 2
        let shortMic = Array(mic[lo..<lo + shortLen])
        let shortRef = Array(ref[lo..<lo + shortLen])
        let warm = stream.process(mic: shortMic, reference: shortRef, sampleRate: Self.sr)
        let cold = EchoCanceller.nlms(
            mic: shortMic, reference: shortRef, delay: 480, parameters: params
        )
        let warmERLE = Self.erle(mic: shortMic, cleaned: warm)
        let coldERLE = Self.erle(mic: shortMic, cleaned: cold)
        #expect(warmERLE > coldERLE + 3)
        #expect(warmERLE > 10)
    }

    @Test func echoCorrelationDiscriminatesEchoFromSpeech() {
        let ref = Self.noise(Int(4 * Self.sr), seed: 31)
        let range = Int(Self.sr)..<Int(3 * Self.sr)

        // A quiet echo of the reference still correlates strongly…
        let echoMic = Self.echo(of: ref, delay: 800, gain: 0.3)
        let echoCorr = EchoCanceller.echoCorrelation(
            mic: echoMic, reference: ref, range: range, delay: 800
        )
        #expect(echoCorr > 0.5)

        // …while independent (genuine) speech doesn't.
        let speech = Self.noise(Int(4 * Self.sr), seed: 99, amplitude: 0.2)
        let speechCorr = EchoCanceller.echoCorrelation(
            mic: speech, reference: ref, range: range, delay: 800
        )
        #expect(speechCorr < 0.2)

        // Loud near-field voice with some echo underneath stays genuine.
        let voice = Self.noise(Int(4 * Self.sr), seed: 7, amplitude: 0.5)
        let doubleTalk = zip(voice, Self.echo(of: ref, delay: 800, gain: 0.15)).map(+)
        let dtCorr = EchoCanceller.echoCorrelation(
            mic: doubleTalk, reference: ref, range: range, delay: 800
        )
        #expect(dtCorr < 0.45)
    }

    @Test func tracksClockDriftAcrossChunks() {
        // The true delay shrinks chunk over chunk (clock drift between the
        // mic and system streams) — and in the direction the filter's tail
        // cannot represent. Without per-chunk lock refinement, cancellation
        // collapses by the third chunk; with it, ERLE must stay strong.
        let chunkLen = Int(4 * Self.sr)
        let delays = [800, 600, 400]
        var ref: [Float] = []
        var mic: [Float] = []
        for (c, delay) in delays.enumerated() {
            let r = Self.noise(chunkLen, seed: UInt64(40 + c))
            ref += r
            mic += Self.echo(of: r, delay: delay)
        }

        var params = EchoCanceller.Parameters()
        params.maxDelaySeconds = 0.2
        let stream = EchoCancellerStream(parameters: params)
        var lastERLE: Float = 0
        for c in 0..<3 {
            let lo = c * chunkLen, hi = lo + chunkLen
            let cleaned = stream.process(
                mic: Array(mic[lo..<hi]), reference: Array(ref[lo..<hi]),
                sampleRate: Self.sr
            )
            lastERLE = Self.erle(mic: Array(mic[lo..<hi]), cleaned: cleaned)
        }
        #expect(lastERLE > 8)
    }

    @Test func silentReferencePassesMicThrough() {
        let mic = Self.noise(Int(Self.sr), seed: 5, amplitude: 0.2)
        let stream = EchoCancellerStream()
        let out = stream.process(
            mic: mic, reference: [Float](repeating: 0, count: mic.count),
            sampleRate: Self.sr
        )
        #expect(out == mic)
    }
}
