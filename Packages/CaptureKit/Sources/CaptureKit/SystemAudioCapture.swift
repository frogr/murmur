import AVFoundation
import CoreGraphics
import MurmurCore
import ScreenCaptureKit
#if canImport(AppKit)
import AppKit
#endif

/// Screen Recording permission — required by ScreenCaptureKit to capture other
/// apps' audio (Zoom, Meet, browser video). Audio-only capture still gates on
/// this TCC permission.
public enum ScreenRecordingPermission {
    public static var isGranted: Bool {
        CGPreflightScreenCaptureAccess()
    }

    /// Triggers the system prompt (first call) / opens nothing if already set.
    @discardableResult
    public static func request() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    /// Registers the app in the Screen Recording list AND prompts. An app only
    /// appears in that list once it actually exercises ScreenCaptureKit —
    /// `CGRequestScreenCaptureAccess()` alone often isn't enough — so we both
    /// request and query `SCShareableContent`, which forces TCC registration
    /// and the prompt. Safe to call repeatedly.
    public static func registerAndRequest() async {
        _ = CGRequestScreenCaptureAccess()
        _ = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
    }

    public static func openSystemSettings() {
        if let url = URL(string:
            "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            #if canImport(AppKit)
            NSWorkspace.shared.open(url)
            #endif
        }
    }
}

/// Captures system / application audio (everything you hear — calls, videos)
/// via ScreenCaptureKit, downsampled to 16 kHz mono Float32 to match the ASR
/// pipeline. Mirrors `AudioCapture`'s shape so meeting mode can mix the two.
@available(macOS 13.0, *)
public final class SystemAudioCapture: NSObject, SCStreamOutput, @unchecked Sendable {
    public static let targetSampleRate: Double = 16_000

    public var levelHandler: (@Sendable (Float) -> Void)?
    public private(set) var isRunning = false

    private var stream: SCStream?
    private var converter: AVAudioConverter?
    private var targetFormat: AVAudioFormat?
    private var samples: [Float] = []
    private let queue = DispatchQueue(label: "com.murmur.systemcapture")
    private let outputQueue = DispatchQueue(label: "com.murmur.systemcapture.output")
    private let log = Log.logger(category: "SystemAudioCapture")

    public override init() { super.init() }

    public func start() async throws {
        guard !isRunning else { return }
        guard ScreenRecordingPermission.isGranted else {
            throw CaptureError.screenRecordingDenied
        }
        queue.sync { samples.removeAll() }

        let content = try await SCShareableContent.excludingDesktopWindows(
            false, onScreenWindowsOnly: false
        )
        guard let display = content.displays.first else {
            throw CaptureError.noInputDevice
        }
        let filter = SCContentFilter(display: display, excludingApplications: [], exceptingWindows: [])

        let config = SCStreamConfiguration()
        config.capturesAudio = true
        config.excludesCurrentProcessAudio = true
        config.sampleRate = 48_000
        config.channelCount = 1
        // Video is required by the API even when we only want audio — keep it
        // minimal and slow so it costs almost nothing.
        config.width = 2
        config.height = 2
        config.minimumFrameInterval = CMTime(value: 1, timescale: 1)

        let stream = SCStream(filter: filter, configuration: config, delegate: nil)
        try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: outputQueue)
        try await stream.startCapture()
        self.stream = stream
        isRunning = true
        log.info("system audio capture started")
    }

    @discardableResult
    public func stop() async -> [Float] {
        guard isRunning else { return [] }
        isRunning = false
        try? await stream?.stopCapture()
        stream = nil
        converter = nil
        let result = queue.sync { samples }
        log.info("system audio capture stopped: \(Double(result.count) / Self.targetSampleRate, format: .fixed(precision: 2), privacy: .public)s")
        return result
    }

    /// Thread-safe snapshot of captured samples so far (optionally only from
    /// `start` onward), for live transcription.
    public func snapshotSamples(from start: Int = 0) -> [Float] {
        queue.sync {
            start <= 0 ? samples : (start < samples.count ? Array(samples[start...]) : [])
        }
    }

    // MARK: - SCStreamOutput

    public func stream(
        _ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
        of type: SCStreamOutputType
    ) {
        guard type == .audio, CMSampleBufferDataIsReady(sampleBuffer) else { return }
        guard let pcm = makePCMBuffer(from: sampleBuffer) else { return }
        process(pcm)
    }

    private func makePCMBuffer(from sampleBuffer: CMSampleBuffer) -> AVAudioPCMBuffer? {
        guard let formatDesc = CMSampleBufferGetFormatDescription(sampleBuffer),
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(formatDesc)
        else { return nil }
        guard let format = AVAudioFormat(streamDescription: asbd) else { return nil }

        let frames = AVAudioFrameCount(CMSampleBufferGetNumSamples(sampleBuffer))
        guard frames > 0,
              let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)
        else { return nil }
        pcm.frameLength = frames

        let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(
            sampleBuffer, at: 0, frameCount: Int32(frames),
            into: pcm.mutableAudioBufferList
        )
        guard status == noErr else { return nil }
        return pcm
    }

    private func process(_ buffer: AVAudioPCMBuffer) {
        levelHandler?(LevelMeter.normalizedLevel(rms: LevelMeter.rms(buffer: buffer)))

        let target = targetFormat ?? AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: Self.targetSampleRate,
            channels: 1,
            interleaved: false
        )
        guard let target else { return }
        targetFormat = target

        if converter == nil || converter?.inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: target)
        }
        guard let converter else { return }

        let ratio = target.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 32
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return }

        var consumed = false
        var conversionError: NSError?
        converter.convert(to: out, error: &conversionError) { _, status in
            if consumed { status.pointee = .noDataNow; return nil }
            consumed = true
            status.pointee = .haveData
            return buffer
        }
        if conversionError != nil { return }
        guard let channel = out.floatChannelData?[0], out.frameLength > 0 else { return }
        let chunk = Array(UnsafeBufferPointer(start: channel, count: Int(out.frameLength)))
        queue.async { [weak self] in
            self?.samples.append(contentsOf: chunk)
        }
    }
}
