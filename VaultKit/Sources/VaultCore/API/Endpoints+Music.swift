import Foundation

extension APIClient {
    /// `GET /api/music/home`: only the cards the app can open, each once (`MusicHome.openable`).
    public func musicHome() async throws -> MusicHome {
        let home: MusicHome = try await get("/api/music/home")
        return home.openable
    }

    /// `GET /api/music/albums?sort&limit&offset[&artist][&starred=1]`.
    public func albums(sort: String = "added", limit: Int = 100, offset: Int = 0, artistId: Int64? = nil,
                       starred: Bool = false) async throws -> ItemsPage {
        var query = [URLQueryItem(name: "sort", value: sort), URLQueryItem(name: "limit", value: String(limit))]
        if offset > 0 { query.append(URLQueryItem(name: "offset", value: String(offset))) }
        if let artistId { query.append(URLQueryItem(name: "artist", value: String(artistId))) }
        if starred { query.append(URLQueryItem(name: "starred", value: "1")) }
        return try await get("/api/music/albums", query: query)
    }

    /// `GET /api/music/albums/{id}`.
    public func album(id: Int64) async throws -> AlbumDetail {
        try await get("/api/music/albums/\(id)")
    }

    /// `GET /api/music/artists?limit&offset`.
    public func artists(limit: Int = 100, offset: Int = 0) async throws -> ItemsPage {
        var query = [URLQueryItem(name: "limit", value: String(limit))]
        if offset > 0 { query.append(URLQueryItem(name: "offset", value: String(offset))) }
        return try await get("/api/music/artists", query: query)
    }

    /// `GET /api/music/artists/{id}`.
    public func artist(id: Int64) async throws -> ArtistDetail {
        try await get("/api/music/artists/\(id)")
    }

    /// `GET /api/music/songs?limit&offset[&starred=1]` («Избранное»: the
    /// profile's starred songs, newest star first).
    public func songs(limit: Int = 100, offset: Int = 0, starred: Bool = false) async throws -> SongsPage {
        var query = [URLQueryItem(name: "limit", value: String(limit))]
        if offset > 0 { query.append(URLQueryItem(name: "offset", value: String(offset))) }
        if starred { query.append(URLQueryItem(name: "starred", value: "1")) }
        return try await get("/api/music/songs", query: query)
    }

    /// `GET /api/music/tracks/{id}`: one song as the profile sees it (its star now).
    public func track(id: Int64) async throws -> TrackDTO {
        try await get("/api/music/tracks/\(id)")
    }

    /// `GET /api/music/tracks/{id}/lyrics`: the song's words ("" when none),
    /// `synced` for LRC time tags.
    public func lyrics(trackId: Int64) async throws -> LyricsDTO {
        try await get("/api/music/tracks/\(trackId)/lyrics")
    }

    /// «Раньше» / «Позже»: `PUT /api/music/tracks/{id}/lyrics/offset
    /// {offsetMs}` sets the track's lyrics offset for every profile (not
    /// from a kid's). The stored value (the server clamps it to ±10 s), or
    /// nil when the answer has no body (demo mode).
    public func setLyricsOffset(trackId: Int64, offsetMs: Int) async throws -> Int? {
        let r: LyricsOffsetBody? = try await sendOptional("PUT", "/api/music/tracks/\(trackId)/lyrics/offset",
                                                          body: LyricsOffsetBody(offsetMs: offsetMs))
        return r?.offsetMs
    }

    /// `GET /api/music/playlists` (the profile's own).
    public func playlists() async throws -> [PlaylistDTO] {
        let page: PlaylistsPage = try await get("/api/music/playlists")
        return page.items
    }

    /// `GET /api/music/playlists/{id}`.
    public func playlist(id: Int64) async throws -> PlaylistDetail {
        try await get("/api/music/playlists/\(id)")
    }

    /// «Новый плейлист»: `POST /api/music/playlists {name, trackIds}`. The
    /// new playlist, or nil when the answer has no body (demo mode).
    public func createPlaylist(name: String, trackIds: [Int64]) async throws -> PlaylistDTO? {
        try await sendOptional("POST", "/api/music/playlists", body: CreatePlaylistBody(name: name, trackIds: trackIds))
    }

    /// «Добавить в плейлист»: `PATCH /api/music/playlists/{id} {append}`
    /// (the answer, the updated playlist, is not needed).
    public func appendToPlaylist(id: Int64, trackIds: [Int64]) async throws {
        try await sendNoContent("PATCH", "/api/music/playlists/\(id)", body: AppendBody(append: trackIds))
    }

    /// Renames, removes songs (stored positions) or reorders (the stored
    /// positions in the new order): `PATCH /api/music/playlists/{id}`.
    public func editPlaylist(id: Int64, name: String? = nil, remove: [Int]? = nil, order: [Int]? = nil) async throws {
        try await sendNoContent("PATCH", "/api/music/playlists/\(id)", body: EditPlaylistBody(name: name, remove: remove, order: order))
    }

    /// «Удалить плейлист»: `DELETE /api/music/playlists/{id}`.
    public func deletePlaylist(id: Int64) async throws {
        try await sendNoContent("DELETE", "/api/music/playlists/\(id)", body: Optional<EmptyBody>.none)
    }

    /// `GET /api/music/shuffle?source=…`: up to 500 random tracks of the
    /// source the profile may hear (404 «Не найдено» when there are none).
    public func shuffle(_ source: ShuffleSource) async throws -> [TrackDTO] {
        let body: ShuffleBody = try await get("/api/music/shuffle", query: source.queryItems)
        return body.tracks
    }

    /// `GET /api/music/genres`: the genres of the visible albums, most songs first.
    public func genres() async throws -> [GenreDTO] {
        let body: GenresBody = try await get("/api/music/genres")
        return body.genres
    }

    /// «В избранное»: `POST` (on) or `DELETE` (off) `/api/music/star/{id}`
    /// (a track, an album or an artist).
    public func setStar(id: Int64, on: Bool) async throws {
        try await sendNoContent(on ? "POST" : "DELETE", "/api/music/star/\(id)", body: on ? EmptyBody() : nil)
    }

    /// `POST /api/music/plays {trackId, at}`. `at` is server time. Callers go
    /// through `PlaySync`, which queues the play first and corrects its time.
    public func recordPlay(trackId: Int64, at: Date) async throws {
        try await sendNoContent("POST", "/api/music/plays", body: PlayBody(trackId: trackId, at: at))
    }
}

private struct CreatePlaylistBody: Encodable {
    var name: String
    var trackIds: [Int64]
}

private struct AppendBody: Encodable {
    var append: [Int64]
}

private struct PlayBody: Encodable {
    var trackId: Int64
    var at: Date
}

private struct EditPlaylistBody: Encodable {
    var name: String?
    var remove: [Int]?
    var order: [Int]?
}

private struct LyricsOffsetBody: Codable {
    var offsetMs: Int
}

public struct LyricsDTO: Codable, Sendable, Hashable {
    public var lyrics: String
    public var synced: Bool
    /// The track's correction of the synced words: milliseconds added to
    /// every line time (positive: later), on top of the LRC's own
    /// «[offset:]». 0 when unset (and from servers before it).
    public var offsetMs: Int

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        lyrics = try c.decodeIfPresent(String.self, forKey: .lyrics) ?? ""
        synced = try c.decodeIfPresent(Bool.self, forKey: .synced) ?? false
        offsetMs = try c.decodeIfPresent(Int.self, forKey: .offsetMs) ?? 0
    }
}
