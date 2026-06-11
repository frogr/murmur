import Accelerate
import Foundation

/// Compact spectral fingerprint of a stretch of speech — mean + spread of
/// MFCCs over its voiced frames. Same speaker ⇒ nearby fingerprints; the
/// distance is what lets meeting mode tell remote voices apart on the clean
/// system channel without any ML model. Pure DSP (vDSP), unit-tested with
/// synthetic voices.
public struct VoiceFingerprint: Sendable, Equatable {
    /// 13 MFCC means + 13 MFCC standard deviations, L2-normalized.
    public let vector: [Float]

    /// Cosine distance in [0, 2]; ~0 for the same voice.
    public func distance(to other: VoiceFingerprint) -> Float {
        var dot: Float = 0
        vDSP_dotpr(vector, 1, other.vector, 1, &dot, vDSP_Length(vector.count))
        return 1 - dot
    }

    /// Extracts a fingerprint from mono PCM. Returns nil when there's too
    /// little voiced audio to characterize (< ~0.6 s of frames).
    public static func extract(
        from samples: [Float], sampleRate: Double
    ) -> VoiceFingerprint? {
        let analyzer = MFCCAnalyzer.shared
        let mfccs = analyzer.frames(of: samples, sampleRate: sampleRate)
        guard mfccs.count >= 60 else { return nil }

        let dims = MFCCAnalyzer.coefficients
        var mean = [Float](repeating: 0, count: dims)
        var spread = [Float](repeating: 0, count: dims)
        for frame in mfccs {
            for d in 0..<dims { mean[d] += frame[d] }
        }
        for d in 0..<dims { mean[d] /= Float(mfccs.count) }
        for frame in mfccs {
            for d in 0..<dims {
                let diff = frame[d] - mean[d]
                spread[d] += diff * diff
            }
        }
        for d in 0..<dims { spread[d] = sqrtf(spread[d] / Float(mfccs.count)) }

        var vector = mean + spread
        var norm: Float = 0
        vDSP_svesq(vector, 1, &norm, vDSP_Length(vector.count))
        guard norm > 0 else { return nil }
        var scale = 1 / sqrtf(norm)
        vDSP_vsmul(vector, 1, &scale, &vector, 1, vDSP_Length(vector.count))
        return VoiceFingerprint(vector: vector)
    }
}

/// Frame-level MFCCs: 512-pt FFT (32 ms), 10 ms hop, 26-band mel filterbank,
/// DCT-II, coefficients 1…13 (c0 carries loudness, which is not identity).
/// Quiet frames are skipped so silence never dilutes the fingerprint.
final class MFCCAnalyzer: @unchecked Sendable {
    static let shared = MFCCAnalyzer()
    static let coefficients = 13

    private let fftSize = 512
    private let hop = 160
    private let melBands = 26
    private let minVoicedRMS: Float = 0.01

    private let fftSetup: FFTSetup
    private let window: [Float]
    /// melFilters[b] = (startBin, weights)
    private let melFilters: [(start: Int, weights: [Float])]
    /// DCT-II matrix rows for coefficients 1…13 over 26 mel bands.
    private let dctRows: [[Float]]

    private init() {
        fftSetup = vDSP_create_fftsetup(vDSP_Length(log2(Double(512)).rounded()), FFTRadix(kFFTRadix2))!
        var w = [Float](repeating: 0, count: fftSize)
        vDSP_hann_window(&w, vDSP_Length(fftSize), Int32(vDSP_HANN_NORM))
        window = w

        // Mel filterbank for 16 kHz audio over 257 power bins. (Locals, not
        // properties, inside the closures — capturing self pre-init is an
        // error.)
        func hzToMel(_ f: Double) -> Double { 2595 * log10(1 + f / 700) }
        func melToHz(_ m: Double) -> Double { 700 * (pow(10, m / 2595) - 1) }
        let sampleRate = 16_000.0
        let bands = 26
        let bins = 512 / 2 + 1
        let melLow = hzToMel(80), melHigh = hzToMel(7_600)
        let points = (0...bands + 1).map { i in
            melToHz(melLow + (melHigh - melLow) * Double(i) / Double(bands + 1))
        }
        let binOf = { (hz: Double) in Int(hz / (sampleRate / 2) * Double(bins - 1)) }
        var filters: [(Int, [Float])] = []
        for b in 1...melBands {
            let lo = binOf(points[b - 1]), mid = binOf(points[b]), hi = binOf(points[b + 1])
            var weights = [Float]()
            for bin in lo..<max(hi, lo + 1) {
                let value: Float
                if bin < mid {
                    value = mid > lo ? Float(bin - lo) / Float(mid - lo) : 1
                } else {
                    value = hi > mid ? Float(hi - bin) / Float(hi - mid) : 1
                }
                weights.append(max(0, value))
            }
            filters.append((lo, weights))
        }
        melFilters = filters

        var rows: [[Float]] = []
        for k in 1...Self.coefficients {
            var row = [Float](repeating: 0, count: melBands)
            for n in 0..<melBands {
                row[n] = cosf(Float.pi * Float(k) * (Float(n) + 0.5) / Float(melBands))
            }
            rows.append(row)
        }
        dctRows = rows
    }

    deinit { vDSP_destroy_fftsetup(fftSetup) }

    /// MFCC vectors for every sufficiently loud frame.
    func frames(of samples: [Float], sampleRate: Double) -> [[Float]] {
        guard sampleRate == 16_000, samples.count >= fftSize else { return [] }
        let bins = fftSize / 2 + 1
        var out: [[Float]] = []

        var real = [Float](repeating: 0, count: fftSize / 2)
        var imag = [Float](repeating: 0, count: fftSize / 2)
        var windowed = [Float](repeating: 0, count: fftSize)
        var power = [Float](repeating: 0, count: bins)

        var start = 0
        while start + fftSize <= samples.count {
            defer { start += hop }
            var rms: Float = 0
            samples.withUnsafeBufferPointer { buf in
                vDSP_rmsqv(buf.baseAddress! + start, 1, &rms, vDSP_Length(fftSize))
            }
            guard rms >= minVoicedRMS else { continue }

            samples.withUnsafeBufferPointer { buf in
                vDSP_vmul(buf.baseAddress! + start, 1, window, 1, &windowed, 1, vDSP_Length(fftSize))
            }
            real.withUnsafeMutableBufferPointer { realBuf in
                imag.withUnsafeMutableBufferPointer { imagBuf in
                    var split = DSPSplitComplex(realp: realBuf.baseAddress!, imagp: imagBuf.baseAddress!)
                    windowed.withUnsafeBytes { raw in
                        vDSP_ctoz(
                            raw.baseAddress!.assumingMemoryBound(to: DSPComplex.self), 2,
                            &split, 1, vDSP_Length(fftSize / 2)
                        )
                    }
                    vDSP_fft_zrip(fftSetup, &split, 1, vDSP_Length(log2(Double(fftSize)).rounded()), FFTDirection(FFT_FORWARD))
                    // Power spectrum (bins 0..fftSize/2).
                    power[0] = split.realp[0] * split.realp[0]
                    power[bins - 1] = split.imagp[0] * split.imagp[0]
                    for bin in 1..<(fftSize / 2) {
                        power[bin] = split.realp[bin] * split.realp[bin]
                            + split.imagp[bin] * split.imagp[bin]
                    }
                }
            }

            // Mel energies → log → DCT.
            var mel = [Float](repeating: 0, count: melBands)
            for (b, filter) in melFilters.enumerated() {
                var sum: Float = 0
                power.withUnsafeBufferPointer { buf in
                    vDSP_dotpr(buf.baseAddress! + filter.start, 1, filter.weights, 1, &sum, vDSP_Length(filter.weights.count))
                }
                mel[b] = logf(max(sum, 1e-10))
            }
            var mfcc = [Float](repeating: 0, count: Self.coefficients)
            for (k, row) in dctRows.enumerated() {
                vDSP_dotpr(mel, 1, row, 1, &mfcc[k], vDSP_Length(melBands))
            }
            out.append(mfcc)
        }
        return out
    }
}

/// Conservative agglomerative clustering over voice fingerprints. Returns a
/// cluster label per fingerprint. Merging stops once every remaining pair is
/// farther apart than `threshold` — so genuinely similar voices collapse to
/// one cluster (the safe failure: a single "Them") rather than splitting one
/// person in two.
public enum SpeakerClusterer {
    public static func cluster(
        _ fingerprints: [VoiceFingerprint],
        threshold: Float = 0.16,
        maxSpeakers: Int = 4
    ) -> [Int] {
        guard !fingerprints.isEmpty else { return [] }
        var clusters: [[Int]] = fingerprints.indices.map { [$0] }

        func linkage(_ a: [Int], _ b: [Int]) -> Float {
            var total: Float = 0
            for i in a {
                for j in b {
                    total += fingerprints[i].distance(to: fingerprints[j])
                }
            }
            return total / Float(a.count * b.count)
        }

        while clusters.count > 1 {
            var bestPair = (0, 1)
            var bestDistance = Float.greatestFiniteMagnitude
            for i in 0..<clusters.count {
                for j in (i + 1)..<clusters.count {
                    let d = linkage(clusters[i], clusters[j])
                    if d < bestDistance {
                        bestDistance = d
                        bestPair = (i, j)
                    }
                }
            }
            // Keep merging while pairs are close OR we still exceed the
            // speaker cap (the cap forces the nearest merge).
            if bestDistance > threshold && clusters.count <= maxSpeakers { break }
            clusters[bestPair.0] += clusters[bestPair.1]
            clusters.remove(at: bestPair.1)
        }

        // Stable labels in order of first appearance.
        var labels = [Int](repeating: 0, count: fingerprints.count)
        let ordered = clusters.sorted { ($0.min() ?? 0) < ($1.min() ?? 0) }
        for (label, members) in ordered.enumerated() {
            for index in members { labels[index] = label }
        }
        return labels
    }
}
