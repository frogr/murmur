import AVFoundation
import Foundation
import MurmurCore
import Speech

/// SFSpeechRecognizer-backed ASR, forced on-device. No model download needed;
/// primary engine on iOS (keyboard extension memory cap), fallback on macOS.
public final class AppleSpeechTranscriber: Transcriber, @unchecked Sendable {
    private let locale: Locale
    private let log = Log.logger(category: "AppleSpeechTranscriber")

    public init(locale: Locale = Locale(identifier: "en_US")) {
        self.locale = locale
    }

    public var isReady: Bool {
        get async {
            guard let recognizer = SFSpeechRecognizer(locale: locale) else { return false }
            return recognizer.isAvailable
                && SFSpeechRecognizer.authorizationStatus() == .authorized
        }
    }

    public static func requestAuthorization(_ completion: @escaping @Sendable (Bool) -> Void) {
        SFSpeechRecognizer.requestAuthorization { status in
            DispatchQueue.main.async { completion(status == .authorized) }
        }
    }

    public func prepare() async throws {
        // Nothing to preload; authorization is the only gate.
        guard SFSpeechRecognizer.authorizationStatus() == .authorized else {
            throw TranscriberError.notAuthorized
        }
    }

    public func transcribe(
        samples: [Float], sampleRate: Double
    ) async throws -> TranscriptionResult {
        guard samples.count > Int(sampleRate / 4) else {
            throw TranscriberError.audioTooShort
        }
        try await prepare()
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable else {
            throw TranscriberError.engineFailure("speech recognizer unavailable")
        }
        recognizer.supportsOnDeviceRecognition = true

        guard let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false
        ), let buffer = AVAudioPCMBuffer(
            pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)
        ), let channel = buffer.floatChannelData?[0] else {
            throw TranscriberError.engineFailure("could not build audio buffer")
        }
        samples.withUnsafeBufferPointer { source in
            channel.update(from: source.baseAddress!, count: samples.count)
        }
        buffer.frameLength = AVAudioFrameCount(samples.count)

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true // hard rule: no cloud ASR
        request.shouldReportPartialResults = false
        request.append(buffer)
        request.endAudio()

        return try await withCheckedThrowingContinuation { continuation in
            var task: SFSpeechRecognitionTask?
            task = recognizer.recognitionTask(with: request) { result, error in
                if let result, result.isFinal {
                    continuation.resume(returning: TranscriptionResult(
                        text: result.bestTranscription.formattedString
                    ))
                    _ = task // keep alive until completion
                } else if let error {
                    continuation.resume(throwing: TranscriberError.engineFailure(
                        error.localizedDescription
                    ))
                    task = nil
                }
            }
        }
    }
}
