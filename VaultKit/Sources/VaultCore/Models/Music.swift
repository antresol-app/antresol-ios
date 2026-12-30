import Foundation

// The music shapes of the API (internal/api/music_handlers.go). Arrays
// decode a missing or null value as empty.

extension TrackDTO {
    public init(id: Int64, title: String, artist: String = "", artistId: Int64 = 0, albumId: Int64 = 0, album: String = "",
                discNo: Int = 0, trackNo: Int = 0, durationMs: Int64 = 0, fileId: Int64 = 0, lossless: Bool = false,
                hasLyrics: Bool = false, cover: String? = nil, starred: Bool = false, cue: Bool = false,
                gainTrackDb: Double? = nil, gainAlbumDb: Double? = nil, peakTrack: Double? = nil, peakAlbum: Double? = nil) {
        self.id = id
        self.title = title
        self.artist = artist
        self.artistId = artistId
        self.albumId = albumId
        self.album = album
        self.discNo = discNo
        self.trackNo = trackNo
        self.durationMs = durationMs
        self.fileId = fileId
        self.lossless = lossless
        self.hasLyrics = hasLyrics
        self.cover = cover
        self.starred = starred
        self.cue = cue
        self.gainTrackDb = gainTrackDb
        self.gainAlbumDb = gainAlbumDb
        self.peakTrack = peakTrack
        self.peakAlbum = peakAlbum
    }
}

/// `GET /api/music/home`: «Недавно добавленные», «Слушали недавно»,
/// «Артисты», «Плейлисты» (only the non-empty ones, in the server's order).
public struct MusicHome: Codable, Sendable, Hashable {
    public var shelves: [Shelf]

    public init(shelves: [Shelf]) {
        self.shelves = shelves
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        shelves = try c.list(.shelves)
    }

    /// What the app shows: `Shelf.openable` shelves.
    public var openable: MusicHome {
        MusicHome(shelves: shelves.openable)
    }
}

public struct ArtistRef: Codable, Sendable, Hashable {
    public var id: Int64
    public var name: String

    public init(id: Int64, name: String) {
        self.id = id
        self.name = name
    }
}

/// `GET /api/music/albums/{id}`.
public struct AlbumDetail: Codable, Sendable, Hashable {
    public var card: Card
    public var artist: ArtistRef
    public var year: Int
    public var genres: [String]
    public var durationMs: Int64
    public var trackCount: Int
    /// «Lossless · FLAC», «AAC 256 кбит/с» (the server's words).
    public var quality: String
    public var tracks: [TrackDTO]
    public var starred: Bool

    public init(card: Card, artist: ArtistRef, year: Int = 0, genres: [String] = [], durationMs: Int64 = 0, trackCount: Int = 0,
                quality: String = "", tracks: [TrackDTO] = [], starred: Bool = false) {
        self.card = card
        self.artist = artist
        self.year = year
        self.genres = genres
        self.durationMs = durationMs
        self.trackCount = trackCount
        self.quality = quality
        self.tracks = tracks
        self.starred = starred
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        card = try c.decode(Card.self, forKey: .card)
        artist = try c.decode(ArtistRef.self, forKey: .artist)
        year = try c.decodeIfPresent(Int.self, forKey: .year) ?? 0
        genres = try c.list(.genres)
        durationMs = try c.decodeIfPresent(Int64.self, forKey: .durationMs) ?? 0
        trackCount = try c.decodeIfPresent(Int.self, forKey: .trackCount) ?? 0
        quality = try c.decodeIfPresent(String.self, forKey: .quality) ?? ""
        tracks = try c.list(.tracks)
        starred = try c.decodeIfPresent(Bool.self, forKey: .starred) ?? false
    }
}

/// `GET /api/music/artists/{id}`.
public struct ArtistDetail: Codable, Sendable, Hashable {
    public var card: Card
    public var albums: [Card]
    public var topTracks: [TrackDTO]
    /// Albums of other artists this one appears on.
    public var appearsOn: [Card]

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        card = try c.decode(Card.self, forKey: .card)
        albums = try c.list(.albums)
        topTracks = try c.list(.topTracks)
        appearsOn = try c.list(.appearsOn)
    }
}

/// A playlist in lists (`GET /api/music/playlists`) and in its own page.
public struct PlaylistDTO: Codable, Sendable, Hashable, Identifiable {
    public var id: Int64
    public var name: String
    public var trackCount: Int
    public var durationMs: Int64
    /// The first album cover; nil when the playlist is empty.
    public var cover: String?
    /// Up to four album covers (the mosaic).
    public var covers: [String]
    public var updatedAt: Date?

    public init(id: Int64, name: String, trackCount: Int = 0, durationMs: Int64 = 0, cover: String? = nil, covers: [String] = [],
                updatedAt: Date? = nil) {
        self.id = id
        self.name = name
        self.trackCount = trackCount
        self.durationMs = durationMs
        self.cover = cover
        self.covers = covers
        self.updatedAt = updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int64.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        trackCount = try c.decodeIfPresent(Int.self, forKey: .trackCount) ?? 0
        durationMs = try c.decodeIfPresent(Int64.self, forKey: .durationMs) ?? 0
        cover = try c.text(.cover)
        covers = try c.list(.covers)
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt)
    }
}

/// `GET /api/music/playlists/{id}`: the entries the profile may see.
public struct PlaylistDetail: Codable, Sendable, Hashable {
    public var playlist: PlaylistDTO
    public var tracks: [TrackDTO]
    /// Each song's stored position (`idx`), what `remove` and `order` take;
    /// the row number when the server sent none.
    public var positions: [Int]

    public init(playlist: PlaylistDTO, tracks: [TrackDTO], positions: [Int]? = nil) {
        self.playlist = playlist
        self.tracks = tracks
        self.positions = positions ?? Array(tracks.indices)
    }

    private struct Position: Decodable { var idx: Int? }
    private enum CodingKeys: String, CodingKey { case playlist, tracks }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        playlist = try c.decode(PlaylistDTO.self, forKey: .playlist)
        tracks = try c.list(.tracks)
        let idx = ((try? c.decodeIfPresent([Position].self, forKey: .tracks)) ?? nil)?.map(\.idx) ?? []
        positions = idx.count == tracks.count && idx.allSatisfy({ $0 != nil }) ? idx.compactMap { $0 } : Array(tracks.indices)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(playlist, forKey: .playlist)
        try c.encode(tracks, forKey: .tracks)
    }

    /// Removes row `i` locally as the server does: later positions shift down.
    public mutating func remove(at i: Int) {
        guard tracks.indices.contains(i) else { return }
        let gone = positions[i]
        tracks.remove(at: i)
        positions.remove(at: i)
        positions = positions.map { $0 > gone ? $0 - 1 : $0 }
        playlist.trackCount = max(0, playlist.trackCount - 1)
    }

    /// Moves rows; the visible slots keep ascending positions. Returns the
    /// `order` to send (the old positions in the new order).
    public mutating func move(fromOffsets: IndexSet, toOffset: Int) -> [Int] {
        var pairs = Array(zip(tracks, positions))
        let moving = fromOffsets.sorted().map { pairs[$0] }
        let dest = toOffset - fromOffsets.filter { $0 < toOffset }.count
        for i in fromOffsets.sorted(by: >) { pairs.remove(at: i) }
        pairs.insert(contentsOf: moving, at: min(max(dest, 0), pairs.count))
        let order = pairs.map(\.1)
        tracks = pairs.map(\.0)
        positions = order.sorted()
        return order
    }
}

/// `GET /api/music/songs`.
public struct SongsPage: Codable, Sendable, Hashable {
    public var items: [TrackDTO]
    public var total: Int

    public init(items: [TrackDTO], total: Int) {
        self.items = items
        self.total = total
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = try c.list(.items)
        total = try c.decodeIfPresent(Int.self, forKey: .total) ?? items.count
    }
}

/// `GET /api/music/playlists`.
struct PlaylistsPage: Decodable {
    var items: [PlaylistDTO]

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = try c.list(.items)
    }

    private enum CodingKeys: String, CodingKey { case items }
}

/// What `GET /api/music/shuffle` mixes: the whole library, one genre (by
/// name, case-insensitive on the server) or an artist's catalogue
/// (compilation appearances included).
public enum ShuffleSource: Hashable, Sendable {
    case all
    case genre(String)
    case artist(Int64)

    /// `source=all`, `source=genre&genre=<name>`, `source=artist&artist=<id>`.
    public var queryItems: [URLQueryItem] {
        switch self {
        case .all: [URLQueryItem(name: "source", value: "all")]
        case .genre(let name): [URLQueryItem(name: "source", value: "genre"), URLQueryItem(name: "genre", value: name)]
        case .artist(let id): [URLQueryItem(name: "source", value: "artist"), URLQueryItem(name: "artist", value: String(id))]
        }
    }
}

/// A genre of `GET /api/music/genres`: the profile's visible albums with it
/// and their songs.
public struct GenreDTO: Codable, Sendable, Hashable {
    public var name: String
    public var albums: Int
    public var songs: Int

    public init(name: String, albums: Int, songs: Int) {
        self.name = name
        self.albums = albums
        self.songs = songs
    }
}

/// `GET /api/music/shuffle`.
struct ShuffleBody: Decodable {
    var tracks: [TrackDTO]

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tracks = try c.list(.tracks)
    }

    private enum CodingKeys: String, CodingKey { case tracks }
}

/// `GET /api/music/genres`.
struct GenresBody: Decodable {
    var genres: [GenreDTO]

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        genres = try c.list(.genres)
    }

    private enum CodingKeys: String, CodingKey { case genres }
}
