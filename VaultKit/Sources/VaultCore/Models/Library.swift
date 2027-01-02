import Foundation

// The library shapes of the API (internal/api/library_handlers.go,
// library_cards.go; web/src/api/types.ts). Field names follow the captured
// fixtures. Go writes a nil slice as `null`, so every array decodes a missing
// or null value as empty.

extension KeyedDecodingContainer {
    func list<T: Decodable>(_ key: Key) throws -> [T] {
        try decodeIfPresent([T].self, forKey: key) ?? []
    }

    /// An empty string is "none" (`"poster": ""`).
    func text(_ key: Key) throws -> String? {
        guard let s = try decodeIfPresent(String.self, forKey: key), !s.isEmpty else { return nil }
        return s
    }
}

/// A tile on a shelf, in a grid, in the hero or in search results.
public struct Card: Codable, Sendable, Hashable, Identifiable {
    /// The library item's id. 0 is a title off the library (a TMDB card of
    /// «Вышло новое», an addon's «Продолжить», the Family's online places; a
    /// card without an id reads as one): no item page opens it. `isOnline` says
    /// whether it has a TMDB id to open a title page by (`Route.of`);
    /// `Shelf.openable` leaves it out, `Shelf.openableOnline` keeps such a one.
    public var id: Int64
    /// movie, series, season, episode, artist, album, track, book, audiobook,
    /// comic, comic_volume, playlist.
    public var kind: String
    public var title: String
    public var subtitle: String
    public var year: Int?
    /// Image references (`/api/images/…`, a bare name or a URL); "" = none.
    public var poster: String
    public var backdrop: String
    public var logo: String
    /// 0…1
    public var progress: Double
    /// Facts worth a chip for the kind: «FLAC 24/96», «4K», «RU», «EPUB».
    public var badges: [String]
    /// Episodes, seasons and comic volumes: the parent.
    public var seriesId: Int64?
    /// False for a TMDB title that is not in the library (a full server's
    /// «Похожие» or collection; id 0): the app does not show those.
    public var onServer: Bool
    /// The profile finished the movie or episode, or every episode of the
    /// series or season (every card endpoint; omitted when false).
    public var watched: Bool
    /// An episode's own 16:9 picture (its still, else a frame of its video:
    /// `/api/images/frame/<id>`); "" for other kinds and older servers.
    public var thumb: String
    /// A title off the library (`id` 0) that Home lists with its TMDB id:
    /// «movie» or «series» (the server writes it as `kind` too), and the id its
    /// title page opens by. Empty for a library card.
    public var tmdbKind: String
    public var tmdbId: Int64
    /// A card of an addon's «Продолжить» (`/api/home?addons=1`): the addon
    /// that sent it (an id of the data, never named in the app), and its key
    /// as the server namespaced it («addon:<id>:<key>»); empty otherwise.
    public var addonId: String
    public var key: String
    /// A card of the Family profile's «Продолжить» that is a member's own
    /// place: whose it is and where (their place is taken before it plays).
    public var viewer: CardViewer?
    /// A «Продолжить» card's episode: its season (0: specials) and number; 0 when the
    /// server does not say (a film, an older server).
    public var season: Int
    public var episode: Int
    /// A «Продолжить» card's length in seconds (the time left is the rest past `progress`); 0: unknown.
    public var durationSec: Int

    public init(id: Int64, kind: String, title: String, subtitle: String = "", year: Int? = nil, poster: String = "",
                backdrop: String = "", logo: String = "", progress: Double = 0, badges: [String] = [], seriesId: Int64? = nil,
                onServer: Bool = true, watched: Bool = false, thumb: String = "", tmdbKind: String = "", tmdbId: Int64 = 0,
                addonId: String = "", key: String = "", viewer: CardViewer? = nil,
                season: Int = 0, episode: Int = 0, durationSec: Int = 0) {
        self.id = id
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.year = year
        self.poster = poster
        self.backdrop = backdrop
        self.logo = logo
        self.progress = progress
        self.badges = badges
        self.seriesId = seriesId
        self.onServer = onServer
        self.watched = watched
        self.thumb = thumb
        self.tmdbKind = tmdbKind
        self.tmdbId = tmdbId
        self.addonId = addonId
        self.key = key
        self.viewer = viewer
        self.season = season
        self.episode = episode
        self.durationSec = durationSec
    }

    enum CodingKeys: String, CodingKey {
        case id, kind, title, subtitle, year, poster, backdrop, logo, progress, badges, seriesId, onServer, watched, thumb
        case tmdbKind, tmdbId, addonId, key, viewer, season, episode, durationSec
    }

    /// A library item the app can open (not a TMDB title from outside it).
    public var inLibrary: Bool { id > 0 && onServer }

    /// «movie» or «series» of a title off the library (`tmdbKind`, else `kind`).
    public var titleKind: String { tmdbKind.isEmpty ? kind : tmdbKind }

    /// A movie or show the library does not have, with the TMDB id its title
    /// page opens by (an addon's «Продолжить», the Family's online places, a
    /// followed title of «Вышло новое»): no item page opens it, a title page does.
    public var isOnline: Bool {
        id == 0 && tmdbId > 0 && (titleKind == "movie" || titleKind == "series")
    }

    /// A card's identity on a shelf. A title off the library has no id: its
    /// addon's key names it (the same title from two addons is two cards),
    /// else its TMDB id.
    public var shelfKey: String {
        guard isOnline else { return "\(kind)-\(id)" }
        return key.isEmpty ? "tmdb-\(titleKind)-\(tmdbId)" : key
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // a card sent without an id is one off the library, not a reason to fail the response
        id = try c.decodeIfPresent(Int64.self, forKey: .id) ?? 0
        kind = try c.decode(String.self, forKey: .kind)
        title = try c.decode(String.self, forKey: .title)
        subtitle = try c.decodeIfPresent(String.self, forKey: .subtitle) ?? ""
        year = try c.decodeIfPresent(Int.self, forKey: .year)
        poster = try c.decodeIfPresent(String.self, forKey: .poster) ?? ""
        backdrop = try c.decodeIfPresent(String.self, forKey: .backdrop) ?? ""
        logo = try c.decodeIfPresent(String.self, forKey: .logo) ?? ""
        progress = try c.decodeIfPresent(Double.self, forKey: .progress) ?? 0
        badges = try c.decodeIfPresent([String].self, forKey: .badges) ?? []
        seriesId = try c.decodeIfPresent(Int64.self, forKey: .seriesId)
        onServer = try c.decodeIfPresent(Bool.self, forKey: .onServer) ?? true
        watched = try c.decodeIfPresent(Bool.self, forKey: .watched) ?? false
        thumb = try c.decodeIfPresent(String.self, forKey: .thumb) ?? ""
        tmdbKind = (try? c.decodeIfPresent(String.self, forKey: .tmdbKind)) ?? ""
        tmdbId = (try? c.decodeIfPresent(Int64.self, forKey: .tmdbId)) ?? 0
        addonId = (try? c.decodeIfPresent(String.self, forKey: .addonId)) ?? ""
        key = (try? c.decodeIfPresent(String.self, forKey: .key)) ?? ""
        viewer = try? c.decodeIfPresent(CardViewer.self, forKey: .viewer)
        season = max((try? c.decodeIfPresent(Int.self, forKey: .season)) ?? 0, 0)
        episode = max((try? c.decodeIfPresent(Int.self, forKey: .episode)) ?? 0, 0)
        durationSec = max((try? c.decodeIfPresent(Int.self, forKey: .durationSec)) ?? 0, 0)
    }
}

/// A Family member whose own place a «Продолжить» card of the Family profile
/// shows (`viewer`): who, and where in the card's title (0: not started; the
/// card is the one after what they finished).
public struct CardViewer: Codable, Sendable, Hashable {
    public var userId: Int64
    public var name: String
    public var avatar: String
    public var photo: String
    public var positionMs: Int64

    public init(userId: Int64, name: String, avatar: String = "", photo: String = "", positionMs: Int64 = 0) {
        self.userId = userId
        self.name = name
        self.avatar = avatar
        self.photo = photo
        self.positionMs = positionMs
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        userId = try c.decode(Int64.self, forKey: .userId)
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        avatar = (try? c.decodeIfPresent(String.self, forKey: .avatar)) ?? ""
        photo = (try? c.decodeIfPresent(String.self, forKey: .photo)) ?? ""
        positionMs = (try? c.decodeIfPresent(Int64.self, forKey: .positionMs)) ?? 0
    }

    private enum CodingKeys: String, CodingKey { case userId, name, avatar, photo, positionMs }
}

/// `GET /api/items/{id}/related`: the «Коллекция» and «Похожие» rows of a
/// movie's or series' page (web RelatedShelves.tsx).
public struct RelatedRows: Codable, Sendable, Hashable {
    public var similar: [Card]
    public var collection: CollectionRow?

    public init(similar: [Card] = [], collection: CollectionRow? = nil) {
        self.similar = similar
        self.collection = collection
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        similar = try c.list(.similar)
        collection = try c.decodeIfPresent(CollectionRow.self, forKey: .collection)
    }

    /// The rows the app shows: library titles only (a full server also
    /// sends TMDB titles it lacks, which open a page the app does not
    /// have); a collection with nothing but the title itself is no row.
    public func libraryOnly(itemId: Int64) -> RelatedRows {
        var out = RelatedRows(similar: similar.filter(\.inLibrary))
        if var col = collection {
            col.parts = col.parts.filter(\.inLibrary)
            if col.parts.contains(where: { $0.id != itemId }) { out.collection = col }
        }
        return out
    }
}

/// A movie's TMDB collection (a franchise), its parts in release order.
public struct CollectionRow: Codable, Sendable, Hashable {
    public var id: Int
    /// Without TMDB's «collection» word.
    public var name: String
    public var parts: [Card]

    public init(id: Int, name: String, parts: [Card]) {
        self.id = id
        self.name = name
        self.parts = parts
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        parts = try c.list(.parts)
    }
}

/// A row of Главная: `continue`, `recently-played`, `reading`,
/// `recent-movies`, `recent-series`, `watchlist`, in the server's order.
public struct Shelf: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var title: String
    public var cards: [Card]

    public init(id: String, title: String, cards: [Card]) {
        self.id = id
        self.title = title
        self.cards = cards
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        cards = try c.list(.cards)
    }

    /// The cards the app can show: library items, each once. «Вышло новое»
    /// (`tracked-new`) also lists followed titles that are not in the library
    /// as TMDB cards with id 0, which no page can open (`/api/items/0`) and
    /// which share kind and id: a row keyed by them (`shelfKey`) holds one
    /// identity several times, which SwiftUI treats as undefined.
    public var openable: Shelf {
        let kept = cards.openable
        return kept.count == cards.count ? self : Shelf(id: id, title: title, cards: kept)
    }

    /// `openable`, and the titles off the library that carry a TMDB id (an
    /// addon's «Продолжить», the Family's online places, a followed title of
    /// «Вышло новое»), each once: they open a title page (`Route.of`).
    public var openableOnline: Shelf {
        let kept = cards.openableOnline
        return kept.count == cards.count ? self : Shelf(id: id, title: title, cards: kept)
    }
}

extension Array where Element == Card {
    /// The cards that are in the library, the first of each kind and id.
    public var openable: [Card] {
        var seen = Set<String>()
        return filter { $0.inLibrary && seen.insert($0.shelfKey).inserted }
    }

    /// The library's cards and the online titles (`Card.isOnline`), the first of each.
    public var openableOnline: [Card] {
        var seen = Set<String>()
        return filter { ($0.inLibrary || $0.isOnline) && seen.insert($0.shelfKey).inserted }
    }
}

extension Array where Element == Shelf {
    /// Every shelf's `openable` cards, without the shelves left with none.
    public var openable: [Shelf] {
        compactMap { shelf in
            let kept = shelf.openable
            return kept.cards.isEmpty ? nil : kept
        }
    }

    /// Every shelf's `openableOnline` cards, without the shelves left with none.
    public var openableOnline: [Shelf] {
        compactMap { shelf in
            let kept = shelf.openableOnline
            return kept.cards.isEmpty ? nil : kept
        }
    }
}

/// `GET /api/home`.
public struct Home: Codable, Sendable, Hashable {
    public var hero: [Card]
    public var shelves: [Shelf]

    public init(hero: [Card], shelves: [Shelf]) {
        self.hero = hero
        self.shelves = shelves
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        hero = try c.list(.hero)
        shelves = try c.list(.shelves)
    }

    /// What the app shows: `Shelf.openable` hero and shelves.
    public var openable: Home {
        Home(hero: hero.openable, shelves: shelves.openable)
    }

    /// A library-only answer (`home()`, asked on a library event or a closed player) with the online cards of the last
    /// online one (`previous`) kept where they were: each shelf keeps its online cards at their places, the library's
    /// cards fill the rest in the new order, and a shelf that held only online cards stays at its place. Nothing online is
    /// dropped until the next online answer.
    public func keepingOnline(from previous: Home?) -> Home {
        guard let previous else { return self }
        var shelves: [Shelf] = []
        var fresh = self.shelves
        for old in previous.shelves {
            let online = old.cards.filter(\.isOnline)
            if let at = fresh.firstIndex(where: { $0.id == old.id }) {
                var library = fresh.remove(at: at).cards[...]
                var cards: [Card] = []
                for card in old.cards {
                    if card.isOnline {
                        cards.append(card)
                    } else if let next = library.popFirst() {
                        cards.append(next)
                    }
                }
                cards += library
                var seen = Set<String>()
                shelves.append(Shelf(id: old.id, title: old.title, cards: cards.filter { seen.insert($0.shelfKey).inserted }))
            } else if !online.isEmpty {
                shelves.append(Shelf(id: old.id, title: old.title, cards: online))
            }
        }
        // shelves new to this answer come where the server puts them, after those already shown
        shelves += fresh
        return Home(hero: hero, shelves: shelves)
    }

    /// `openable`, with the online titles kept on the shelves (`Shelf.openableOnline`); the hero stays the library's
    /// (its «Смотреть» and page are an item's).
    public var openableOnline: Home {
        Home(hero: hero.openable, shelves: shelves.openableOnline)
    }
}

/// `GET /api/items`.
public struct ItemsPage: Codable, Sendable, Hashable {
    public var items: [Card]
    public var total: Int

    public init(items: [Card], total: Int) {
        self.items = items
        self.total = total
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = try c.list(.items)
        total = try c.decodeIfPresent(Int.self, forKey: .total) ?? items.count
    }
}

/// `sort` of `GET /api/items`.
public enum ItemSort: String, Sendable, CaseIterable, Hashable {
    case recent, title, year
}

/// An episode of `ItemDetail.seasons` (a Card plus the episode fields).
@dynamicMemberLookup
public struct Episode: Codable, Sendable, Hashable, Identifiable {
    public var card: Card
    public var seasonNo: Int
    public var episodeNo: Int
    public var overview: String?
    public var durationMs: Int64?
    public var watched: Bool

    public var id: Int64 { card.id }

    public init(card: Card, seasonNo: Int, episodeNo: Int, overview: String? = nil, durationMs: Int64? = nil, watched: Bool = false) {
        self.card = card
        self.seasonNo = seasonNo
        self.episodeNo = episodeNo
        self.overview = overview
        self.durationMs = durationMs
        self.watched = watched
    }

    public subscript<T>(dynamicMember keyPath: WritableKeyPath<Card, T>) -> T {
        get { card[keyPath: keyPath] }
        set { card[keyPath: keyPath] = newValue }
    }

    private enum CodingKeys: String, CodingKey { case seasonNo, episodeNo, overview, durationMs, watched }

    public init(from decoder: Decoder) throws {
        card = try Card(from: decoder)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        seasonNo = try c.decodeIfPresent(Int.self, forKey: .seasonNo) ?? 0
        episodeNo = try c.decodeIfPresent(Int.self, forKey: .episodeNo) ?? 0
        overview = try c.text(.overview)
        durationMs = try c.decodeIfPresent(Int64.self, forKey: .durationMs)
        watched = try c.decodeIfPresent(Bool.self, forKey: .watched) ?? false
    }

    public func encode(to encoder: Encoder) throws {
        try card.encode(to: encoder)
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(seasonNo, forKey: .seasonNo)
        try c.encode(episodeNo, forKey: .episodeNo)
        try c.encodeIfPresent(overview, forKey: .overview)
        try c.encodeIfPresent(durationMs, forKey: .durationMs)
        try c.encode(watched, forKey: .watched)
    }
}

public struct Season: Codable, Sendable, Hashable, Identifiable {
    public var id: Int64
    /// 0 = specials.
    public var number: Int
    public var title: String
    public var episodes: [Episode]

    public init(id: Int64, number: Int, title: String, episodes: [Episode]) {
        self.id = id
        self.number = number
        self.title = title
        self.episodes = episodes
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int64.self, forKey: .id)
        number = try c.decodeIfPresent(Int.self, forKey: .number) ?? 0
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        episodes = try c.list(.episodes)
    }
}

public struct CastMember: Codable, Sendable, Hashable {
    public var name: String
    public var character: String?
    public var photo: String?
    /// TMDB's person id (`APIClient.personPage`); nil when unknown or on an older server.
    public var id: Int64?

    public init(name: String, character: String? = nil, photo: String? = nil, id: Int64? = nil) {
        self.name = name
        self.character = character
        self.photo = photo
        self.id = id
    }
}

/// An audio track: the file's own (its ffprobe index) or an audio file
/// beside it (`external`, index 2000+, chosen with its `src` id as well).
public struct AudioTrack: Codable, Sendable, Hashable {
    /// The first index of the audio files beside the video.
    public static let externalBase = 2000

    public var index: Int
    public var codec: String
    public var lang: String
    public var title: String
    public var channels: Int?
    public var `default`: Bool
    /// An audio file beside the video (a release's «RUS Sound»), played like the file's own tracks.
    public var external: Bool
    /// The external track's id, sent back as `PlayRequest.audioSrc`.
    public var src: String?
    /// The voice-over studio its name or folder names («LostFilm»).
    public var studio: String?
    /// What an external track is: `.cleaned`, a voice-over with the
    /// original speech subtracted (the server's voclean, «Очищено»), made
    /// from the file's track `cleanedFrom`; `method` how (subtraction | ml).
    /// nil: a file beside the video, or a kind this app does not know.
    public var kind: Kind?
    public var method: String?
    public var cleanedFrom: Int?

    public enum Kind: String, Codable, Sendable, Hashable {
        case cleaned
    }

    /// «Очищено».
    public var isCleaned: Bool { kind == .cleaned }

    public init(index: Int, codec: String, lang: String, title: String, channels: Int? = nil, default isDefault: Bool = false,
                external: Bool = false, src: String? = nil, studio: String? = nil, kind: Kind? = nil, method: String? = nil,
                cleanedFrom: Int? = nil) {
        self.index = index
        self.codec = codec
        self.lang = lang
        self.title = title
        self.channels = channels
        self.default = isDefault
        self.external = external
        self.src = src
        self.studio = studio
        self.kind = kind
        self.method = method
        self.cleanedFrom = cleanedFrom
    }

    enum CodingKeys: String, CodingKey { case index, codec, lang, title, channels, `default`, external, src, studio, kind, method, cleanedFrom }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        index = try c.decode(Int.self, forKey: .index)
        codec = try c.decode(String.self, forKey: .codec)
        lang = try c.decode(String.self, forKey: .lang)
        title = try c.decode(String.self, forKey: .title)
        channels = try c.decodeIfPresent(Int.self, forKey: .channels)
        self.default = try c.decodeIfPresent(Bool.self, forKey: .default) ?? false
        // the server leaves these out for the file's own tracks
        external = try c.decodeIfPresent(Bool.self, forKey: .external) ?? false
        src = try c.text(.src)
        studio = try c.text(.studio)
        kind = try c.text(.kind).flatMap(Kind.init(rawValue:))
        method = try c.text(.method)
        cleanedFrom = try c.decodeIfPresent(Int.self, forKey: .cleanedFrom)
    }
}

/// A subtitle track. Text tracks have a WebVTT `url`; image tracks (PGS,
/// VobSub) are `burnIn` without one. External files have index 1000+.
public struct SubTrack: Codable, Sendable, Hashable {
    public var index: Int
    public var codec: String
    public var lang: String
    public var title: String
    public var forced: Bool
    public var `default`: Bool
    public var external: Bool
    public var burnIn: Bool
    public var url: String?

    public init(index: Int, codec: String, lang: String, title: String, forced: Bool = false, default isDefault: Bool = false,
                external: Bool = false, burnIn: Bool = false, url: String? = nil) {
        self.index = index
        self.codec = codec
        self.lang = lang
        self.title = title
        self.forced = forced
        self.default = isDefault
        self.external = external
        self.burnIn = burnIn
        self.url = url
    }
}

public struct MediaFile: Codable, Sendable, Hashable, Identifiable {
    public var id: Int64
    public var name: String
    public var size: Int64
    public var durationMs: Int64?
    public var resolution: String?
    public var audio: [AudioTrack]
    public var subs: [SubTrack]

    public init(id: Int64, name: String, size: Int64, durationMs: Int64? = nil, resolution: String? = nil,
                audio: [AudioTrack] = [], subs: [SubTrack] = []) {
        self.id = id
        self.name = name
        self.size = size
        self.durationMs = durationMs
        self.resolution = resolution
        self.audio = audio
        self.subs = subs
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int64.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        size = try c.decodeIfPresent(Int64.self, forKey: .size) ?? 0
        durationMs = try c.decodeIfPresent(Int64.self, forKey: .durationMs)
        resolution = try c.text(.resolution)
        audio = try c.list(.audio)
        subs = try c.list(.subs)
    }
}

/// `GET /api/items/{id}`: the item page (a Card plus the details).
@dynamicMemberLookup
public struct ItemDetail: Codable, Sendable, Hashable, Identifiable {
    public struct Actions: Codable, Sendable, Hashable {
        public var play: Bool
        public var toDevice: Bool

        public init(play: Bool, toDevice: Bool = false) {
            self.play = play
            self.toDevice = toDevice
        }
    }

    public var card: Card
    public var originalTitle: String?
    public var overview: String
    public var genres: [String]
    /// Minutes.
    public var runtime: Int?
    public var rating: String?
    public var cast: [CastMember]
    public var seasons: [Season]
    /// Playback order (cd1, cd2…) or alternative versions.
    public var files: [MediaFile]
    /// Series: the episode to play next.
    public var next: Episode?
    public var inWatchlist: Bool
    public var actions: Actions
    public var tmdbId: Int64?

    public var id: Int64 { card.id }

    public init(card: Card, originalTitle: String? = nil, overview: String = "", genres: [String] = [], runtime: Int? = nil,
                rating: String? = nil, cast: [CastMember] = [], seasons: [Season] = [], files: [MediaFile] = [],
                next: Episode? = nil, inWatchlist: Bool = false, actions: Actions = Actions(play: true), tmdbId: Int64? = nil) {
        self.card = card
        self.originalTitle = originalTitle
        self.overview = overview
        self.genres = genres
        self.runtime = runtime
        self.rating = rating
        self.cast = cast
        self.seasons = seasons
        self.files = files
        self.next = next
        self.inWatchlist = inWatchlist
        self.actions = actions
        self.tmdbId = tmdbId
    }

    public subscript<T>(dynamicMember keyPath: WritableKeyPath<Card, T>) -> T {
        get { card[keyPath: keyPath] }
        set { card[keyPath: keyPath] = newValue }
    }

    private enum CodingKeys: String, CodingKey {
        case originalTitle, overview, genres, runtime, rating, cast, seasons, files, next, inWatchlist, actions, tmdbId
    }

    public init(from decoder: Decoder) throws {
        card = try Card(from: decoder)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        originalTitle = try c.text(.originalTitle)
        overview = try c.decodeIfPresent(String.self, forKey: .overview) ?? ""
        genres = try c.list(.genres)
        runtime = try c.decodeIfPresent(Int.self, forKey: .runtime)
        rating = try c.text(.rating)
        cast = try c.list(.cast)
        seasons = try c.list(.seasons)
        files = try c.list(.files)
        next = try c.decodeIfPresent(Episode.self, forKey: .next)
        inWatchlist = try c.decodeIfPresent(Bool.self, forKey: .inWatchlist) ?? false
        actions = try c.decodeIfPresent(Actions.self, forKey: .actions) ?? Actions(play: false)
        tmdbId = try c.decodeIfPresent(Int64.self, forKey: .tmdbId)
    }

    public func encode(to encoder: Encoder) throws {
        try card.encode(to: encoder)
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(originalTitle, forKey: .originalTitle)
        try c.encode(overview, forKey: .overview)
        try c.encode(genres, forKey: .genres)
        try c.encodeIfPresent(runtime, forKey: .runtime)
        try c.encodeIfPresent(rating, forKey: .rating)
        try c.encode(cast, forKey: .cast)
        try c.encode(seasons, forKey: .seasons)
        try c.encode(files, forKey: .files)
        try c.encodeIfPresent(next, forKey: .next)
        try c.encode(inWatchlist, forKey: .inWatchlist)
        try c.encode(actions, forKey: .actions)
        try c.encodeIfPresent(tmdbId, forKey: .tmdbId)
    }
}

/// A song (`music_handlers.go` TrackDTO).
public struct TrackDTO: Codable, Sendable, Hashable, Identifiable {
    public var id: Int64
    public var title: String
    public var artist: String
    public var artistId: Int64
    public var albumId: Int64
    public var album: String
    public var discNo: Int
    public var trackNo: Int
    public var durationMs: Int64
    public var fileId: Int64
    public var lossless: Bool
    public var hasLyrics: Bool
    /// nil when the server sent "".
    public var cover: String?
    public var starred: Bool
    /// A slice of a CUE image.
    public var cue: Bool
    /// ReplayGain («Выравнивание громкости»): dB on the ReplayGain
    /// reference (-18 LUFS) and linear peaks; nil while unknown.
    public var gainTrackDb: Double?
    public var gainAlbumDb: Double?
    public var peakTrack: Double?
    public var peakAlbum: Double?

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int64.self, forKey: .id)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        artist = try c.decodeIfPresent(String.self, forKey: .artist) ?? ""
        artistId = try c.decodeIfPresent(Int64.self, forKey: .artistId) ?? 0
        albumId = try c.decodeIfPresent(Int64.self, forKey: .albumId) ?? 0
        album = try c.decodeIfPresent(String.self, forKey: .album) ?? ""
        discNo = try c.decodeIfPresent(Int.self, forKey: .discNo) ?? 0
        trackNo = try c.decodeIfPresent(Int.self, forKey: .trackNo) ?? 0
        durationMs = try c.decodeIfPresent(Int64.self, forKey: .durationMs) ?? 0
        fileId = try c.decodeIfPresent(Int64.self, forKey: .fileId) ?? 0
        lossless = try c.decodeIfPresent(Bool.self, forKey: .lossless) ?? false
        hasLyrics = try c.decodeIfPresent(Bool.self, forKey: .hasLyrics) ?? false
        cover = try c.text(.cover)
        starred = try c.decodeIfPresent(Bool.self, forKey: .starred) ?? false
        cue = try c.decodeIfPresent(Bool.self, forKey: .cue) ?? false
        gainTrackDb = try c.decodeIfPresent(Double.self, forKey: .gainTrackDb)
        gainAlbumDb = try c.decodeIfPresent(Double.self, forKey: .gainAlbumDb)
        peakTrack = try c.decodeIfPresent(Double.self, forKey: .peakTrack)
        peakAlbum = try c.decodeIfPresent(Double.self, forKey: .peakAlbum)
    }

    /// Its ReplayGain as `VolumeLeveling` takes it.
    public var replayGain: ReplayGain {
        ReplayGain(trackDb: gainTrackDb, albumDb: gainAlbumDb, trackPeak: peakTrack, albumPeak: peakAlbum)
    }
}

/// `GET /api/search?q=`: every section of the library at once.
public struct SearchResult: Codable, Sendable, Hashable {
    /// Movies and series.
    public var library: [Card]
    public var artists: [Card]
    public var albums: [Card]
    public var songs: [TrackDTO]
    public var books: [Card]
    public var audiobooks: [Card]
    public var comics: [Card]

    public init(library: [Card] = [], artists: [Card] = [], albums: [Card] = [], songs: [TrackDTO] = [],
                books: [Card] = [], audiobooks: [Card] = [], comics: [Card] = []) {
        self.library = library
        self.artists = artists
        self.albums = albums
        self.songs = songs
        self.books = books
        self.audiobooks = audiobooks
        self.comics = comics
    }

    public var isEmpty: Bool {
        library.isEmpty && artists.isEmpty && albums.isEmpty && songs.isEmpty && books.isEmpty && audiobooks.isEmpty && comics.isEmpty
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        library = try c.list(.library)
        artists = try c.list(.artists)
        albums = try c.list(.albums)
        songs = try c.list(.songs)
        books = try c.list(.books)
        audiobooks = try c.list(.audiobooks)
        comics = try c.list(.comics)
    }
}
