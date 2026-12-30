import Foundation

/// Asks the server for device copies (`DeviceCopyPreparer` in the app, a
/// script in tests).
public protocol CopyPreparing: Sendable {
    /// The copy's statuses until it is ready (the last one). Throws
    /// `DownloadFailure.tooMany` (429), `.serverNoSpace` (507) or `.other`
    /// (the copy failed). `audio`: the tracks the copy carries, in order
    /// (the first plays by default); empty: the server's choice.
    func prepare(fileId: Int64, quality: String, audio: [CopyAudioRef]) -> AsyncThrowingStream<CopyStatus, Error>
    /// The tracks a copy may carry; nil when the server has no such list (an older one).
    func options(fileId: Int64, quality: String) async throws -> CopyOptions?
}

/// `POST /api/device-copies`, then a status poll every 5 s until the copy is
/// ready, whether the app is in the foreground or not: in the background the
/// polls run whenever iOS lets the process run (a background task's grace, a
/// background session's wake, audio playing), so a copy that became ready
/// meanwhile starts downloading at the first chance. A copy the server dropped
/// meanwhile (404) is asked for again. A poll that cannot reach the server
/// waits longer each time (5 s, 10 s, 20 s… a minute at most) and gives up
/// after `maxTransientFailures` of them in a row.
public struct DeviceCopyPreparer: CopyPreparing {
    public let api: APIClient
    public let interval: Duration
    /// The longest wait between two polls that could not reach the server.
    public let maxInterval: Duration
    /// Polls in a row that could not reach the server before the save fails (about an hour at the default intervals).
    public static let maxTransientFailures = 60

    public init(api: APIClient, interval: Duration = .seconds(5), maxInterval: Duration = .seconds(60)) {
        self.api = api
        self.interval = interval
        self.maxInterval = maxInterval
    }

    /// The wait before the next poll after `failures` polls in a row could not reach the server.
    static func delay(after failures: Int, interval: Duration, max: Duration) -> Duration {
        guard failures > 0 else { return interval }
        var d = interval
        for _ in 0..<min(failures, 16) {
            d *= 2
            if d >= max { return max }
        }
        return d
    }

    public func prepare(fileId: Int64, quality: String, audio: [CopyAudioRef]) -> AsyncThrowingStream<CopyStatus, Error> {
        prepare(fileId: fileId, quality: quality, audioIndex: nil, audio: audio)
    }

    public func options(fileId: Int64, quality: String) async throws -> CopyOptions? {
        try await api.deviceCopyOptions(fileId: fileId, quality: quality)
    }

    /// One track by its index (the older request), or several in `audio`.
    public func prepare(fileId: Int64, quality: String, audioIndex: Int?, audio: [CopyAudioRef] = []) -> AsyncThrowingStream<CopyStatus, Error> {
        let api = api
        let interval = interval
        let maxInterval = maxInterval
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var status = try await Self.post(api, fileId: fileId, quality: quality, audioIndex: audioIndex, audio: audio)
                    continuation.yield(status)
                    var transientFailures = 0
                    while status.state != .ready {
                        if status.state == .failed { throw DownloadFailure.other }
                        try await Task.sleep(for: Self.delay(after: transientFailures, interval: interval, max: maxInterval))
                        do {
                            do {
                                status = try await api.deviceCopy(id: status.id)
                            } catch APIError.notFound {
                                // evicted or restarted: ask again (the same key gives the same id); a POST
                                // that cannot reach the server waits like a poll that cannot
                                status = try await Self.post(api, fileId: fileId, quality: quality, audioIndex: audioIndex, audio: audio)
                            }
                            transientFailures = 0
                        } catch let error as APIError where Self.isTransient(error) {
                            transientFailures += 1
                            if transientFailures > Self.maxTransientFailures { throw error }
                            continue
                        }
                        continuation.yield(status)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private static func post(_ api: APIClient, fileId: Int64, quality: String, audioIndex: Int?, audio: [CopyAudioRef]) async throws -> CopyStatus {
        do {
            return try await api.requestDeviceCopy(fileId: fileId, quality: quality, audioIndex: audioIndex, audio: audio)
        } catch APIError.tooMany {
            throw DownloadFailure.tooMany
        } catch APIError.server(status: 507, _) {
            throw DownloadFailure.serverNoSpace
        }
    }

    private static func isTransient(_ error: APIError) -> Bool {
        switch error {
        case .offline: true
        case .server(let status, _): status >= 500 || status == 408
        default: false
        }
    }
}
