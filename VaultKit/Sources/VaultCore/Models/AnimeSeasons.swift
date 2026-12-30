import Foundation

/// A season of an anime as its releases count it. TMDB lists such a series as
/// one long season while the releases count several, so the server sends the
/// anime's own seasons over the same episodes (`animeSeasons` of the episode
/// guide): each one names the TMDB place of its episodes 1, 2, … in order.
public struct AnimeSeason: Decodable, Sendable, Hashable {
    /// An episode's place in TMDB's list: its season and number there.
    public struct Ref: Sendable, Hashable {
        public var season: Int
        public var number: Int

        public init(_ season: Int, _ number: Int) {
            self.season = season
            self.number = number
        }

        /// `GuideEpisode.id` of the episode.
        var key: String { "\(season):\(number)" }
    }

    /// The anime's own season number.
    public var season: Int
    public var name: String
    /// TMDB's place of the season's episodes 1, 2, …; an entry the app cannot read is nil,
    /// so the ones after it keep their numbers.
    public var episodes: [Ref?]

    public init(season: Int, name: String = "", episodes: [Ref?]) {
        self.season = season
        self.name = name
        self.episodes = episodes
    }

    private enum CodingKeys: String, CodingKey { case season, name, episodes }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        season = try c.decodeIfPresent(Int.self, forKey: .season) ?? 0
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        // [[season, number], …]
        let pairs = (try? c.decodeIfPresent([[Int]].self, forKey: .episodes)) ?? []
        episodes = pairs.map { $0.count == 2 ? Ref($0[0], $0[1]) : nil }
    }
}

/// How the episode guide of an anime groups its episodes: by the anime's own
/// seasons («Как в релизах», the default) or by TMDB's («Как в TMDB»).
public enum GuideView: String, Sendable, Hashable, CaseIterable {
    case released, tmdb
}

/// The view chosen for a title, remembered on this device (`UserDefaults`,
/// per kind and TMDB id): «Как в релизах» until the profile picks the other.
public struct EpisodeViewMemory: Sendable {
    public var kind: String
    public var tmdbId: Int64
    public var defaults: UserDefaults

    public init(kind: String, tmdbId: Int64, defaults: UserDefaults) {
        self.kind = kind
        self.tmdbId = tmdbId
        self.defaults = defaults
    }

    /// The `UserDefaults` key of the title's choice.
    public var key: String { "episodeView.\(kind).\(tmdbId)" }

    public var view: GuideView {
        defaults.string(forKey: key) == GuideView.tmdb.rawValue ? .tmdb : .released
    }

    public func remember(_ view: GuideView) {
        defaults.set(view.rawValue, forKey: key)
    }
}

extension EpisodeGuide {
    /// The list by the anime's own seasons (TMDB's `seasons` are what the guide has): each
    /// episode named by a season of the map is numbered inside it (`GuideEpisode.numbering`) and
    /// follows the order of the map; the episodes in none of them (specials, what the series'
    /// group lacks yet) follow under their TMDB seasons. An episode the map names twice stays in
    /// the first season that does; one it names and the list lacks keeps its place in the
    /// numbering; a season of the map with no episode of the list is left out. The rows are the
    /// very episodes of the list, only their numbers differ.
    ///
    /// nil when no season of the map holds an episode of the list (no map, or one for other
    /// episodes): then there is no second view to offer.
    public static func releasedSeasons(_ seasons: [GuideSeason], anime: [AnimeSeason]) -> [GuideSeason]? {
        guard !anime.isEmpty else { return nil }
        let byKey = Dictionary(seasons.flatMap(\.episodes).map { ($0.id, $0) }, uniquingKeysWith: { _, later in later })
        var used = Set<String>()
        var out: [GuideSeason] = []
        for s in anime.sorted(by: { $0.season < $1.season }) {
            var rows: [GuideEpisode] = []
            for (i, ref) in s.episodes.enumerated() {
                guard let ref, var episode = byKey[ref.key], !used.contains(episode.id) else { continue }
                used.insert(episode.id)
                episode.numbering = GuideEpisode.Numbering(season: s.season, number: i + 1)
                rows.append(episode)
            }
            if !rows.isEmpty { out.append(GuideSeason(number: s.season, season: nil, episodes: rows, kind: .anime)) }
        }
        guard !out.isEmpty else { return nil }
        for t in seasons {
            let rest = t.episodes.filter { !used.contains($0.id) }
            guard !rest.isEmpty else { continue }
            // the library's season (its download) is the whole season: only where none of it moved
            out.append(GuideSeason(number: t.number, season: rest.count == t.episodes.count ? t.season : nil, episodes: rest))
        }
        return out
    }

    /// The season a view opens on. «Как в релизах»: the first one with something left to watch
    /// (the page's own season is TMDB's number, which an anime's seasons do not share); «Как в
    /// TMDB»: the page's season, else the first.
    public static func openingSeason(in seasons: [GuideSeason], released: Bool, initialSeason: Int?) -> GuideSeason? {
        if released {
            return seasons.first { $0.episodes.contains { !$0.watched && $0.state != .upcoming } } ?? seasons.first
        }
        return seasons.first { $0.number == initialSeason } ?? seasons.first
    }

    /// The season of a grouping that holds the episode: where a switch of view keeps the viewer.
    public static func season(containing episodeId: String?, in seasons: [GuideSeason]) -> GuideSeason? {
        guard let episodeId else { return nil }
        return seasons.first { $0.episodes.contains { $0.id == episodeId } }
    }
}
