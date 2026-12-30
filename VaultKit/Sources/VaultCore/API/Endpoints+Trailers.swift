import Foundation

/// The answer of `POST /api/trailers/{key}/play`: the server's cached MP4,
/// signed with the media key (`mk`) like `/api/play`'s URLs, so the player
/// loads it without headers.
public struct TrailerPlayback: Codable, Sendable, Equatable {
    /// A server path (`/api/trailers/<key>.mp4?mk=…`), or an absolute URL.
    public var url: String
    public var durationMs: Int64

    public init(url: String, durationMs: Int64 = 0) {
        self.url = url
        self.durationMs = durationMs
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        url = try c.decode(String.self, forKey: .url)
        durationMs = (try? c.decodeIfPresent(Int64.self, forKey: .durationMs)) ?? 0
    }
}

extension APIClient {
    /// How long `playTrailer` keeps asking a busy server (seconds in all).
    public static let trailerBusyBudget: TimeInterval = 30
    /// The first fetch of a trailer takes up to a minute on the server.
    static let trailerPlayTimeout: TimeInterval = 90

    /// `POST {trailer.play}`: has the server get the trailer ready and
    /// returns where to play it. A busy server (503) is asked again after
    /// its `Retry-After` (1…10 s, 2 s without one) for up to
    /// `trailerBusyBudget` seconds; then its 503 is thrown. A failed fetch
    /// (502, `.server` with the server's translated message) and an unknown
    /// trailer (404, `.notFound`) are thrown at once.
    public func playTrailer(
        _ trailer: Trailer,
        sleep: @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }
    ) async throws -> TrailerPlayback {
        guard let path = trailer.play else { throw APIError.notFound(nil) }
        var waited: TimeInterval = 0
        while true {
            let base = await base()
            var req = URLRequest(url: Self.url(base: base, path: path))
            req.httpMethod = "POST"
            req.cachePolicy = .reloadIgnoringLocalCacheData
            req.timeoutInterval = Self.trailerPlayTimeout
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            let (authorized, session) = try await authorize(req, active: base)
            let data: Data
            let response: URLResponse
            do {
                (data, response) = try await session.data(for: authorized)
            } catch {
                throw APIError.transport(error)
            }
            if let http = response as? HTTPURLResponse, http.statusCode == 503 {
                let pause = Self.trailerBusyPause(http)
                if waited + pause <= Self.trailerBusyBudget {
                    try await sleep(pause)
                    waited += pause
                    continue
                }
            }
            _ = try await check(response, for: authorized) { data }
            do {
                return try Self.decoder.decode(TrailerPlayback.self, from: data)
            } catch {
                throw APIError.decoding("POST \(path): \(error)")
            }
        }
    }

    static func trailerBusyPause(_ response: HTTPURLResponse) -> TimeInterval {
        min(max(PlaylistWaiter.retryAfter(response) ?? 2, 1), 10)
    }

    /// Where the player loads a `playTrailer` answer: a server path on the
    /// active address (its query kept byte for byte), or the server's own
    /// absolute http(s) URL; nil for anything else.
    public func trailerURL(_ playback: TrailerPlayback) async -> URL? {
        let value = playback.url.trimmingCharacters(in: .whitespaces)
        let lower = value.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") { return URL(string: value) }
        guard value.hasPrefix("/") else { return nil }
        return Self.url(base: await resolver.ready(), relative: value)
    }
}
