import Accelerate
import Foundation

/// Silences low-level background audio (quiet music/video bleeding in, room
/// hum) so the transcriber and the live preview only see the user's voice.
///
/// Keyed on the physics of a near-field mic: the user's voice is loud, bleed is
/// quiet. We estimate the noise floor, and only gate when there's a clear loud
/// component well above it — so a uniformly quiet recording (someone simply
/// speaking softly) is left untouched rather than clipped to silence.
///
/// Pure DSP, unit-tested with synthetic voice + quiet-background mixtures.
public enum VoiceActivityGate {
    public struct Parameters: Sendable {
        /// Analysis frame length.
        public var frameMS: Double = 20
        /// A frame is "voice" when its RMS exceeds the noise floor by this much.
        public var thresholdAboveFloorDB: Float = 9
        /// Hard minimum: frames quieter than this are always background.
        public var absoluteFloorRMS: Float = 0.006
        /// Keep this long after voice ends (don't clip word tails).
        public var hangoverMS: Double = 250
        /// Keep this long before voice onset (don't clip word starts).
        public var lookbackMS: Double = 120
        /// Only gate when the loudest frame is at least this far above the
        /// noise floor — i.e. there's a clear voice-vs-background separation.
        /// Below it the signal is uniform (quiet speech) and left untouched.
        public var minDynamicRangeDB: Float = 12
        /// A near-field voice produces frames at least this loud. Used by
        /// `containsVoice` to tell "the user is talking" from "only quiet
        /// background is playing".
        public var voiceMinPeakRMS: Float = 0.02

        public init() {}
    }

    /// Returns `samples` with background-only frames zeroed. Same length. If
    /// there's no clear voice/background separation, returns it unchanged.
    public static func gate(
        _ samples: [Float], sampleRate: Double, parameters p: Parameters = Parameters()
    ) -> [Float] {
        let frameLen = max(1, Int(p.frameMS * sampleRate / 1000))
        let frameCount = samples.count / frameLen
        guard frameCount >= 4 else { return samples }

        var rms = [Float](repeating: 0, count: frameCount)
        samples.withUnsafeBufferPointer { buf in
            for f in 0..<frameCount {
                var r: Float = 0
                vDSP_rmsqv(buf.baseAddress! + f * frameLen, 1, &r, vDSP_Length(frameLen))
                rms[f] = r
            }
        }

        let sorted = rms.sorted()
        let noiseFloor = max(sorted[Int(Double(frameCount) * 0.2)], 1e-6)
        let peak = max(sorted[frameCount - 1], 1e-6)

        // Only gate when there's a loud component clearly above the floor.
        guard 20 * log10f(peak / noiseFloor) >= p.minDynamicRangeDB else { return samples }

        let threshold = max(p.absoluteFloorRMS, noiseFloor * powf(10, p.thresholdAboveFloorDB / 20))
        let hang = Int(p.hangoverMS / p.frameMS)
        let look = Int(p.lookbackMS / p.frameMS)

        var voiced = [Bool](repeating: false, count: frameCount)
        for f in 0..<frameCount where rms[f] > threshold {
            let lo = max(0, f - look), hi = min(frameCount - 1, f + hang)
            for k in lo...hi { voiced[k] = true }
        }

        // Safety net: the gate strips quiet bleed while keeping a loud near-
        // field voice. If applying it would instead remove most of the signal's
        // energy, the "loud voice" premise was wrong — a quiet or distant mic
        // whose speech sits below `absoluteFloorRMS`, so every frame reads as
        // background. Gating that whole take to silence is exactly what makes
        // the transcriber hallucinate over a minute of real speech, so leave
        // the audio untouched instead.
        var voicedEnergy: Float = 0, totalEnergy: Float = 0
        for f in 0..<frameCount {
            let e = rms[f] * rms[f]
            totalEnergy += e
            if voiced[f] { voicedEnergy += e }
        }
        guard totalEnergy == 0 || voicedEnergy >= totalEnergy * 0.5 else { return samples }

        var out = samples
        for f in 0..<frameCount where !voiced[f] {
            let start = f * frameLen
            for i in start..<(start + frameLen) { out[i] = 0 }
        }
        return out
    }

    /// Contiguous sample ranges that contain audible audio, padded by the
    /// lookback/hangover margins, with nearby regions merged. Long-form
    /// transcription decodes these regions individually: Whisper's no-speech
    /// check skips an entire 30s window when it *starts* with silence (losing
    /// any speech later in the window), and decoding silence is where
    /// hallucinations come from — so neither silence nor the skip ever
    /// reaches the decoder.
    public static func voicedRegions(
        _ samples: [Float], sampleRate: Double, parameters p: Parameters = Parameters(),
        mergeGapSeconds: Double = 1.0, minRegionSeconds: Double = 0.3
    ) -> [Range<Int>] {
        let frameLen = max(1, Int(p.frameMS * sampleRate / 1000))
        let frameCount = samples.count / frameLen
        guard frameCount > 0 else { return [] }

        var rms = [Float](repeating: 0, count: frameCount)
        samples.withUnsafeBufferPointer { buf in
            for f in 0..<frameCount {
                vDSP_rmsqv(buf.baseAddress! + f * frameLen, 1, &rms[f], vDSP_Length(frameLen))
            }
        }

        let lead = Int(p.lookbackMS / p.frameMS)
        let tail = Int(p.hangoverMS / p.frameMS)
        var regions: [Range<Int>] = []
        var start: Int?
        for f in 0..<frameCount {
            if rms[f] > p.absoluteFloorRMS {
                if start == nil { start = max(0, f - lead) }
            } else if let s = start, f - tail > 0, rms[(max(0, f - tail))..<f].allSatisfy({ $0 <= p.absoluteFloorRMS }) {
                regions.append(s..<f)
                start = nil
            }
        }
        if let s = start { regions.append(s..<frameCount) }

        // Merge regions separated by short gaps, then drop blips.
        let mergeGap = Int(mergeGapSeconds * 1000 / p.frameMS)
        var merged: [Range<Int>] = []
        for region in regions {
            if let last = merged.last, region.lowerBound - last.upperBound <= mergeGap {
                merged[merged.count - 1] = last.lowerBound..<region.upperBound
            } else {
                merged.append(region)
            }
        }
        let minFrames = Int(minRegionSeconds * 1000 / p.frameMS)
        return merged
            .filter { $0.count >= minFrames }
            .map { ($0.lowerBound * frameLen)..<min(samples.count, $0.upperBound * frameLen) }
    }

    /// A frame-aligned index at the quietest stretch within the trailing
    /// `searchSeconds` of `samples` — a natural pause to split a long buffer
    /// at, so incremental transcription never cuts mid-word. Returns
    /// `samples.count` when the buffer is too short to search.
    public static func quietestCut(
        in samples: [Float], sampleRate: Double, searchSeconds: Double = 3.0,
        parameters p: Parameters = Parameters()
    ) -> Int {
        let frameLen = max(1, Int(p.frameMS * sampleRate / 1000))
        let frameCount = samples.count / frameLen
        let searchFrames = min(frameCount, max(2, Int(searchSeconds * 1000 / p.frameMS)))
        guard frameCount >= 4 else { return samples.count }
        var bestFrame = frameCount - 1
        var bestRMS = Float.greatestFiniteMagnitude
        samples.withUnsafeBufferPointer { buf in
            for f in (frameCount - searchFrames)..<frameCount {
                var r: Float = 0
                vDSP_rmsqv(buf.baseAddress! + f * frameLen, 1, &r, vDSP_Length(frameLen))
                if r < bestRMS { bestRMS = r; bestFrame = f }
            }
        }
        return bestFrame * frameLen
    }

    /// Whether `samples` contains a clearly loud (near-field) voice — used to
    /// decide if a live-preview chunk is worth transcribing, so quiet-only
    /// background never appears in the preview.
    public static func containsVoice(
        _ samples: [Float], sampleRate: Double, parameters p: Parameters = Parameters()
    ) -> Bool {
        let frameLen = max(1, Int(p.frameMS * sampleRate / 1000))
        let frameCount = samples.count / frameLen
        guard frameCount >= 1 else { return false }
        var peak: Float = 0
        samples.withUnsafeBufferPointer { buf in
            for f in 0..<frameCount {
                var r: Float = 0
                vDSP_rmsqv(buf.baseAddress! + f * frameLen, 1, &r, vDSP_Length(frameLen))
                if r > peak { peak = r }
            }
        }
        return peak >= p.voiceMinPeakRMS
    }
}
