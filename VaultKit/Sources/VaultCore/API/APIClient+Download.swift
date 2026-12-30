import Foundation
import Synchronization

extension APIClient {
    /// Streams `url` into the file `destination` (replaced), calling
    /// `progress` with 0…1 when the size is known. Bearer only when `url` is
    /// one of the server's addresses. The body is written in the chunks
    /// URLSession delivers; an error body is read up to 64 KB. Cancelling the
    /// calling task cancels the request and throws `CancellationError`. A
    /// failure or a cancellation leaves no file behind.
    public func download(from url: URL, to destination: URL, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws {
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (req, session) = try await authorize(request)
        let fm = FileManager.default
        try? fm.removeItem(at: destination)
        let sink = DownloadSink(destination: destination, progress: progress)
        let task = session.dataTask(with: req)
        task.delegate = sink
        do {
            let outcome: DownloadSink.Outcome
            do {
                outcome = try await withTaskCancellationHandler {
                    try await withCheckedThrowingContinuation { (c: CheckedContinuation<DownloadSink.Outcome, Error>) in
                        sink.start(c)
                        task.resume()
                    }
                } onCancel: {
                    task.cancel()
                }
            } catch {
                if Task.isCancelled { throw CancellationError() }
                throw APIError.transport(error)
            }
            _ = try await check(outcome.response, for: req) { outcome.errorBody }
            progress(1)
        } catch {
            try? fm.removeItem(at: destination)
            throw error
        }
    }

    /// The most of an error body that is read.
    static let errorBodyLimit = 64 << 10
}

/// The data-task delegate of one download: a 2xx body goes straight to the
/// file, chunk by chunk; any other body is kept up to 64 KB for the error.
nonisolated final class DownloadSink: NSObject, URLSessionDataDelegate, Sendable {
    struct Outcome: Sendable {
        var response: URLResponse
        var errorBody: Data
    }

    private struct State {
        var continuation: CheckedContinuation<Outcome, Error>?
        /// The task finished before `start` registered the continuation
        /// (cancelled right at the start): `start` resumes with it.
        var finished: Result<Outcome, Error>?
        var response: URLResponse?
        var handle: FileHandle?
        var errorBody = Data()
        var written: Int64 = 0
        var total: Int64 = -1
        var failure: Error?
        /// The error body reached its limit and the task was cancelled on purpose.
        var capped = false
    }

    private let destination: URL
    private let progress: @Sendable (Double) -> Void
    private let state = Mutex(State())

    init(destination: URL, progress: @escaping @Sendable (Double) -> Void) {
        self.destination = destination
        self.progress = progress
    }

    func start(_ continuation: CheckedContinuation<Outcome, Error>) {
        let early: Result<Outcome, Error>? = state.withLock { s in
            if let r = s.finished {
                s.finished = nil
                return r
            }
            s.continuation = continuation
            return nil
        }
        if let early { continuation.resume(with: early) }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
        let ok = (response as? HTTPURLResponse).map { (200..<300).contains($0.statusCode) } ?? false
        var failed = false
        state.withLock { s in
            s.response = response
            s.total = response.expectedContentLength
            guard ok else { return }
            do {
                let fm = FileManager.default
                try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                guard fm.createFile(atPath: destination.path(percentEncoded: false), contents: nil) else { throw CocoaError(.fileWriteUnknown) }
                s.handle = try FileHandle(forWritingTo: destination)
            } catch {
                s.failure = error
                failed = true
            }
        }
        completionHandler(failed ? .cancel : .allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        var stop = false
        var fraction: Double?
        state.withLock { s in
            if let handle = s.handle {
                do {
                    try handle.write(contentsOf: data)
                    s.written += Int64(data.count)
                    if s.total > 0 { fraction = min(1, Double(s.written) / Double(s.total)) }
                } catch {
                    s.failure = error
                    stop = true
                }
            } else {
                let room = APIClient.errorBodyLimit - s.errorBody.count
                s.errorBody.append(data.prefix(room))
                if s.errorBody.count >= APIClient.errorBodyLimit {
                    s.capped = true
                    stop = true
                }
            }
        }
        if let fraction, fraction < 1 { progress(fraction) }
        if stop { dataTask.cancel() }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let (continuation, result): (CheckedContinuation<Outcome, Error>?, Result<Outcome, Error>) = state.withLock { s in
            try? s.handle?.close()
            s.handle = nil
            let c = s.continuation
            s.continuation = nil
            let r: Result<Outcome, Error>
            if let failure = s.failure {
                r = .failure(failure)
            } else if let response = s.response, error == nil || s.capped {
                r = .success(Outcome(response: response, errorBody: s.errorBody))
            } else {
                r = .failure(error ?? URLError(.unknown))
            }
            // nobody waits yet: kept for `start`
            if c == nil { s.finished = r }
            return (c, r)
        }
        continuation?.resume(with: result)
    }
}
