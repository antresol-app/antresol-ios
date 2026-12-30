import Foundation

/// `GET /api/tracking/series/{tmdbId}/episodes`: every episode of the title
/// the server knows (TMDB's list plus the library's own extras), with the
/// profile's watched state. The app plays only the library: sources of any
/// other kind are dropped while decoding.
public struct TitleEpisodes: Decodable, Sendable, Hashable {
    public var itemId: Int64?
    public var episodes: [Entry]
    /// An anime TMDB lists as one long season: its own seasons over the same
    /// episodes (`AnimeSeason`); empty for any other title.
    public var animeSeasons: [AnimeSeason]

    public init(itemId: Int64? = nil, episodes: [Entry], animeSeasons: [AnimeSeason] = []) {
        self.itemId = itemId
        self.episodes = episodes
        self.animeSeasons = animeSeasons
    }

    public struct Entry: Decodable, Sendable, Hashable {
        public var season: Int
        public var number: Int
        public var name: String
        /// YYYY-MM-DD, or "" when unknown (an episode only the library has).
        public var airDate: String
        /// The episode's own 16:9 picture (an absolute URL), or "" when the guide has none.
        public var still: String
        public var watched: Bool
        public var positionSec: Int?
        /// News the profile has not watched, by the feed's rule (`new`).
        public var new: Bool
        /// The episode's library copies (`sources` of kind "library").
        public var library: [LibraryCopy]

        public init(season: Int, number: Int, name: String = "", airDate: String = "", still: String = "", watched: Bool = false,
                    positionSec: Int? = nil, new: Bool = false, library: [LibraryCopy] = []) {
            self.season = season
            self.number = number
            self.name = name
            self.airDate = airDate
            self.still = still
            self.watched = watched
            self.positionSec = positionSec
            self.new = new
            self.library = library
        }

        private enum CodingKeys: String, CodingKey { case season, number, name, airDate, still, watched, positionSec, new, sources }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            season = try c.decodeIfPresent(Int.self, forKey: .season) ?? 0
            number = try c.decodeIfPresent(Int.self, forKey: .number) ?? 0
            name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
            airDate = try c.decodeIfPresent(String.self, forKey: .airDate) ?? ""
            still = (try? c.decodeIfPresent(String.self, forKey: .still)) ?? ""
            watched = try c.decodeIfPresent(Bool.self, forKey: .watched) ?? false
            positionSec = try c.decodeIfPresent(Int.self, forKey: .positionSec)
            new = try c.decodeIfPresent(Bool.self, forKey: .new) ?? false
            let sources: [Source] = try c.list(.sources)
            library = sources.compactMap { $0.kind == "library" ? $0.copy : nil }
        }
    }

    /// A library copy of an episode: the item (and file) to play.
    public struct LibraryCopy: Sendable, Hashable {
        public var itemId: Int64?
        public var fileId: Int64?

        public init(itemId: Int64?, fileId: Int64? = nil) {
            self.itemId = itemId
            self.fileId = fileId
        }
    }

    /// One row of `sources`: only its kind and, for the library, its item.
    private struct Source: Decodable {
        var kind: String
        var copy: LibraryCopy

        private enum CodingKeys: String, CodingKey { case kind, meta }
        private enum MetaKeys: String, CodingKey { case itemId, fileId }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            kind = try c.decodeIfPresent(String.self, forKey: .kind) ?? ""
            if c.contains(.meta), try !c.decodeNil(forKey: .meta) {
                let m = try c.nestedContainer(keyedBy: MetaKeys.self, forKey: .meta)
                copy = LibraryCopy(itemId: try m.decodeIfPresent(Int64.self, forKey: .itemId),
                                   fileId: try m.decodeIfPresent(Int64.self, forKey: .fileId))
            } else {
                copy = LibraryCopy(itemId: nil)
            }
        }
    }

    private enum CodingKeys: String, CodingKey { case title, episodes, animeSeasons }
    private enum TitleKeys: String, CodingKey { case itemId }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if c.contains(.title), try !c.decodeNil(forKey: .title) {
            itemId = try c.nestedContainer(keyedBy: TitleKeys.self, forKey: .title).decodeIfPresent(Int64.self, forKey: .itemId)
        }
        episodes = try c.list(.episodes)
        // a map the app cannot read is no map: the list itself is never held back by it
        animeSeasons = (try? c.decodeIfPresent([AnimeSeason].self, forKey: .animeSeasons)) ?? []
    }
}

/// An episode of the series page's list: in the library (playable), aired
/// but not in the library, or not aired yet.
public struct GuideEpisode: Sendable, Hashable, Identifiable {
    public enum State: Sendable, Hashable {
        case inLibrary, missing, upcoming
    }

    public var season: Int
    public var number: Int
    /// The guide's name ("" when only a number); a library episode's own title wins.
    public var name: String
    public var airDate: String
    /// The guide's picture of the episode (the one an episode the library lacks has), or "".
    public var still: String
    public var state: State
    /// The library's episode (its art, progress, downloads), when it is one of `ItemDetail.seasons`.
    public var episode: Episode?
    /// The item to play: the library episode's.
    public var itemId: Int64?
    public var watched: Bool
    public var positionSec: Int?
    /// News the profile has not watched: an aired episode the server flagged `new`. The tile
    /// marks it «Новое», as the web does.
    public var isNew: Bool
    /// Where the episode stands in an anime's own season (`EpisodeGuide.releasedSeasons`); nil
    /// in TMDB's grouping. Only what the row shows: `season` and `number` stay TMDB's, the
    /// episode's identity and what the addons are asked for.
    public var numbering: Numbering?

    /// The season of the anime and the episode's number in it.
    public struct Numbering: Sendable, Hashable {
        public var season: Int
        public var number: Int

        public init(season: Int, number: Int) {
            self.season = season
            self.number = number
        }
    }

    public var id: String { "\(season):\(number)" }
    public var playable: Bool { state == .inLibrary && itemId != nil }
    /// The number the row shows first: the anime's own in its season, else TMDB's.
    public var shownNumber: Int { numbering?.number ?? number }
    /// TMDB's number, to show small beside `shownNumber`: only in an anime's season, and only when it differs.
    public var tmdbNumber: Int? { numbering.flatMap { $0.number == number ? nil : number } }

    public init(season: Int, number: Int, name: String = "", airDate: String = "", still: String = "", state: State, episode: Episode? = nil,
                itemId: Int64? = nil, watched: Bool = false, positionSec: Int? = nil, isNew: Bool = false,
                numbering: Numbering? = nil) {
        self.season = season
        self.number = number
        self.name = name
        self.airDate = airDate
        self.still = still
        self.state = state
        self.episode = episode
        self.itemId = itemId
        self.watched = watched
        self.positionSec = positionSec
        self.isNew = isNew
        self.numbering = numbering
    }

    /// A library episode as it is today.
    public init(_ ep: Episode) {
        self.init(season: ep.seasonNo, number: ep.episodeNo, name: ep.title, state: .inLibrary, episode: ep, itemId: ep.id,
                  watched: ep.watched)
    }
}

/// A season of the list: its episodes, and the library's season (the
/// season downloads), when the library has one.
public struct GuideSeason: Sendable, Hashable, Identifiable {
    /// Whose season it is: TMDB's, or one of an anime's own (`AnimeSeason`).
    public enum Kind: Sendable, Hashable {
        case tmdb, anime
    }

    public var number: Int
    /// The library's season of the same number: none for a season of an anime's own, which
    /// the library's seasons (TMDB's) do not match.
    public var season: Season?
    public var episodes: [GuideEpisode]
    public var kind: Kind

    /// Unique in a grouping: an anime's season 1 and TMDB's season 1 can both be in one.
    public var id: String { (kind == .anime ? "a" : "t") + "\(number)" }

    public init(number: Int, season: Season?, episodes: [GuideEpisode], kind: Kind = .tmdb) {
        self.number = number
        self.season = season
        self.episodes = episodes
        self.kind = kind
    }
}

/// Builds the series page's list from the guide and the library's seasons.
public enum EpisodeGuide {
    /// Specials (season 0) last.
    static func seasonOrder(_ a: Int, _ b: Int) -> Bool { a == 0 ? false : b == 0 ? true : a < b }

    /// Today's list: the library's episodes only.
    public static func seasons(library: [Season]) -> [GuideSeason] {
        library.sorted { seasonOrder($0.number, $1.number) }
            .map { GuideSeason(number: $0.number, season: $0, episodes: $0.episodes.map(GuideEpisode.init)) }
    }

    /// Every episode of the guide, the library's own on top of it: a guide
    /// row with a library copy plays that copy; a library episode the guide
    /// lacks or has not matched yet (its sources lag behind a scan) still
    /// shows, in its place. Without a guide (nil or empty) the list is
    /// today's.
    public static func seasons(guide: TitleEpisodes?, library: [Season], today: String) -> [GuideSeason] {
        guard let guide, !guide.episodes.isEmpty else { return seasons(library: library) }
        let libraryEpisodes = library.flatMap(\.episodes)
        let byId = Dictionary(libraryEpisodes.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var used = Set<Int64>()
        var out: [GuideEpisode] = []
        var index: [String: Int] = [:]
        for e in guide.episodes {
            let copy = e.library.first { $0.itemId != nil }
            let itemId = copy?.itemId
            let ep = itemId.flatMap { byId[$0] }
            if let ep { used.insert(ep.id) }
            let inLibrary = !e.library.isEmpty && (itemId != nil || guide.itemId != nil)
            let state: GuideEpisode.State = inLibrary ? .inLibrary
                : (!e.airDate.isEmpty && e.airDate > today ? .upcoming : .missing)
            let watched = e.watched || (ep?.watched ?? false)
            let row = GuideEpisode(season: e.season, number: e.number, name: e.name, airDate: e.airDate, still: e.still, state: state,
                                   episode: ep, itemId: inLibrary ? (itemId ?? guide.itemId) : nil,
                                   watched: watched, positionSec: e.positionSec,
                                   isNew: e.new && !watched && state != .upcoming)
            if let at = index[row.id] {
                // the same number twice: the playable one wins
                if out[at].state != .inLibrary && row.state == .inLibrary { out[at] = row }
                continue
            }
            index[row.id] = out.count
            out.append(row)
        }
        for ep in libraryEpisodes where !used.contains(ep.id) {
            let key = GuideEpisode(ep).id
            if let at = index[key] {
                guard out[at].episode == nil else { continue }
                out[at].state = .inLibrary
                out[at].episode = ep
                out[at].itemId = ep.id
                out[at].watched = out[at].watched || ep.watched
            } else {
                index[key] = out.count
                out.append(GuideEpisode(ep))
            }
        }
        let numbers = Set(out.map(\.season)).sorted(by: seasonOrder)
        return numbers.map { n in
            GuideSeason(number: n, season: library.first { $0.number == n },
                        episodes: out.filter { $0.season == n }.sorted { $0.number < $1.number })
        }
    }

    /// Whether the list has episodes the library lacks (then each episode says which it is).
    public static func hasGaps(_ seasons: [GuideSeason]) -> Bool {
        seasons.contains { $0.episodes.contains { $0.state != .inLibrary } }
    }

    /// Today as YYYY-MM-DD in the device's calendar (the guide's air dates are days).
    public static func today(_ now: Date = Date(), calendar: Calendar = .current) -> String {
        let d = calendar.dateComponents([.year, .month, .day], from: now)
        return String(format: "%04d-%02d-%02d", d.year ?? 0, d.month ?? 0, d.day ?? 0)
    }

    /// An air date as a date in the device's calendar (nil when not YYYY-MM-DD).
    public static func date(_ airDate: String, calendar: Calendar = .current) -> Date? {
        let parts = airDate.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }
}
