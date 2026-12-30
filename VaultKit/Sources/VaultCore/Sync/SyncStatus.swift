import Foundation

/// What a queued write's answer means for the queue (progress and plays).
public enum SyncStatus: Sendable, Hashable {
    /// Accepted (204): remove it.
    case settled
    /// The item is gone (404/410): remove it unsent.
    case dropped
    /// Rejected as it is (400 and other 4xx, an unreadable answer): keep it,
    /// go on with the next one. The 30-day rule removes it in the end.
    case kept
    /// Not now (401/403, offline, 408/429/5xx): keep it and the rest, stop.
    case stop

    /// `result` is the HTTP status of the answer, or the error the request threw.
    public static func classify(_ result: Result<Int, Error>) -> SyncStatus {
        switch result {
        case .success(let status):
            return classify(status: status)
        case .failure(let error as APIError):
            switch error {
            case .notFound: return .dropped
            case .unauthorized, .forbidden, .offline, .tooMany: return .stop
            case .server(let status, _): return classify(status: status)
            case .decoding: return .kept
            }
        case .failure:
            // a URLError or anything else that never reached the server
            return .stop
        }
    }

    /// The request never reached the server (no route, no answer in time), as
    /// against one the server answered (401, 429, 5xx): the caller's idea of
    /// being online is out of date.
    public static func isUnreachable(_ error: Error?) -> Bool {
        if case .offline? = error as? APIError { return true }
        return error is URLError
    }

    /// Runs one send and says what its end means for the queue (with the
    /// error it threw, for the log).
    static func of(isolation: isolated (any Actor)? = #isolation,
                   _ send: () async throws -> Void) async -> (status: SyncStatus, failure: Error?) {
        do {
            try await send()
            return (.settled, nil)
        } catch {
            return (classify(.failure(error)), error)
        }
    }

    private static func classify(status: Int) -> SyncStatus {
        switch status {
        case 200..<300: .settled
        case 404, 410: .dropped
        case 0, 401, 403, 408, 429, 500...: .stop
        default: .kept
        }
    }
}
