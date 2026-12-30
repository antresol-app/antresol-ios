import Foundation
import os
import Synchronization

/// The download transport over one `URLSession` (in the app the background
/// session `AppIdentifiers.downloadsSession`, created once at launch so a
/// relaunched app reattaches to its tasks). Background sessions take only the
/// delegate API, so this is the delegate and turns its callbacks into
/// `TransportEvent`s, in order, on `events`.
///
/// `didFinishDownloadingTo` moves the file synchronously, before it returns:
/// the system deletes the temporary file right after. The system's
/// background-launch completion handler is the engine's business (it calls
/// it after handling `.allEventsDelivered`, i.e. after adopting the files).
public nonisolated final class URLSessionTransport: NSObject, URLSessionDownloadDelegate, BackgroundTransport, Sendable {
    public let events: AsyncStream<TransportEvent>
    private let continuation: AsyncStream<TransportEvent>.Continuation
    private let incomingRoot: URL
    private struct State {
        var session: URLSession?
        /// Tests: runs between the sidecar write and the move.
        var beforeMove: (@Sendable (URL) -> Void)?
        /// Tests: replaces the sidecar write (a full disk).
        var writeSidecar: (@Sendable (Data, URL) throws -> Void)?
        /// When each task's progress was last reported.
        var progressAt: [Int: ContinuousClock.Instant] = [:]
        /// Tasks made from resume data that would not ask as wanted, cancelled before they began: nobody hears of them.
        var discarded: Set<Int> = []
    }
    private let state = Mutex(State())
    private let log = Logger(subsystem: AppIdentifiers.logSubsystem, category: "transport")
    /// The least time between two progress reports of one task (the callback
    /// comes many times a second; the screen reads it once a second).
    private let progressInterval: Duration

    /// `incomingRoot`: downloaded files land in
    /// `<incomingRoot>/<storageKey>/.incoming/<taskIdentifier>-<uuid>`.
    public init(configuration: URLSessionConfiguration, incomingRoot: URL, progressInterval: Duration = .milliseconds(250)) {
        (events, continuation) = AsyncStream.makeStream(bufferingPolicy: .unbounded)
        self.incomingRoot = incomingRoot
        self.progressInterval = progressInterval
        super.init()
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        state.withLock { $0.session = session }
    }

    /// The app's background configuration.
    public static func backgroundConfiguration(identifier: String = AppIdentifiers.downloadsSession) -> URLSessionConfiguration {
        let c = URLSessionConfiguration.background(withIdentifier: identifier)
        c.sessionSendsLaunchEvents = true
        c.isDiscretionary = false
        c.httpMaximumConnectionsPerHost = 2
        // a download is the user's own tap: Low Data Mode must not hold it forever
        c.allowsConstrainedNetworkAccess = true
        c.allowsExpensiveNetworkAccess = true
        // a stale cookie would beat the Bearer token (the server checks the cookie first)
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        c.httpCookieAcceptPolicy = .never
        c.urlCredentialStorage = nil
        return c
    }

    func setBeforeMove(_ hook: (@Sendable (URL) -> Void)?) {
        state.withLock { $0.beforeMove = hook }
    }

    func setSidecarWriter(_ writer: (@Sendable (Data, URL) throws -> Void)?) {
        state.withLock { $0.writeSidecar = writer }
    }

    var session: URLSession {
        state.withLock { $0.session! }
    }

    /// Lets the session go (tests; the app's session lives as long as the app).
    public func invalidate() {
        session.finishTasksAndInvalidate()
        continuation.finish()
    }

    // MARK: BackgroundTransport

    public func start(_ request: URLRequest, description: String, resumeData: Data?, allowsCellular: Bool, notBefore: Date?) -> Int {
        var req = request
        req.allowsCellularAccess = allowsCellular
        let task = resumeData.flatMap { resumed($0, as: req) } ?? session.downloadTask(with: req)
        task.taskDescription = description
        // a retry's wait: the system's clock, so it holds while the app is suspended
        if let notBefore { task.earliestBeginDate = notBefore }
        task.resume()
        return task.taskIdentifier
    }

    /// A task that goes on where `data` stopped and asks as `request` does; nil when `data` cannot be made to.
    private func resumed(_ data: Data, as request: URLRequest) -> URLSessionDownloadTask? {
        guard ResumeData.isDictionary(data) else { return nil }
        let task = session.downloadTask(withResumeData: ResumeData.retargeted(data, to: request) ?? data)
        if ResumeData.asks(task.originalRequest, as: request) { return task }
        log.error("resume data not usable for the address of now: from the start")
        state.withLock { _ = $0.discarded.insert(task.taskIdentifier) }
        task.cancel()
        return nil
    }

    public func cancel(_ id: Int, produceResumeData: Bool) async -> Data? {
        let tasks = await session.allTasks
        guard let task = tasks.first(where: { $0.taskIdentifier == id }) else { return nil }
        if produceResumeData, let download = task as? URLSessionDownloadTask {
            return await download.cancelByProducingResumeData()
        }
        task.cancel()
        return nil
    }

    public func allTasks() async -> [TransportTask] {
        await session.allTasks
            .filter { $0.state == .running || $0.state == .suspended }
            .map { TransportTask(id: $0.taskIdentifier, description: $0.taskDescription ?? "", url: $0.originalRequest?.url,
                                 allowsCellular: $0.originalRequest?.allowsCellularAccess) }
    }

    // MARK: URLSessionDownloadDelegate

    public func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                           totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        let id = downloadTask.taskIdentifier
        let now = ContinuousClock.now
        // only the latest is of use: a report goes out at most every `progressInterval`
        let due = state.withLock { s in
            if let last = s.progressAt[id], now - last < progressInterval { return false }
            s.progressAt[id] = now
            return true
        }
        guard due else { return }
        continuation.yield(.progress(taskID: id, written: totalBytesWritten, expected: totalBytesExpectedToWrite))
    }

    public func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        state.withLock { $0.progressAt[downloadTask.taskIdentifier] = nil }
        let description = downloadTask.taskDescription ?? ""
        let account = TransferID(description: description)?.account ?? "unknown"
        let dir = incomingRoot.appending(path: account, directoryHint: .isDirectory).appending(path: ".incoming", directoryHint: .isDirectory)
        let target = dir.appending(path: "\(downloadTask.taskIdentifier)-\(UUID().uuidString)")
        let http = downloadTask.response as? HTTPURLResponse
        let type = http?.value(forHTTPHeaderField: "Content-Type") ?? downloadTask.response?.mimeType
        let retry = http?.value(forHTTPHeaderField: "Retry-After").flatMap { TimeInterval($0.trimmingCharacters(in: .whitespaces)) }
        do {
            // synchronously: the temporary file is gone once this returns
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            // the sidecar first, atomically: a file in .incoming always has a complete one, so the
            // launch sweep (which may run right now) never takes a just-moved file for garbage
            let sidecar = IncomingSidecar(description: description, status: http?.statusCode ?? 0, contentType: type)
            // a failed write fails the transfer (it is retried): a file without its sidecar
            // would be swept as garbage
            let data = try JSONEncoder().encode(sidecar)
            if let write = state.withLock({ $0.writeSidecar }) {
                try write(data, IncomingSidecar.url(for: target))
            } else {
                try data.write(to: IncomingSidecar.url(for: target), options: .atomic)
            }
            state.withLock { $0.beforeMove }?(target)
            try FileManager.default.moveItem(at: location, to: target)
        } catch {
            log.error("download not moved: \(String(describing: error), privacy: .public)")
            try? FileManager.default.removeItem(at: IncomingSidecar.url(for: target))
            // a full device is said as such (the engine stops rather than retries)
            let code: URLError.Code? = DownloadEngine.isOutOfSpace(error) ? TransportEvent.outOfSpace : nil
            continuation.yield(.failed(taskID: downloadTask.taskIdentifier, description: description, code: code, resumeData: nil, forceQuit: false))
            return
        }
        continuation.yield(.finished(taskID: downloadTask.taskIdentifier, description: description, httpStatus: http?.statusCode ?? 0,
                                     contentType: type, retryAfter: retry, movedTo: target))
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let discarded = state.withLock { s in
            s.progressAt[task.taskIdentifier] = nil
            return s.discarded.remove(task.taskIdentifier) != nil
        }
        guard !discarded, let error else { return } // a finished download was reported by didFinishDownloadingTo
        let ns = error as NSError
        let reason = ns.userInfo[NSURLErrorBackgroundTaskCancelledReasonKey] as? Int
        let resume = ns.userInfo[NSURLSessionDownloadTaskResumeData] as? Data
        continuation.yield(.failed(taskID: task.taskIdentifier, description: task.taskDescription ?? "",
                                   code: DownloadEngine.isOutOfSpace(error) ? TransportEvent.outOfSpace : (error as? URLError)?.code,
                                   resumeData: resume,
                                   forceQuit: reason == NSURLErrorCancelledReasonUserForceQuitApplication))
    }

    public func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        continuation.yield(.allEventsDelivered)
    }
}
