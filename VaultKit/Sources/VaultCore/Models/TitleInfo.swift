import Foundation

/// `GET /api/title/{kind}/{tmdbId}`: a movie or series by its TMDB id, in
/// the library or not (the page of a title the library does not have).
public struct TitleInfo: Decodable, Sendable, Hashable {
    public struct Season: Decodable, Sendable, Hashable {
        public var number: Int
        public var episodes: Int

        public init(number: Int, episodes: Int) {
            self.number = number
            self.episodes = episodes
        }
    }

    public var tmdbId: Int64
    /// `movie` or `series`.
    public var kind: String
    public var title: String
    public var originalTitle: String?
    public var year: Int?
    public var poster: String
    public var backdrop: String
    /// The title's own logo image (in the viewer's language); "" when the server sends none, and then
    /// the page draws the title as words.
    public var logo: String
    public var overview: String
    public var genres: [String]
    /// Minutes.
    public var runtime: Int?
    public var rating: String?
    public var cast: [CastMember]
    /// A series' regular seasons with their episode counts.
    public var seasons: [Season]
    /// The library has it too: the page of that item is the title's page.
    public var inLibrary: Bool
    public var libraryItemId: Int64?
    /// A kid's page: whether the title may be asked for and the profile's
    /// request of it (nil: not a kid, or an older server).
    public var kidRequest: RequestState?

    public init(tmdbId: Int64, kind: String, title: String, originalTitle: String? = nil, year: Int? = nil, poster: String = "",
                backdrop: String = "", logo: String = "", overview: String = "", genres: [String] = [], runtime: Int? = nil, rating: String? = nil,
                cast: [CastMember] = [], seasons: [Season] = [], inLibrary: Bool = false, libraryItemId: Int64? = nil,
                kidRequest: RequestState? = nil) {
        self.tmdbId = tmdbId
        self.kind = kind
        self.title = title
        self.originalTitle = originalTitle
        self.year = year
        self.poster = poster
        self.backdrop = backdrop
        self.logo = logo
        self.overview = overview
        self.genres = genres
        self.runtime = runtime
        self.rating = rating
        self.cast = cast
        self.seasons = seasons
        self.inLibrary = inLibrary
        self.libraryItemId = libraryItemId
        self.kidRequest = kidRequest
    }

    private enum CodingKeys: String, CodingKey {
        case tmdbId, kind, title, originalTitle, year, poster, backdrop, logo, overview, genres, runtime, rating, cast, seasons
        case inLibrary, libraryItemId, kidRequest
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tmdbId = try c.decode(Int64.self, forKey: .tmdbId)
        kind = try c.decode(String.self, forKey: .kind)
        title = try c.decode(String.self, forKey: .title)
        originalTitle = try c.text(.originalTitle)
        year = (try c.decodeIfPresent(Int.self, forKey: .year)).flatMap { $0 > 0 ? $0 : nil }
        poster = try c.decodeIfPresent(String.self, forKey: .poster) ?? ""
        backdrop = try c.decodeIfPresent(String.self, forKey: .backdrop) ?? ""
        logo = (try? c.decodeIfPresent(String.self, forKey: .logo)) ?? ""
        overview = try c.decodeIfPresent(String.self, forKey: .overview) ?? ""
        genres = try c.list(.genres)
        runtime = (try c.decodeIfPresent(Int.self, forKey: .runtime)).flatMap { $0 > 0 ? $0 : nil }
        rating = try c.text(.rating)
        cast = try c.list(.cast)
        seasons = try c.list(.seasons)
        let item = (try c.decodeIfPresent(Int64.self, forKey: .libraryItemId)).flatMap { $0 > 0 ? $0 : nil }
        libraryItemId = item
        inLibrary = (try c.decodeIfPresent(Bool.self, forKey: .inLibrary) ?? false) && item != nil
        kidRequest = try? c.decodeIfPresent(RequestState.self, forKey: .kidRequest)
    }

    /// The title as the ways of an addon name it.
    public var target: WayTarget { WayTarget(kind: kind, tmdbId: tmdbId) }
}

extension EpisodeGuide {
    /// A series that is not in the library, without a guide: its seasons
    /// as TMDB counts them, every episode a number only.
    public static func seasons(counts: [TitleInfo.Season]) -> [GuideSeason] {
        counts.filter { $0.number >= 0 && $0.episodes > 0 }
            .sorted { seasonOrder($0.number, $1.number) }
            .map { s in
                GuideSeason(number: s.number, season: nil,
                            episodes: (1...s.episodes).map { GuideEpisode(season: s.number, number: $0, state: .missing) })
            }
    }
}

extension ItemDetail {
    /// A title that is not in the library, shaped like a library item (id 0,
    /// nothing to play, nothing to save): the item page shows it as it
    /// shows any, and the ways of the addons name it by `tmdbId`.
    public init(title: TitleInfo) {
        self.init(card: Card(id: 0, kind: title.kind, title: title.title, year: title.year, poster: title.poster,
                             backdrop: title.backdrop, logo: title.logo, onServer: false),
                  originalTitle: title.originalTitle, overview: title.overview, genres: title.genres, runtime: title.runtime,
                  rating: title.rating, cast: title.cast, seasons: [], files: [], next: nil, inWatchlist: false,
                  actions: Actions(play: false), tmdbId: title.tmdbId)
    }
}
