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
        estimateDelay(mic: mic, reference: reference, lags: 0...maxLag)
    }

    /// Like `estimateDelay(mic:reference:maxLag:)` but over an arbitrary lag
    /// range — negative lags mean the echo *leads* the reference slice (the
    /// caller's pre-alignment overshot).
    static func estimateDelay(
        mic: [Float], reference: [Float], lags: ClosedRange<Int>
    ) -> Int? {
        let maxAbs = max(abs(lags.lowerBound), abs(lags.upperBound))
        // Correlate over a window that fits for every candidate lag. Too
        // little overlap to judge: assume aligned if that's a candidate,
        // otherwise report no confident lag.
        let window = min(mic.count - maxAbs, reference.count - maxAbs, Int(48_000))
        guard window > 1_000 else { return lags.contains(0) ? 0 : nil }

        // Anchor the correlation window where the reference actually has
        // energy. Correlating the buffer start blindly fails whenever the
        // meeting opens with the mic side talking — silent reference there
        // means zero correlation and no lock, leaving the whole chunk
        // uncancelled and unarbitrated.
        var anchor = 0
        if reference.count > window {
            let step = 4_000
            var bestEnergy: Float = -1
            var position = 0
            let anchorLimit = min(
                reference.count - window,
                max(0, mic.count - window - max(0, lags.upperBound))
            )
            while position <= anchorLimit {
                var e: Float = 0
                reference.withUnsafeBufferPointer { buf in
                    vDSP_svesq(buf.baseAddress! + position, 1, &e, vDSP_Length(window))
                }
                if e > bestEnergy { bestEnergy = e; anchor = position }
                position += step
            }
        }

        var bestLag = 0
        var bestScore: Float = 0
        mic.withUnsafeBufferPointer { micPtr in
            reference.withUnsafeBufferPointer { refPtr in
                for lag in lags {
                    let micStart = anchor + max(lag, 0)
                    let refStart = anchor + max(-lag, 0)
                    guard micStart + window <= mic.count,
                          refStart + window <= reference.count else { continue }
                    var dot: Float = 0
                    vDSP_dotpr(
                        micPtr.baseAddress! + micStart, 1,
                        refPtr.baseAddress! + refStart, 1,
                        &dot, vDSP_Length(window)
                    )
                    let score = abs(dot)
                    if score > bestScore {
                        bestScore = score
                        bestLag = lag
                    }
                }
            }
        }

        // Confidence: normalized correlation at the best lag. Low confidence
        // ⇒ no clear echo ⇒ don't cancel.
        let micStart = anchor + max(bestLag, 0)
        let refStart = anchor + max(-bestLag, 0)
        guard micStart + window <= mic.count, refStart + window <= reference.count
        else { return nil }
        let micEnergy = energy(Array(mic[micStart..<micStart + window]))
        let refEnergy = energy(Array(reference[refStart..<refStart + window]))
        guard micEnergy > 0, refEnergy > 0 else { return nil }
        let normalized = bestScore / (sqrtf(micEnergy) * sqrtf(refEnergy))
        return normalized >= 0.1 ? bestLag : nil
    }

    // MARK: - NLMS adaptive filter

    static func nlms(
        mic: [Float], reference: [Float], delay: Int, parameters p: Parameters
    ) -> [Float] {
        var weights = [Float](repeating: 0, count: p.filterTaps)
        return nlms(mic: mic, reference: reference, delay: delay, parameters: p, weights: &weights)
    }

    /// NLMS with caller-owned weights, so long-form (meeting) capture can keep
    /// the converged filter across chunks instead of re-learning the room
    /// every few seconds — re-convergence is exactly where echo leaked.
    static func nlms(
        mic: [Float], reference: [Float], delay: Int, parameters p: Parameters,
        weights: inout [Float]
    ) -> [Float] {
        let n = mic.count
        let taps = p.filterTaps
        precondition(weights.count == taps, "weights must match filterTaps")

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

    /// Normalized correlation between `mic[range]` and the delay-aligned
    /// reference, searching ±`searchRadius` around `delay`. High ⇒ that
    /// stretch of the mic is the speakers' audio (echo), no matter how the
    /// ASR transcribed it — the discriminator that text comparison can't be
    /// (a degraded echo gets *misheard*, not repeated verbatim).
    public static func echoCorrelation(
        mic: [Float], reference: [Float], range: Range<Int>,
        delay: Int, searchRadius: Int = 320
    ) -> Float {
        let lo = max(0, range.lowerBound), hi = min(mic.count, range.upperBound)
        let length = hi - lo
        guard length > 256 else { return 0 }
        let micEnergy = mic[lo..<hi].reduce(0) { $0 + $1 * $1 }
        guard micEnergy > 0 else { return 0 }

        var best: Float = 0
        mic.withUnsafeBufferPointer { micPtr in
            reference.withUnsafeBufferPointer { refPtr in
                for lag in (delay - searchRadius)...(delay + searchRadius) {
                    let refStart = lo - lag
                    guard refStart >= 0, refStart + length <= reference.count else { continue }
                    var dot: Float = 0
                    vDSP_dotpr(
                        micPtr.baseAddress! + lo, 1,
                        refPtr.baseAddress! + refStart, 1,
                        &dot, vDSP_Length(length)
                    )
                    var refEnergy: Float = 0
                    vDSP_svesq(refPtr.baseAddress! + refStart, 1, &refEnergy, vDSP_Length(length))
                    guard refEnergy > 0 else { continue }
                    let normalized = abs(dot) / (sqrtf(micEnergy) * sqrtf(refEnergy))
                    if normalized > best { best = normalized }
                }
            }
        }
        return best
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

/// Streaming echo cancellation for long-form (meeting) capture.
///
/// `EchoCanceller.cancel` is one-shot: per 10-second meeting chunk that meant
/// (a) the filter re-converged from zero every chunk and (b) the first
/// `delay + filter length` of every chunk had no reference history to cancel
/// against — together, seconds of leaked echo per chunk. This wrapper keeps
/// the converged weights, the bulk-delay estimate, AND a reference-history
/// tail across chunks, so mid-meeting chunks cancel from their first sample.
///
/// Contract: chunks must be contiguous — each call's `reference` continues
/// exactly where the previous call's ended, aligned 1:1 with `mic` on a
/// shared timeline (the caller biases the alignment so the true delay is
/// positive). Falls back to the raw mic whenever there's no usable
/// reference, so it can never make a chunk worse.
///
/// Not thread-safe — feed it chunks serially (the recorder awaits each pass).
/// `@unchecked Sendable` so it can hop to a background task for the DSP.
public final class EchoCancellerStream: @unchecked Sendable {
    private var weights: [Float]
    /// Bulk delay relative to the chunk-aligned reference (no history).
    private var baseDelay: Int?
    /// Tail of previous chunks' reference — covers `maxDelay + taps` so the
    /// start of the next chunk has something to cancel against.
    private var history: [Float] = []
    /// Consecutive reference-active chunks where cancellation removed almost
    /// nothing — a sign the delay lock is wrong, not just double-talk.
    private var weakChunks = 0
    private let parameters: EchoCanceller.Parameters

    /// The locked chunk-relative delay, exposed so callers can align other
    /// echo measurements (per-segment correlation) to the same reference.
    public var lockedDelay: Int? { baseDelay }

    public init(parameters: EchoCanceller.Parameters = .init()) {
        self.parameters = parameters
        self.weights = [Float](repeating: 0, count: parameters.filterTaps)
    }

    public func process(
        mic: [Float], reference raw: [Float], sampleRate: Double
    ) -> [Float] {
        guard !mic.isEmpty else { return mic }
        // Normalize the reference to exactly the mic's span (zero-pad a
        // not-yet-filled tail) so cross-call contiguity holds.
        var reference = raw.count > mic.count ? Array(raw.prefix(mic.count)) : raw
        if reference.count < mic.count {
            reference += [Float](repeating: 0, count: mic.count - reference.count)
        }

        let h = history.count
        let combined = history + reference
        defer {
            let keep = Int(parameters.maxDelaySeconds * sampleRate) + parameters.filterTaps
            history = Array(combined.suffix(keep))
        }

        guard EchoCanceller.rms(reference) >= parameters.referenceSilenceRMS else {
            return mic
        }
        if baseDelay == nil {
            let maxLag = Int(parameters.maxDelaySeconds * sampleRate)
            // Need correlation-window headroom for a confident estimate;
            // short chunks just pass through until a long one arrives.
            guard mic.count > maxLag + 16_000 else { return mic }
            // Prepended history shifts the reference later in `combined`, so
            // a chunk-relative delay D appears as lag D - h here.
            guard let found = EchoCanceller.estimateDelay(
                mic: mic, reference: combined, lags: (-h)...(maxLag - h)
            ) else { return mic }
            baseDelay = found + h
        } else if mic.count > 48_000, let locked = baseDelay {
            // The mic and the system stream run on different hardware clocks,
            // so the true delay drifts a few ms per minute. Left alone, the
            // drift walks out of the filter's tail and cancellation quietly
            // degrades over the meeting. Re-refine the lock around its
            // current value every chunk; small shifts are absorbed by the
            // filter re-adapting.
            let radius = Int(0.05 * sampleRate)
            if let refined = EchoCanceller.estimateDelay(
                mic: mic, reference: combined,
                lags: (locked - radius - h)...(locked + radius - h)
            ) {
                baseDelay = refined + h
            }
        }
        guard let baseDelay else { return mic }
        let out = EchoCanceller.nlms(
            mic: mic, reference: combined, delay: baseDelay - h,
            parameters: parameters, weights: &weights
        )
        // Watchdog: if a loud reference keeps producing near-zero
        // cancellation, the delay lock is probably wrong (a bad first
        // estimate during music/double-talk) — drop it and re-estimate on
        // the next long chunk. Double-talk alone can look like this for one
        // chunk, hence the two-strike rule.
        if EchoCanceller.rms(reference) >= parameters.referenceSilenceRMS * 3 {
            let pre = EchoCanceller.energy(mic)
            let post = EchoCanceller.energy(out)
            if pre > 0, post > pre * 0.95 {
                weakChunks += 1
                if weakChunks >= 2 {
                    // The lock produced nothing, so the weights learned under
                    // it are useless too — restart clean.
                    self.baseDelay = nil
                    weights = [Float](repeating: 0, count: parameters.filterTaps)
                    weakChunks = 0
                }
            } else {
                weakChunks = 0
            }
        }
        return out
    }
}
