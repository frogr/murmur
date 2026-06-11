import Accelerate
import Foundation

/// Offline acoustic echo cancellation for push-to-talk dictation.
///
/// Because we transcribe only after the user releases, we don't need fragile
/// real-time AEC — we have both complete buffers (the mic, and the system audio
/// that was playing, captured via ScreenCaptureKit) and can cancel in one pass.
/// We estimate the bulk delay between the played reference and its echo in the
/// mic, then run an NLMS adaptive filter to subtract the echo, freezing
/// adaptation while the user is actually speaking (double-talk) so their voice
/// is preserved. Crucially this never touches audio *output*, so nothing ducks.
///
/// Pure DSP, no I/O — unit-tested with synthetic voice+echo mixtures (ERLE and
/// voice-preservation assertions).
public enum EchoCanceller {
    public struct Parameters: Sendable {
        /// Adaptive filter length in taps (covers the residual echo tail after
        /// bulk-delay alignment). 1024 @ 16 kHz ≈ 64 ms.
        public var filterTaps: Int = 1024
        /// Max bulk delay to search for, in seconds (speaker + acoustic + input
        /// latency). 0.18 s is generous for built-in speakers/mic.
        public var maxDelaySeconds: Double = 0.18
        /// NLMS step size (0–2). Lower converges slower but to a deeper, less
        /// noisy cancellation (steady-state misadjustment ∝ stepSize). The
        /// coherence detector freezes adaptation during double-talk, so this is
        /// purely an echo-only convergence-depth knob.
        public var stepSize: Float = 0.4
        /// NLMS regularization, keeps the update stable when the reference is
        /// quiet.
        public var regularization: Float = 1e-3
        /// Double-talk detection block size in samples (~16 ms @ 16 kHz).
        public var dtdBlock: Int = 256
        /// Adapt only when the mic's correlation with the (delay-aligned)
        /// reference over a block is at least this — i.e. the block is
        /// echo-dominated. When the user speaks, their voice decorrelates the
        /// mic from the reference and adaptation freezes, preserving the voice.
        public var coherenceThreshold: Float = 0.55
        /// Skip cancellation entirely when the reference RMS is below this —
        /// nothing meaningful was playing, so there's no bleed to cancel (and
        /// we add zero latency to the common case).
        public var referenceSilenceRMS: Float = 0.003

        public init() {}
    }

    /// Returns the echo-cancelled mic. If there's no usable reference (silent,
    /// too short, or no detectable echo) the mic is returned unchanged, so this
    /// can never make dictation worse.
    public static func cancel(
        mic: [Float], reference: [Float], sampleRate: Double,
        parameters: Parameters = Parameters()
    ) -> [Float] {
        let n = mic.count
        guard n > 0, reference.count > 0 else { return mic }

        // Gate: only engage when the reference actually had audio playing.
        guard rms(reference) >= parameters.referenceSilenceRMS else { return mic }

        let maxLag = min(n / 2, Int(parameters.maxDelaySeconds * sampleRate))
        guard maxLag > 0 else { return mic }
        guard let delay = estimateDelay(mic: mic, reference: reference, maxLag: maxLag) else {
            return mic
        }

        return nlms(mic: mic, reference: reference, delay: delay, parameters: parameters)
    }

    // MARK: - Delay estimation

    /// Bulk delay D (in samples) such that the echo in `mic[n]` aligns with
    /// `reference[n - D]`, found by maximizing the normalized cross-correlation.
    /// Returns nil if no confident echo lag is found.
    static func estimateDelay(mic: [Float], reference: [Float], maxLag: Int) -> Int? {
        // Correlate over a window that fits for every candidate lag.
        let window = min(mic.count - maxLag, reference.count, Int(48_000))
        guard window > 1_000 else { return 0 }

        let refEnergy = energy(Array(reference[0..<window]))
        guard refEnergy > 0 else { return nil }

        var bestLag = 0
        var bestScore: Float = 0
        mic.withUnsafeBufferPointer { micPtr in
            reference.withUnsafeBufferPointer { refPtr in
                for lag in 0...maxLag {
                    var dot: Float = 0
                    vDSP_dotpr(micPtr.baseAddress! + lag, 1, refPtr.baseAddress!, 1, &dot, vDSP_Length(window))
                    let score = abs(dot)
                    if score > bestScore {
                        bestScore = score
                        bestLag = lag
                    }
                }
            }
        }

        // Confidence: normalized correlation against the mic window at the best
        // lag. Low confidence ⇒ no clear echo ⇒ don't cancel.
        let micEnergy = energy(Array(mic[bestLag..<bestLag + window]))
        guard micEnergy > 0 else { return nil }
        let normalized = bestScore / (sqrtf(micEnergy) * sqrtf(refEnergy))
        return normalized >= 0.1 ? bestLag : nil
    }

    // MARK: - NLMS adaptive filter

    static func nlms(
        mic: [Float], reference: [Float], delay: Int, parameters p: Parameters
    ) -> [Float] {
        let n = mic.count
        let taps = p.filterTaps

        // Reference aligned so refAligned[i] is the sample that echoes into
        // mic[i], with `taps-1` leading zeros so each filter window is a
        // contiguous slice.
        var refPadded = [Float](repeating: 0, count: n + taps - 1)
        for i in 0..<n {
            let j = i - delay
            if j >= 0 && j < reference.count {
                refPadded[i + taps - 1] = reference[j]
            }
        }

        var weights = [Float](repeating: 0, count: taps)
        var out = [Float](repeating: 0, count: n)
        let block = max(64, p.dtdBlock)

        mic.withUnsafeBufferPointer { micBuf in
            refPadded.withUnsafeBufferPointer { refBuf in
                weights.withUnsafeMutableBufferPointer { w in
                    let wPtr = w.baseAddress!
                    var i = 0
                    while i < n {
                        let blockLen = min(block, n - i)
                        // Double-talk detector: correlation of this block's mic
                        // with the delay-aligned reference (refAligned[k] is at
                        // refPadded[k + taps - 1]). High ⇒ echo-dominated ⇒ adapt.
                        let micSeg = micBuf.baseAddress! + i
                        let refSeg = refBuf.baseAddress! + i + taps - 1
                        var dot: Float = 0, em: Float = 0, er: Float = 0
                        vDSP_dotpr(micSeg, 1, refSeg, 1, &dot, vDSP_Length(blockLen))
                        vDSP_svesq(micSeg, 1, &em, vDSP_Length(blockLen))
                        vDSP_svesq(refSeg, 1, &er, vDSP_Length(blockLen))
                        let coherence = (em > 0 && er > 0) ? abs(dot) / sqrtf(em * er) : 0
                        let adapt = coherence >= p.coherenceThreshold

                        for k in i..<(i + blockLen) {
                            let slice = refBuf.baseAddress! + k // window [k, k+taps)
                            var yhat: Float = 0
                            vDSP_dotpr(wPtr, 1, slice, 1, &yhat, vDSP_Length(taps))
                            let e = mic[k] - yhat
                            out[k] = e
                            if adapt {
                                var norm: Float = 0
                                vDSP_dotpr(slice, 1, slice, 1, &norm, vDSP_Length(taps))
                                if norm > p.regularization {
                                    var factor = p.stepSize * e / (norm + p.regularization)
                                    vDSP_vsma(slice, 1, &factor, wPtr, 1, wPtr, 1, vDSP_Length(taps))
                                }
                            }
                        }
                        i += blockLen
                    }
                }
            }
        }
        return out
    }

    // MARK: - Helpers

    static func rms(_ x: [Float]) -> Float {
        guard !x.isEmpty else { return 0 }
        var r: Float = 0
        vDSP_rmsqv(x, 1, &r, vDSP_Length(x.count))
        return r
    }

    static func energy(_ x: [Float]) -> Float {
        guard !x.isEmpty else { return 0 }
        var e: Float = 0
        vDSP_svesq(x, 1, &e, vDSP_Length(x.count))
        return e
    }
}
