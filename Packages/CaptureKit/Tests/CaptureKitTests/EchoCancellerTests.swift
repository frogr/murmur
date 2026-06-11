import Foundation
import Testing
@testable import CaptureKit

struct EchoCancellerTests {
    static let sr = 16_000.0

    // Deterministic white noise in [-1, 1] (no Date/random allowed in tests).
    final class LCG {
        var s: UInt64
        init(_ seed: UInt64) { s = seed }
        func next() -> Float {
            s = s &* 6364136223846793005 &+ 1442695040888963407
            return Float(Int32(truncatingIfNeeded: s >> 32)) / Float(Int32.max)
        }
    }

    static func noise(_ count: Int, seed: UInt64 = 1, scale: Float = 0.4) -> [Float] {
        let g = LCG(seed)
        return (0..<count).map { _ in g.next() * scale }
    }

    /// Deterministic speech-like signal: a few voiced harmonics with a slow
    /// amplitude envelope, zero before `startsAt`.
    static func voice(_ count: Int, startsAt: Int = 0) -> [Float] {
        (0..<count).map { i in
            guard i >= startsAt else { return 0 }
            let t = Float(i) / Float(sr)
            let env = 0.5 * (1 - cosf(2 * .pi * 3 * t)) // 3 Hz syllable envelope
            let s = sinf(2 * .pi * 180 * t) + 0.5 * sinf(2 * .pi * 320 * t) + 0.3 * sinf(2 * .pi * 470 * t)
            return 0.35 * env * s
        }
    }

    /// echo[i] = sum of taps of reference delayed by `delay` (a tiny IR).
    static func echo(of reference: [Float], delay: Int) -> [Float] {
        let ir: [(Int, Float)] = [(0, 0.6), (7, 0.25), (23, 0.12)]
        var out = [Float](repeating: 0, count: reference.count)
        for i in 0..<reference.count {
            var acc: Float = 0
            for (lag, gain) in ir {
                let j = i - delay - lag
                if j >= 0 { acc += gain * reference[j] }
            }
            out[i] = acc
        }
        return out
    }

    static func erleDB(clean mic: ArraySlice<Float>, residual out: ArraySlice<Float>) -> Float {
        let em = EchoCanceller.energy(Array(mic))
        let eo = EchoCanceller.energy(Array(out))
        return 10 * log10f(max(em, 1e-12) / max(eo, 1e-12))
    }

    static func correlation(_ a: ArraySlice<Float>, _ b: ArraySlice<Float>) -> Float {
        let av = Array(a), bv = Array(b)
        var dot: Float = 0
        for i in 0..<min(av.count, bv.count) { dot += av[i] * bv[i] }
        let na = sqrtf(EchoCanceller.energy(av)), nb = sqrtf(EchoCanceller.energy(bv))
        return na > 0 && nb > 0 ? dot / (na * nb) : 0
    }

    // MARK: - Tests

    @Test func estimatesKnownDelay() {
        let n = 48_000
        let ref = Self.noise(n)
        let mic = Self.echo(of: ref, delay: 800)
        let d = EchoCanceller.estimateDelay(mic: mic, reference: ref, maxLag: 2_400)
        #expect(d != nil)
        if let d { #expect(abs(d - 800) <= 2) }
    }

    @Test func cancelsEchoWithNoNearEnd() {
        let n = 48_000
        let ref = Self.noise(n)
        let mic = Self.echo(of: ref, delay: 800)
        let out = EchoCanceller.cancel(mic: mic, reference: ref, sampleRate: Self.sr)
        // Measure on the last 0.5 s, after the filter has converged.
        let tail = (n - 8_000)..<n
        let erle = Self.erleDB(clean: mic[tail], residual: out[tail])
        #expect(erle > 12, "ERLE was \(erle) dB")
    }

    @Test func preservesVoiceDuringDoubleTalk() {
        let n = 48_000
        let half = n / 2
        let ref = Self.noise(n)
        let ech = Self.echo(of: ref, delay: 800)
        let vox = Self.voice(n, startsAt: half) // user speaks in the 2nd half
        let mic = zip(ech, vox).map(+)

        let out = EchoCanceller.cancel(mic: mic, reference: ref, sampleRate: Self.sr)

        // In the voice region the output should track the user's voice…
        let region = (half + 4_000)..<n
        let corr = Self.correlation(out[region], vox[region])
        #expect(corr > 0.8, "voice correlation was \(corr)")
        // …and the echo there should be substantially reduced.
        let erle = Self.erleDB(clean: ArraySlice(ech[region]), residual: zip(out[region], vox[region]).map(-)[...])
        #expect(erle > 6, "double-talk ERLE was \(erle) dB")
    }

    @Test func returnsMicUnchangedWhenReferenceSilent() {
        let n = 16_000
        let mic = Self.voice(n)
        let silent = [Float](repeating: 0, count: n)
        let out = EchoCanceller.cancel(mic: mic, reference: silent, sampleRate: Self.sr)
        #expect(out == mic)
    }

    @Test func returnsMicUnchangedWhenReferenceUncorrelated() {
        let n = 32_000
        let mic = Self.voice(n)
        let ref = Self.noise(n, seed: 999) // unrelated to the mic
        let out = EchoCanceller.cancel(mic: mic, reference: ref, sampleRate: Self.sr)
        // No real echo to cancel ⇒ voice should be essentially intact.
        #expect(Self.correlation(out[...], mic[...]) > 0.95)
    }
}
