import Foundation

extension APIClient {
    /// `GET /api/channels`: the channels this profile sees, with what is on now and next.
    public func channels() async throws -> ChannelList {
        try await get("/api/channels")
    }

    /// `GET /api/channels/prefs`: the profile's own choices for its list
    /// («Избранные каналы первыми»).
    public func channelPrefs() async throws -> ChannelPrefs {
        try await get("/api/channels/prefs")
    }

    /// `PUT /api/channels/prefs`: the answer is the prefs as saved.
    public func setChannelPrefs(_ prefs: ChannelPrefs) async throws -> ChannelPrefs {
        try await send("PUT", "/api/channels/prefs", body: prefs)
    }

    /// `GET /api/channels/{id}/guide?hours=`: the programmes from the one on air.
    public func channelGuide(id: Int64, hours: Int = 6) async throws -> ChannelGuide {
        try await get("/api/channels/\(id)/guide", query: [URLQueryItem(name: "hours", value: String(hours))])
    }

    /// `GET /api/channels/epg?from=&hours=`: every channel's programmes
    /// overlapping `[from, from + hours)` (the server clamps `from` to
    /// now − 12 h … now + 47 h and `hours` to 1…24).
    public func channelEPG(from: Date, hours: Int) async throws -> ChannelEPGWindow {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return try await get("/api/channels/epg", query: [URLQueryItem(name: "from", value: f.string(from: from)),
                                                         URLQueryItem(name: "hours", value: String(min(24, max(1, hours))))])
    }

    /// `PUT` / `DELETE /api/channels/{id}/favorite`: the channel in or out of
    /// this profile's «Избранное» (idempotent).
    public func setChannelFavorite(id: Int64, _ on: Bool) async throws {
        try await sendNoContent(on ? "PUT" : "DELETE", "/api/channels/\(id)/favorite", body: nil as EmptyBody?)
    }

    /// `PUT /api/channels/last`: the channel tuned in (a TV's «last channel»,
    /// not media progress: the server writes nothing else).
    public func setLastChannel(id: Int64) async throws {
        try await sendNoContent("PUT", "/api/channels/last", body: LastChannelBody(channelId: id))
    }

    /// `POST /api/channels/opened`: «ТВ» opened (the server refreshes the
    /// external sources marked «при открытии» whose last refresh is over an
    /// hour old). Not a viewing record: it writes nothing about the profile.
    public func channelsOpened() async throws {
        try await sendNoContent("POST", "/api/channels/opened", body: nil as EmptyBody?)
    }

    /// The URL AVPlayer opens for an external channel's source: the
    /// provider's own (absolute) as given, or Antresol's redirect path on
    /// the active address (without `mk`: `MediaKeyProvider.keyed` adds it;
    /// a provider URL never gets the key). nil for a URL that is neither.
    public func externalStreamURL(_ source: StreamSource) async -> URL? {
        if source.isServerPath { return await url(source.url) }
        guard let u = URL(string: source.url), let scheme = u.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return nil }
        return u
    }

    /// The live stream of a channel on the active address (without `mk`:
    /// `MediaKeyProvider.keyed` adds it for AVPlayer, after `q`). A quality
    /// other than «Авто» goes as `q` (auto | original | 1080 | 720 | 480);
    /// the server carries it into every URI of the playlists.
    public func liveURL(channelId: Int64, quality: String = "auto") async -> URL {
        await url(Channels.livePath(channelId), query: Channels.liveQuery(quality: quality))
    }

    /// `GET /api/channels/live/quality?q=`: what a channel plays at for
    /// this choice here (`applied`, `remote` away from home), for «Авто · 720p».
    public func liveQuality(_ quality: String) async throws -> QualityInfo {
        try await get("/api/channels/live/quality", query: [URLQueryItem(name: "q", value: quality)])
    }
}

struct LastChannelBody: Encodable, Sendable {
    var channelId: Int64
}

/// The first request for a channel's live playlist starts its encoder: the
/// server holds it up to ~20 s, or answers 503 with a short `Retry-After`
/// («Канал запускается…») until the first segments exist. AVPlayer treats
/// a 503 as fatal, so the player fetches the playlist itself until it is
/// there, then hands the URL to AVPlayer.
///
/// A 503 with a long `Retry-After` (the server is at its limit of channels
/// at once) or none (nothing to show) is not a start: it throws with the
/// server's own message, as every other error does.
public enum LiveWaiter {
    /// The longest `Retry-After` that still means «starting» (the server sends 2).
    public static let startingRetryMax: TimeInterval = 10
    /// The shortest pause between tries.
    static let minimumRetry: TimeInterval = 0.05

    /// GETs the keyed `url` until it answers 200 and returns that answer
    /// (the master playlist: the player reads its renditions from it).
    /// `starting` is called before each wait. Running out of `timeout`
    /// throws the last 503. `now` and `sleep` are the clock (tests pass
    /// their own, as `playTrailer`'s do).
    @discardableResult
    public static func wait(url: URL, using session: URLSession, timeout: TimeInterval = 60,
                            starting: @Sendable () async -> Void = {},
                            now: @Sendable () -> Date = { Date() },
                            sleep: @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }) async throws -> Data {
        let deadline = now().addingTimeInterval(timeout)
        while true {
            let (data, http) = try await PlaylistWaiter.get(url, using: session, remaining: deadline.timeIntervalSince(now()))
            if (200..<300).contains(http.statusCode) { return data }
            let error = APIError.from(status: http.statusCode, headers: http, body: data)
            guard http.statusCode == 503, let pause = PlaylistWaiter.retryAfter(http), pause <= startingRetryMax else {
                throw error
            }
            let remaining = deadline.timeIntervalSince(now())
            guard remaining > 0 else { throw error }
            await starting()
            try await sleep(min(max(pause, minimumRetry), remaining))
        }
    }
}
