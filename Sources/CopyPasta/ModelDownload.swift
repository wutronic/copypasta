import CryptoKit
import Foundation

/// Downloads the Canary 180M Flash model from inside the app.
/// The archive is pinned to one release and checked against a SHA-256 checksum
/// before anything is unpacked; nothing from it is executed.
final class ModelDownload: NSObject, URLSessionDownloadDelegate {
    static let url = URL(string: "https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/sherpa-onnx-nemo-canary-180m-flash-en-es-de-fr-int8.tar.bz2")!
    static let sha256 = "7a38ed8b13f014ad632b09ff8d22e0c6f1359dd046af9235d281dfae841b9ab9"
    static let folder = "sherpa-onnx-nemo-canary-180m-flash-en-es-de-fr-int8"
    static let files = ["encoder.int8.onnx", "decoder.int8.onnx", "tokens.txt"]
    static let sizeLabel = "154 MB"

    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    private let progress: (Double) -> Void
    private let done: (Result<Void, Error>) -> Void
    private var session: URLSession?
    private var cancelled = false

    /// Callbacks arrive on the main queue.
    init(progress: @escaping (Double) -> Void, done: @escaping (Result<Void, Error>) -> Void) {
        self.progress = progress
        self.done = done
    }

    func start() {
        let session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)
        self.session = session
        session.downloadTask(with: Self.url).resume()
    }

    func cancel() {
        cancelled = true
        session?.invalidateAndCancel()
    }

    // MARK: URLSessionDownloadDelegate

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData _: Int64, totalBytesWritten written: Int64, totalBytesExpectedToWrite total: Int64) {
        guard total > 0 else { return }
        let fraction = Double(written) / Double(total)
        DispatchQueue.main.async { self.progress(fraction) }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        // `location` is deleted when this method returns, so move it first.
        let work = FileManager.default.temporaryDirectory
            .appendingPathComponent("copypasta-model-\(UUID().uuidString)", isDirectory: true)
        let result: Result<Void, Error>
        do {
            if let http = downloadTask.response as? HTTPURLResponse, http.statusCode != 200 {
                throw Failure("Download failed (HTTP \(http.statusCode)).")
            }
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            let archive = work.appendingPathComponent("model.tar.bz2")
            try FileManager.default.moveItem(at: location, to: archive)
            DispatchQueue.main.async { self.progress(1) }
            try Self.install(archive: archive, work: work)
            result = .success(())
        } catch {
            result = .failure(error)
        }
        try? FileManager.default.removeItem(at: work)
        session.finishTasksAndInvalidate()
        DispatchQueue.main.async { if !self.cancelled { self.done(result) } }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error, !cancelled else { return }
        DispatchQueue.main.async { self.done(.failure(Failure("Download failed: \(error.localizedDescription)"))) }
    }

    // MARK: Verify and unpack

    static func install(archive: URL, work: URL) throws {
        guard try checksum(of: archive) == sha256 else {
            throw Failure("Checksum did not match. The download was discarded.")
        }

        let unpacked = work.appendingPathComponent("unpacked", isDirectory: true)
        try FileManager.default.createDirectory(at: unpacked, withIntermediateDirectories: true)
        let tar = Process()
        tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        tar.arguments = ["-xjf", archive.path, "-C", unpacked.path] + files.map { "\(folder)/\($0)" }
        try tar.run()
        tar.waitUntilExit()
        guard tar.terminationStatus == 0 else { throw Failure("Could not unpack the model.") }

        // Stage next to the destination, then swap it in, so a half-copied model is never used.
        let dest = Transcriber.modelDir
        let parent = dest.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let staging = parent.appendingPathComponent(".canary-staging-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        do {
            for name in files {
                try FileManager.default.moveItem(at: unpacked.appendingPathComponent(folder).appendingPathComponent(name),
                                                 to: staging.appendingPathComponent(name))
            }
            if FileManager.default.fileExists(atPath: dest.path) {
                try FileManager.default.removeItem(at: dest)
            }
            try FileManager.default.moveItem(at: staging, to: dest)
        } catch {
            try? FileManager.default.removeItem(at: staging)
            throw error
        }
    }

    static func checksum(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 4 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
