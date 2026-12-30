import Foundation

/// AVPlayer treats a 503 on the playlist as fatal, but the server answers
/// 503 + `Retry-After` until ffmpeg has written the first segment. The
/// player fetches the playlist itself until it is ready, then hands the URL
/// to AVPlayer.
public enum PlaylistWaiter {
    /// Used when a 503 carries no `Retry-After`.
    public static let defaultRetry: TimeInterval = 2
    /// The shortest pause between tries, so a `Retry-After: 0` does not spin.
    static let minimumRetry: TimeInterval = 0.05

    /// GETs `url` (a keyed URL: it carries `mk`, so no Bearer is added)
    /// until it answers 200. 404/410 throw `.notFound`; running out of time
    /// throws `.server(503, nil)`.
    public static func wait(url: URL, using session: URLSession, timeout: TimeInterval = 30) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            let (data, http) = try await get(url, using: session, remaining: deadline.timeIntervalSinceNow)
            switch http.statusCode {
            case 200..<300:
                return
            case 404, 410:
                throw APIError.notFound(nil)
            case 503:
                let pause = max(retryAfter(http) ?? defaultRetry, minimumRetry)
                let remaining = deadline.timeIntervalSinceNow
                guard remaining > 0 else { throw APIError.server(status: 503, message: nil) }
                // A long Retry-After is cut at the deadline for one last try.
                try await Task.sleep(for: .seconds(min(pause, remaining)))
            default:
                throw APIError.from(status: http.statusCode, headers: http, body: data)
            }
        }
    }

    /// One try of a waiter (this one and `LiveWaiter`): a fresh GET of the
    /// keyed `url`, given the seconds `remaining` of its budget.
    static func get(_ url: URL, using session: URLSession, remaining: TimeInterval) async throws -> (Data, HTTPURLResponse) {
        var req = URLRequest(url: url)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.httpShouldHandleCookies = false
        // one hanging request must not overrun the budget
        req.timeoutInterval = max(remaining, 1)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: req)
        } catch {
            throw APIError.transport(error)
        }
        guard let http = response as? HTTPURLResponse else { throw APIError.server(status: 0, message: nil) }
        return (data, http)
    }

    /// `Retry-After` in seconds (the server sends a number).
    static func retryAfter(_ response: HTTPURLResponse) -> TimeInterval? {
        response.value(forHTTPHeaderField: "Retry-After")
            .flatMap { TimeInterval($0.trimmingCharacters(in: .whitespaces)) }
            .map { max(0, $0) }
    }
}
