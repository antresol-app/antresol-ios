import Foundation

extension APIClient {
    /// `POST /api/play/{fileId}`: direct or HLS, with the tracks.
    public func play(fileId: Int64, _ request: PlayRequest) async throws -> PlayResponse {
        try await send("POST", "/api/play/\(fileId)", body: request)
    }

    /// `GET /api/files/{id}/segments`: the recap, intro and credits of a
    /// library file, as a play would give them, without opening a play (a
    /// saved copy keeps them). A server without it answers 404.
    public func fileSegments(fileId: Int64) async throws -> [PlaySegment] {
        let r: FileSegments = try await get("/api/files/\(fileId)/segments")
        return r.segments
    }

    /// `GET /api/me/screen-time`: the profile's «Экранное время» today.
    public func screenTime() async throws -> ScreenTimeStatus {
        try await get("/api/me/screen-time")
    }

    /// `PUT /api/hls/{session}`: the heartbeat (every 20 s while the player is open).
    public func touchHLS(_ id: String) async throws -> HLSStatus {
        try await send("PUT", "/api/hls/\(Self.segment(id))", body: nil as EmptyBody?)
    }

    /// `DELETE /api/hls/{session}`.
    public func stopHLS(_ id: String) async throws {
        try await sendNoContent("DELETE", "/api/hls/\(Self.segment(id))", body: nil as EmptyBody?)
    }

    /// `PUT /api/progress/{itemId}`. Callers go through `ProgressSync`, which
    /// queues the write first and stamps its source time.
    public func saveProgress(itemId: Int64, _ body: ProgressBody) async throws {
        try await sendNoContent("PUT", "/api/progress/\(itemId)", body: body)
    }

    /// `GET /api/progress/{itemId}`.
    public func progress(itemId: Int64) async throws -> ServerProgress {
        try await get("/api/progress/\(itemId)")
    }

    /// `GET /api/me/playback-prefs`: the profile's «Звук и субтитры».
    public func playbackPrefs() async throws -> PlaybackPrefs {
        try await get("/api/me/playback-prefs")
    }

    /// `PUT /api/me/playback-prefs/prefer-cleaned`: «Выбирать очищенную
    /// озвучку», kept apart from the defaults (the household's stay followed);
    /// the answer is the prefs as they are now.
    public func setPreferCleaned(_ on: Bool) async throws -> PlaybackPrefs {
        try await send("PUT", "/api/me/playback-prefs/prefer-cleaned", body: PreferCleanedBody(on: on))
    }

    /// `PUT /api/me/playback-prefs/auto-skip`: «Пропускать сам» on or off for
    /// one kind; the other kinds stay as they are (the other devices' too).
    /// The answer is the prefs as they are now.
    public func setAutoSkip(_ kind: PlaySegment.Kind, _ on: Bool) async throws -> PlaybackPrefs {
        try await send("PUT", "/api/me/playback-prefs/auto-skip", body: [kind.rawValue: on])
    }

    /// `GET /api/items/{id}/track-prefs`: the profile's track defaults, what
    /// it chose in the item's series and its files' subtitle offsets.
    public func trackPrefs(itemId: Int64) async throws -> TrackPrefs {
        try await get("/api/items/\(itemId)/track-prefs")
    }

    /// `PUT /api/items/{id}/track-prefs`: a choice in the tracks menu, kept
    /// for the item's series (a movie keeps nothing).
    public func rememberTrack(itemId: Int64, _ choice: RememberedTrack) async throws {
        let body: RememberBody
        switch choice {
        case .audio(let c): body = RememberBody(audio: c)
        case .subtitle(let c): body = RememberBody(subtitle: c)
        case .subtitlesOff: body = RememberBody(subtitleOff: true)
        }
        try await sendNoContent("PUT", "/api/items/\(itemId)/track-prefs", body: body)
    }

    /// `PUT /api/files/{id}/subtitle-offset`: «Субтитры раньше / позже» for
    /// this profile; the answer is the value kept.
    public func setSubtitleOffset(fileId: Int64, ms: Int) async throws -> Int {
        let r: SubtitleOffsetBody = try await send("PUT", "/api/files/\(fileId)/subtitle-offset", body: SubtitleOffsetBody(offsetMs: ms))
        return r.offsetMs
    }

    /// `POST /api/auth/media-key` (native sessions only).
    public func mediaKey() async throws -> MediaKey {
        try await send("POST", "/api/auth/media-key", body: nil as EmptyBody?)
    }

    /// The whole WebVTT text of a subtitle track. `path` is `SubTrack.url`
    /// exactly as the server gave it (an external track keeps its `?src=`).
    /// The first extraction of an embedded track can take minutes: a 503
    /// and a partial answer are asked again, honouring `Retry-After`.
    public func subtitles(path: String) async throws -> String {
        while true {
            let part = try await subtitlePart(path: path)
            if !part.partial { return part.text }
            try await Task.sleep(for: .seconds(part.retryAfter))
        }
    }

    /// The WebVTT text of a track as the server has it now: while a long
    /// extraction runs, the cues so far (`partial`, ask again after
    /// `retryAfter`); a 503 (nothing yet) is waited out here.
    public func subtitlePart(path: String) async throws -> SubtitlePart {
        let base = await base()
        let url = Self.url(base: base, relative: path)
        var retries = 0
        while true {
            var req = URLRequest(url: url)
            req.cachePolicy = .reloadIgnoringLocalCacheData
            let (signed, session) = try await authorize(req, active: base)
            var authorized = signed
            // this caller asks again for a partial answer: the server may answer with the cues so far at once
            if let caps = authorized.value(forHTTPHeaderField: "X-Vault-Caps") {
                authorized.setValue(caps + ",subs-partial", forHTTPHeaderField: "X-Vault-Caps")
            }
            let data: Data
            let response: URLResponse
            do {
                (data, response) = try await session.data(for: authorized)
            } catch {
                throw APIError.transport(error)
            }
            if let http = response as? HTTPURLResponse, http.statusCode == 503, retries < Self.subtitleRetries {
                retries += 1
                let pause = min(PlaylistWaiter.retryAfter(http) ?? Self.subtitleRetryDefault, Self.subtitleRetryMax)
                try await Task.sleep(for: .seconds(pause))
                continue
            }
            _ = try await check(response, for: authorized) { data }
            let http = response as? HTTPURLResponse
            let partial = http?.value(forHTTPHeaderField: "X-Vault-Partial") == "1"
            let pause = http.flatMap { PlaylistWaiter.retryAfter($0) } ?? Self.subtitleRetryDefault
            return SubtitlePart(text: String(decoding: data, as: UTF8.self), partial: partial,
                                retryAfter: min(pause, Self.subtitleRetryMax))
        }
    }

    static let subtitleRetries = 300 // internal for tests
    /// The server sends `Retry-After: 3` for a slow extraction.
    static let subtitleRetryDefault: TimeInterval = 5
    static let subtitleRetryMax: TimeInterval = 30

    /// A server-relative path that may carry a query (`/api/subs/9/1000.vtt?src=42`)
    /// on `base`. The query is kept byte for byte.
    static func url(base: URL, relative: String) -> URL {
        let parts = relative.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        var c = URLComponents(url: url(base: base, path: String(parts[0])), resolvingAgainstBaseURL: false)!
        if parts.count == 2 { c.percentEncodedQuery = String(parts[1]) }
        return c.url!
    }

    /// One path segment (session ids are hex; this keeps a stray `/` out).
    static func segment(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) ?? s
    }
}

/// A subtitle track's text as the server has it now (`Endpoints.subtitlePart`).
public struct SubtitlePart: Sendable, Equatable {
    public var text: String
    /// The extraction is still running: more cues later.
    public var partial: Bool
    /// When to ask again (seconds).
    public var retryAfter: TimeInterval
}

/// `PUT /api/me/playback-prefs/prefer-cleaned` body.
struct PreferCleanedBody: Encodable, Sendable {
    var on: Bool
}

/// The answer of `GET /api/files/{id}/segments`.
struct FileSegments: Decodable {
    var segments: [PlaySegment]
}
