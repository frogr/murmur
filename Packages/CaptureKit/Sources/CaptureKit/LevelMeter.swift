import AVFoundation

/// Pure audio-level math, separated from the engine so it can be unit tested.
public enum LevelMeter {
    /// Root-mean-square of a sample block. 0 for empty input.
    public static func rms(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        let sumOfSquares = samples.reduce(Float(0)) { $0 + $1 * $1 }
        return (sumOfSquares / Float(samples.count)).squareRoot()
    }

    /// Maps an RMS value to a 0…1 display level on a dB scale.
    /// `floorDB` is the silence cutoff (values at/below map to 0; 0 dBFS maps to 1).
    public static func normalizedLevel(rms: Float, floorDB: Float = -50) -> Float {
        guard rms > 0, floorDB < 0 else { return 0 }
        let db = 20 * log10(rms)
        let clamped = max(floorDB, min(0, db))
        return (clamped - floorDB) / -floorDB
    }

    /// Convenience for tapping AVAudioEngine buffers (first channel).
    public static func rms(buffer: AVAudioPCMBuffer) -> Float {
        guard let data = buffer.floatChannelData, buffer.frameLength > 0 else { return 0 }
        let samples = Array(UnsafeBufferPointer(start: data[0], count: Int(buffer.frameLength)))
        return rms(samples)
    }
}
