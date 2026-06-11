import Foundation
import MurmurCore

/// The GGUF model the fallback engine runs, plus where it lives on disk.
public enum LlamaModelStore {
    /// Qwen3-4B 4-bit. Official Qwen GGUF build, ~2.5 GB. Apache-2.0 licensed
    /// (commercial use permitted) — unlike Qwen2.5's 3B/72B sizes, which ship
    /// under the non-commercial Qwen Research License. Run with thinking
    /// disabled (see LlamaEngine) for fast, deterministic cleanup.
    public static let modelFileName = "Qwen3-4B-Q4_K_M.gguf"
    public static let modelDisplayName = "Qwen3 4B (4-bit)"
    public static let approximateSize = "~2.5 GB"
    public static let downloadURL = URL(
        string: "https://huggingface.co/Qwen/Qwen3-4B-GGUF/resolve/main/Qwen3-4B-Q4_K_M.gguf"
    )!

    public static func modelsRoot(appSupport: URL? = nil) -> URL {
        let support = appSupport ?? FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask
        )[0]
        return support.appendingPathComponent("Murmur/Models/llm", isDirectory: true)
    }

    public static func modelURL(appSupport: URL? = nil) -> URL {
        modelsRoot(appSupport: appSupport).appendingPathComponent(modelFileName)
    }

    public static func isDownloaded(appSupport: URL? = nil) -> Bool {
        FileManager.default.fileExists(atPath: modelURL(appSupport: appSupport).path)
    }

    public static func delete(appSupport: URL? = nil) throws {
        try FileManager.default.removeItem(at: modelURL(appSupport: appSupport))
    }
}

/// URLSession-based downloader with progress, used by the settings UI.
public final class LlamaModelDownloader: NSObject, @unchecked Sendable, URLSessionDownloadDelegate {
    private var progressHandler: (@Sendable (Double) -> Void)?
    private var completionHandler: (@Sendable (Result<Void, Error>) -> Void)?
    private var session: URLSession?

    public override init() {
        super.init()
    }

    public func download(
        progress: @escaping @Sendable (Double) -> Void,
        completion: @escaping @Sendable (Result<Void, Error>) -> Void
    ) {
        progressHandler = progress
        completionHandler = completion
        let session = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
        self.session = session
        session.downloadTask(with: LlamaModelStore.downloadURL).resume()
    }

    public func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard totalBytesExpectedToWrite > 0 else { return }
        progressHandler?(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))
    }

    public func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        do {
            if let http = downloadTask.response as? HTTPURLResponse,
               !(200...299).contains(http.statusCode) {
                throw URLError(.badServerResponse)
            }
            let destination = LlamaModelStore.modelURL()
            try FileManager.default.createDirectory(
                at: destination.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: location, to: destination)
            completionHandler?(.success(()))
        } catch {
            completionHandler?(.failure(error))
        }
        session.finishTasksAndInvalidate()
    }

    public func urlSession(
        _ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?
    ) {
        if let error {
            completionHandler?(.failure(error))
            session.finishTasksAndInvalidate()
        }
    }
}
