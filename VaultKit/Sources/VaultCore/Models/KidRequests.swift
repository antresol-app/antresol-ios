import Foundation

// A kid profile asks a parent for what the library lacks (the server's
// `/api/requests…`, the web's «Попросить»): `GET /api/requests/search` finds
// the titles a kid may ask for, `POST /api/requests` asks, `GET
// /api/requests/mine` lists what the profile asked and what was answered.

/// A kid's request and where it stands.
public struct KidRequest: Decodable, Sendable, Hashable, Identifiable {
    /// `inLibrary` is derived by the server: the library has the title now.
    public enum Status: String, Sendable, Hashable {
        case pending, approved, declined
        case inLibrary = "in_library"
    }

    public var id: Int64
    /// Names the title (`tmdb:603`, `ext:…`, `name:…`): one request per kid and key.
    public var key: String
    /// `movie`, `series`, `music`, `book`, `audiobook`, `comic`.
    public var kind: String
    public var tmdbId: Int64
    public var title: String
    /// The artist or the author.
    public var subtitle: String?
    public var year: Int?
    /// Movies and series only: albums and books come without a cover.
    public var poster: String?
    public var status: Status
    /// Why a parent declined ("" and nil: not said).
    public var reason: String?
    public var libraryItemId: Int64?
    public var createdAt: Date?
    /// The title is above the profile's age limit now: no title or cover.
    public var hidden: Bool

    public init(id: Int64, key: String, kind: String, tmdbId: Int64 = 0, title: String, subtitle: String? = nil, year: Int? = nil,
                poster: String? = nil, status: Status = .pending, reason: String? = nil, libraryItemId: Int64? = nil,
                createdAt: Date? = nil, hidden: Bool = false) {
        self.id = id
        self.key = key
        self.kind = kind
        self.tmdbId = tmdbId
        self.title = title
        self.subtitle = subtitle
        self.year = year
        self.poster = poster
        self.status = status
        self.reason = reason
        self.libraryItemId = libraryItemId
        self.createdAt = createdAt
        self.hidden = hidden
    }

    private enum CodingKeys: String, CodingKey {
        case id, key, kind, tmdbId, title, subtitle, year, poster, status, reason, libraryItemId, createdAt, hidden
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int64.self, forKey: .id)
        key = try c.decode(String.self, forKey: .key)
        kind = try c.decode(String.self, forKey: .kind)
        tmdbId = (try? c.decodeIfPresent(Int64.self, forKey: .tmdbId)) ?? 0
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        subtitle = try? c.text(.subtitle)
        year = (try? c.decodeIfPresent(Int.self, forKey: .year)).flatMap { $0 > 0 ? $0 : nil }
        poster = try? c.text(.poster)
        // a status this app does not know is a question still open
        status = (try? c.decodeIfPresent(String.self, forKey: .status)).flatMap(Status.init(rawValue:)) ?? .pending
        reason = try? c.text(.reason)
        libraryItemId = (try? c.decodeIfPresent(Int64.self, forKey: .libraryItemId)).flatMap { $0 > 0 ? $0 : nil }
        createdAt = try? c.decodeIfPresent(Date.self, forKey: .createdAt)
        hidden = (try? c.decodeIfPresent(Bool.self, forKey: .hidden)) ?? false
    }

    /// The video kinds have a page of their own (the title's); music and books do not.
    public var isVideo: Bool { kind == "movie" || kind == "series" }

    /// The key a request is kept under (kind and the server's key).
    public var slot: String { RequestState.slot(kind: kind, key: key) }
}

/// The `kidRequest` field of a kid's search result and title page: the
/// title's key, whether it may be asked for (`blocked`: why not, in the
/// profile's language) and the profile's request of it (nil: none yet).
public struct RequestState: Decodable, Sendable, Hashable {
    public var key: String
    public var allowed: Bool
    public var blocked: String?
    public var request: KidRequest?

    public init(key: String, allowed: Bool = true, blocked: String? = nil, request: KidRequest? = nil) {
        self.key = key
        self.allowed = allowed
        self.blocked = blocked
        self.request = request
    }

    private enum CodingKeys: String, CodingKey { case key, allowed, blocked, request }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = try c.decode(String.self, forKey: .key)
        allowed = (try? c.decodeIfPresent(Bool.self, forKey: .allowed)) ?? true
        blocked = try? c.text(.blocked)
        request = try? c.decodeIfPresent(KidRequest.self, forKey: .request)
    }

    /// Kind and key as one string: what the app keeps a profile's requests by.
    public static func slot(kind: String, key: String) -> String { kind + "|" + key }
}

/// What `GET /api/requests/search?kind=` searches: movies and series
/// (`video`, TMDB), or the catalogue of one more kind.
public enum RequestSearchKind: String, Sendable, Hashable, CaseIterable {
    case video, music, book, audiobook, comic
}

/// A title a kid may ask for, with where its request stands.
public struct KidCandidate: Decodable, Sendable, Hashable, Identifiable {
    public var kind: String
    public var tmdbId: Int64
    /// The catalogue's id (albums, books).
    public var extId: String?
    public var title: String
    public var subtitle: String?
    public var year: Int?
    /// Movies and series only.
    public var poster: String?
    public var aliases: [String]
    public var kidRequest: RequestState?

    public var id: String { [kind, String(tmdbId), extId ?? "", title].joined(separator: "|") }

    public init(kind: String, tmdbId: Int64 = 0, extId: String? = nil, title: String, subtitle: String? = nil, year: Int? = nil,
                poster: String? = nil, aliases: [String] = [], kidRequest: RequestState? = nil) {
        self.kind = kind
        self.tmdbId = tmdbId
        self.extId = extId
        self.title = title
        self.subtitle = subtitle
        self.year = year
        self.poster = poster
        self.aliases = aliases
        self.kidRequest = kidRequest
    }

    private enum CodingKeys: String, CodingKey { case kind, tmdbId, extId, title, subtitle, year, poster, aliases, kidRequest }

    /// A result without a kind or a name does not decode (the list drops it).
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(String.self, forKey: .kind)
        title = try c.decode(String.self, forKey: .title).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !kind.isEmpty, !title.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .title, in: c, debugDescription: "not a title")
        }
        tmdbId = (try? c.decodeIfPresent(Int64.self, forKey: .tmdbId)) ?? 0
        extId = try? c.text(.extId)
        subtitle = try? c.text(.subtitle)
        year = (try? c.decodeIfPresent(Int.self, forKey: .year)).flatMap { $0 > 0 ? $0 : nil }
        poster = try? c.text(.poster)
        aliases = (try? c.decodeIfPresent([String].self, forKey: .aliases)) ?? []
        kidRequest = try? c.decodeIfPresent(RequestState.self, forKey: .kidRequest)
    }

    public var isVideo: Bool { kind == "movie" || kind == "series" }

    /// The request this result makes when asked for.
    public var ask: KidRequestAsk {
        isVideo
            ? KidRequestAsk(kind: kind, tmdbId: tmdbId, title: title)
            : KidRequestAsk(kind: kind, extId: extId, title: title, subtitle: kind == "comic" ? nil : subtitle, year: year, aliases: aliases)
    }
}

/// The body of `POST /api/requests`: a TMDB title by its id, an album or a
/// book as the catalogue showed it.
public struct KidRequestAsk: Encodable, Sendable, Hashable {
    public var kind: String
    public var tmdbId: Int64?
    public var extId: String?
    public var title: String
    public var subtitle: String?
    public var year: Int?
    public var aliases: [String]?

    public init(kind: String, tmdbId: Int64? = nil, extId: String? = nil, title: String, subtitle: String? = nil, year: Int? = nil,
                aliases: [String]? = nil) {
        self.kind = kind
        self.tmdbId = tmdbId
        self.extId = extId
        self.title = title
        self.subtitle = subtitle
        self.year = year
        self.aliases = aliases
    }
}
