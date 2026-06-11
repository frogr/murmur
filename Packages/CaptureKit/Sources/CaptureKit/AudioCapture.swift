import AVFoundation
import MurmurCore

/// Captures microphone audio via AVAudioEngine, downsampling on the fly to
/// 16 kHz mono Float32 (the format ASR engines want) and reporting display
/// levels to the UI.
public final class AudioCapture: @unchecked Sendable {
    /// A finished capture: mono samples at `sampleRate`.
    public struct Recording: Sendable {
        public let samples: [Float]
        public let sampleRate: Double

        public var duration: TimeInterval {
            sampleRate > 0 ? Double(samples.count) / sampleRate : 0
        }
    }

    public static let targetSampleRate: Double = 16_000

    /// Called on an internal queue with a 0…1 display level per buffer.
    public var levelHandler: (@Sendable (Float) -> Void)?

    public private(set) var isRunning = false

    private let engine = AVAudioEngine()
    private var converter: AVAudioConverter?
    private var samples: [Float] = []
    private let queue = DispatchQueue(label: "com.murmur.capture")
    private let log = Log.logger(category: "AudioCapture")

    public init() {}

    /// Preferred input device, applied on the next `start()`.
    public var preferredDeviceID: AudioDeviceID?

    /// Enables Apple's voice-processing IO on the input node: acoustic echo
    /// cancellation, noise suppression, and automatic gain control. AEC would
    /// subtract speaker output from the captured mic signal (killing system-
    /// audio bleed), BUT on a capture-only AVAudioEngine with no running output
    /// node to supply the echo reference, VPIO can deliver *silent* buffers —
    /// which Whisper then reports as "[BLANK_AUDIO]". So it's OFF by default
    /// until that's solved properly (needs the output node driven). Best-effort
    /// when enabled. See DECISIONS.md (2026-06-11 blank-audio regression).
    public var voiceProcessing = false

    public func start() throws {
        guard !isRunning else { return }
        queue.sync { samples.removeAll() }

        if let deviceID = preferredDeviceID {
            try? setInputDevice(deviceID)
        }

        let input = engine.inputNode
        if voiceProcessing, !input.isVoiceProcessingEnabled {
            do {
                try input.setVoiceProcessingEnabled(true)
                log.info("voice processing on (echo cancellation + noise suppression)")
            } catch {
                log.error("voice processing unavailable, using raw mic: \(error, privacy: .public)")
            }
        }
        let inputFormat = input.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
            throw CaptureError.noInputDevice
        }
        guard let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: Self.targetSampleRate,
            channels: 1,
            interleaved: false
        ), let converter = AVAudioConverter(from: inputFormat, to: targetFormat) else {
            throw CaptureError.formatUnsupported
        }
        self.converter = converter

        input.installTap(onBus: 0, bufferSize: 4096, format: inputFormat) { [weak self] buffer, _ in
            self?.process(buffer: buffer, target: targetFormat)
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw error
        }
        isRunning = true
        log.info("capture started (\(inputFormat.sampleRate, privacy: .public) Hz -> 16 kHz)")
    }

    @discardableResult
    public func stop() -> Recording {
        guard isRunning else { return Recording(samples: [], sampleRate: Self.targetSampleRate) }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        converter = nil
        isRunning = false
        let recording = queue.sync {
            Recording(samples: samples, sampleRate: Self.targetSampleRate)
        }
        log.info("capture stopped: \(recording.duration, format: .fixed(precision: 2), privacy: .public)s")
        return recording
    }

    /// A thread-safe snapshot of every sample captured so far, without
    /// stopping. Lets long-form recorders (meeting mode) transcribe
    /// incrementally while recording continues.
    public func snapshotSamples() -> [Float] {
        queue.sync { samples }
    }

    private func process(buffer: AVAudioPCMBuffer, target: AVAudioFormat) {
        levelHandler?(LevelMeter.normalizedLevel(rms: LevelMeter.rms(buffer: buffer)))

        guard let converter else { return }
        let ratio = target.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 32
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return }

        var consumed = false
        var conversionError: NSError?
        converter.convert(to: out, error: &conversionError) { _, status in
            if consumed {
                status.pointee = .noDataNow
                return nil
            }
            consumed = true
            status.pointee = .haveData
            return buffer
        }
        if let conversionError {
            log.error("conversion failed: \(conversionError, privacy: .public)")
            return
        }
        guard let channel = out.floatChannelData?[0], out.frameLength > 0 else { return }
        let chunk = Array(UnsafeBufferPointer(start: channel, count: Int(out.frameLength)))
        queue.async { [weak self] in
            self?.samples.append(contentsOf: chunk)
        }
    }

    /// Routes the engine's input AudioUnit to a specific device.
    public func setInputDevice(_ deviceID: AudioDeviceID) throws {
        guard let unit = engine.inputNode.audioUnit else { throw CaptureError.noInputDevice }
        var id = deviceID
        let status = AudioUnitSetProperty(
            unit,
            kAudioOutputUnitProperty_CurrentDevice,
            kAudioUnitScope_Global,
            0,
            &id,
            UInt32(MemoryLayout<AudioDeviceID>.size)
        )
        guard status == noErr else { throw CaptureError.deviceSelectionFailed(status) }
    }
}

public enum CaptureError: Error, Equatable {
    case noInputDevice
    case formatUnsupported
    case deviceSelectionFailed(OSStatus)
    case screenRecordingDenied
}
