#if os(macOS) && arch(arm64)
import CryptoKit
import Foundation
import os

enum VoiceDownload {
    static func verify(_ url: URL, size: Int, sha256: String) throws {
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true, values.fileSize == size else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var hash = SHA256()
        while let chunk = try file.read(upToCount: 1 << 20), !chunk.isEmpty {
            try Task.checkCancellation()
            hash.update(data: chunk)
        }
        guard hash.finalize().map({ String(format: "%02x", $0) }).joined() == sha256 else {
            throw CocoaError(.fileReadCorruptFile)
        }
    }

    static func stage(from source: URL, in directory: URL, bytes: Int, digest: String,
                      configuration: URLSessionConfiguration = .ephemeral,
                      progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        try Task.checkCancellation()
        // Keep the staging file and destination on the same volume for an atomic move.
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let staged = directory.appendingPathComponent(UUID().uuidString)
        do {
            let delegate = VoiceDownloadDelegate(bytes: bytes, staged: staged, progress: progress)
            try await delegate.fetch(source, configuration: configuration)
            try Task.checkCancellation()
            progress(1)
            try verify(staged, size: bytes, sha256: digest)
            try Task.checkCancellation()
            return staged
        } catch {
            try? FileManager.default.removeItem(at: staged)
            throw error
        }
    }
}

private final class VoiceDownloadDelegate: NSObject, URLSessionDownloadDelegate {
    let bytes: Int
    let staged: URL
    let progress: @Sendable (Double) -> Void
    private let pending = OSAllocatedUnfairLock<CheckedContinuation<Void, Error>?>(initialState: nil)

    init(bytes: Int, staged: URL, progress: @escaping @Sendable (Double) -> Void) {
        self.bytes = bytes
        self.staged = staged
        self.progress = progress
    }

    func fetch(_ source: URL, configuration: URLSessionConfiguration) async throws {
        // The async download(from:delegate:) helper does not forward didWriteData.
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let task = session.downloadTask(with: source)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                pending.withLock { $0 = continuation }
                task.resume()
                if Task.isCancelled { task.cancel() }
            }
        } onCancel: {
            // Cancellation can arrive before the continuation is registered.
            if self.pending.withLock({ $0 != nil }) { task.cancel() }
        }
    }

    private func finish(_ result: Result<Void, Error>) {
        let continuation = pending.withLock { value in
            defer { value = nil }
            return value
        }
        continuation?.resume(with: result)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        guard totalBytesWritten <= bytes else { downloadTask.cancel(); return }
        if totalBytesWritten < bytes && totalBytesWritten >> 20 != (totalBytesWritten - bytesWritten) >> 20 {
            progress(Double(totalBytesWritten) / Double(bytes))
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        // URLSession deletes the temporary file when this callback returns.
        finish(Result {
            guard (downloadTask.response as? HTTPURLResponse)?.statusCode == 200 else {
                throw URLError(.badServerResponse)
            }
            try FileManager.default.moveItem(at: location, to: staged)
        })
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { finish(.failure(error)) }
    }
}
#endif
