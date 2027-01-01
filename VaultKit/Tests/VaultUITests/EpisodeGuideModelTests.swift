import Foundation
import Testing
import VaultCore
@testable import VaultUI

private func ep(_ id: Int64, number: Int) -> Episode {
    Episode(card: Card(id: id, kind: "episode", title: "Episode \(number)"), seasonNo: 1, episodeNo: number)
}

@MainActor
@Suite struct EpisodeGuideModelTests {
    private let library = [Season(id: 5, number: 1, title: "Season 1", episodes: [ep(11, number: 1)])]
    private let guide = TitleEpisodes(itemId: 4, episodes: [
        TitleEpisodes.Entry(season: 1, number: 1, airDate: "2026-10-01", library: [TitleEpisodes.LibraryCopy(itemId: 11)]),
        TitleEpisodes.Entry(season: 1, number: 2, name: "Second", airDate: "2026-10-08"),
        TitleEpisodes.Entry(season: 1, number: 3, airDate: "2026-11-21"),
    ])

    private func series(kind: String = "series") -> ItemDetail {
        ItemDetail(card: Card(id: 4, kind: kind, title: "Show"), seasons: library, tmdbId: 1399)
    }

    @Test func seriesPageUsesTheGuide() {
        let seasons = ItemDetailView.episodeSeasons(series(), guide: guide, today: "2026-11-14")
        #expect(seasons.first?.episodes.map(\.state) == [.inLibrary, .missing, .upcoming])
    }

    @Test func withoutTheGuideTheLibraryListStays() {
        let seasons = ItemDetailView.episodeSeasons(series(), guide: nil, today: "2026-11-14")
        #expect(seasons.first?.episodes.map(\.itemId) == [11])
        // a season page never takes the series' guide
        let season = ItemDetailView.episodeSeasons(series(kind: "season"), guide: guide, today: "2026-11-14")
        #expect(season.first?.episodes.count == 1)
    }

    // An episode the library lacks has no art of its own: its tile shows the guide's still, not a bare number.
    @Test func aTileTakesTheGuideStillWhenTheLibraryHasNoPicture() {
        let still = "https://image.example/w300/e2.jpg"
        let guide = TitleEpisodes(itemId: 4, episodes: [
            TitleEpisodes.Entry(season: 1, number: 1, still: "https://image.example/w300/e1.jpg", library: [TitleEpisodes.LibraryCopy(itemId: 11)]),
            TitleEpisodes.Entry(season: 1, number: 2, name: "Second", airDate: "2026-10-08", still: still),
            TitleEpisodes.Entry(season: 1, number: 3, airDate: "2026-11-21"),
        ])
        let seasons = ItemDetailView.episodeSeasons(series(), guide: guide, today: "2026-11-14")
        let rows = seasons[0].episodes
        // the library's episode has none of its own here: the guide's picture stands in
        #expect(EpisodeText.still(rows[0], series: series().card) == "https://image.example/w300/e1.jpg")
        #expect(EpisodeText.still(rows[1], series: series().card) == still)
        #expect(EpisodeText.still(rows[2], series: series().card) == nil)
        // the library's own picture wins over the guide's; a frame of the video does not, but is better than nothing
        var own = rows[0]
        own.episode?.card.thumb = "/api/images/11/poster"
        #expect(EpisodeText.still(own, series: series().card) == "/api/images/11/poster")
        own.episode?.card.thumb = "/api/images/frame/11"
        #expect(EpisodeText.still(own, series: series().card) == "https://image.example/w300/e1.jpg")
        own.still = ""
        #expect(EpisodeText.still(own, series: series().card) == "/api/images/frame/11")
    }

    // An aired episode the library lacks gets the addons' watch ways, by their words; a library
    // episode plays itself and one still to air has none.
    @Test func anEpisodeTheLibraryLacksHasTheAddonsWatchWays() throws {
        let seasons = ItemDetailView.episodeSeasons(series(), guide: guide, today: "2026-11-14")
        let e = seasons[0].episodes
        let watch = WayEntry(addon: "a", way: AddonWay(id: "w", label: "Смотреть здесь", icon: .globe, role: .watch, kinds: ["series"],
                                                       scope: .any, episodes: true))
        let keep = WayEntry(addon: "a", way: AddonWay(id: "k", label: "Взять", icon: .download, role: .keep, kinds: ["series"],
                                                      scope: .any, episodes: true))
        let ways = EpisodeWays(entries: { _ in [keep, watch] }, run: { _, _, _ in })
        // only the aired episode the library lacks, and only the ways to watch
        #expect(EpisodeWays.watching(e[0], in: ways).isEmpty)
        #expect(EpisodeWays.watching(e[1], in: ways) == [watch])
        #expect(EpisodeWays.watching(e[2], in: ways).isEmpty)
        #expect(EpisodeWays.watching(e[1], in: nil).isEmpty)
    }

    // A tap on an episode the library lacks runs the title's default way, else the first to watch;
    // a way that is gone from the list is not run.
    @Test func aTapRunsTheTitlesDefaultWay() throws {
        let seasons = ItemDetailView.episodeSeasons(series(), guide: guide, today: "2026-11-14")
        let e = seasons[0].episodes
        func way(_ id: String) -> WayEntry { WayEntry(addon: "a", way: AddonWay(id: id, label: id, role: .watch, kinds: ["series"], episodes: true)) }
        let first = way("one"), second = way("two")
        func ways(_ remembered: String?) -> EpisodeWays {
            EpisodeWays(entries: { _ in [first, second] }, run: { _, _, _ in }, remembered: remembered)
        }
        #expect(EpisodeWays.primary(e[1], in: ways(nil)) == first)
        #expect(EpisodeWays.primary(e[1], in: ways("a/two")) == second)
        #expect(EpisodeWays.primary(e[1], in: ways("a/gone")) == first)
        // a library episode plays itself, one still to air has nothing, no ways nothing to run
        #expect(EpisodeWays.primary(e[0], in: ways("a/two")) == nil && EpisodeWays.primary(e[2], in: ways(nil)) == nil)
        #expect(EpisodeWays.primary(e[1], in: nil) == nil)
    }

    /// One thing in a card's footer: the length, else the date; of one nothing plays, that the library lacks it.
    @Test func theFooterSaysOneThing() {
        let e = ItemDetailView.episodeSeasons(series(), guide: guide, today: "2026-11-14")[0].episodes
        var withLength = e[0]
        withLength.episode?.durationMs = 2_640_000
        #expect(EpisodeCarouselCard.footer(withLength, playable: true) == L10n.humanMinutes(44))
        for aired in [EpisodeCarouselCard.footer(e[0], playable: true), EpisodeCarouselCard.footer(e[1], playable: true)] {
            #expect(aired.contains("2026") && !aired.contains("·"))
        }
        #expect(EpisodeCarouselCard.footer(e[1], playable: false) == L10n.notInLibrary)
        #expect(EpisodeCarouselCard.footer(e[2], playable: false) == EpisodeText.airs(e[2]))
    }

    /// A file just added is «Серия 1» until the server has asked about it: the guide knows its name already.
    @Test func anUnnamedLibraryEpisodeTakesTheGuidesName() {
        let named = TitleEpisodes(itemId: 4, episodes: [
            TitleEpisodes.Entry(season: 1, number: 1, name: "Pilot", library: [TitleEpisodes.LibraryCopy(itemId: 11)]),
        ])
        var e = ItemDetailView.episodeSeasons(series(), guide: named, today: "2026-11-14")[0].episodes[0]
        for name in ["", "Серия 1", "Episode 1"] {
            e.episode?.card.title = name
            #expect(EpisodeText.title(e) == "Pilot")
        }
        e.episode?.card.title = "Own"
        #expect(EpisodeText.title(e) == "Own")
    }

    @Test func airDatesAndNames() {
        let e = ItemDetailView.episodeSeasons(series(), guide: guide, today: "2026-11-14")[0].episodes
        #expect(EpisodeText.airs(e[1]) == nil)
        #expect(EpisodeText.airs(e[2]) == "Выйдет 21 ноября")
        #expect(EpisodeText.title(e[1]) == "Second")
        #expect(EpisodeText.title(e[2]) == L10n.episodeNumber(3))
    }

    /// «Новое»: an aired episode the profile has not watched that the server flagged new, as on the web.
    @Test func newMarksAnAiredEpisodeNotWatchedYet() {
        let news = TitleEpisodes(itemId: 4, episodes: [
            TitleEpisodes.Entry(season: 1, number: 1, airDate: "2026-10-01", new: true, library: [TitleEpisodes.LibraryCopy(itemId: 11)]),
            TitleEpisodes.Entry(season: 1, number: 2, airDate: "2026-10-08", new: true),
            TitleEpisodes.Entry(season: 1, number: 3, airDate: "2026-10-09", watched: true, new: true),
            TitleEpisodes.Entry(season: 1, number: 4, airDate: "2026-11-21", new: true),
            TitleEpisodes.Entry(season: 1, number: 5, airDate: "2026-10-10"),
        ])
        let e = ItemDetailView.episodeSeasons(series(), guide: news, today: "2026-11-14")[0].episodes
        #expect(e.map(\.isNew) == [true, true, false, false, false])
        #expect(ItemDetailView.episodeSeasons(series(), guide: nil, today: "2026-11-14").flatMap(\.episodes).allSatisfy { !$0.isNew })
        #expect(L10n.translate("Новое", to: "en") == "New")
    }

    @Test func absentAria() {
        #expect(L10n.episodeAbsentAria(5, title: "Пилот", mark: L10n.notInLibrary) == "Серия 5, Пилот, Нет в медиатеке")
        #expect(L10n.translate("Выйдет ", to: "en") == "Airs ")
    }

    // MARK: an anime in its own seasons («Вид»)

    /// TMDB lists three episodes (and a special the library has) as season 1; the anime counts two seasons.
    private let animeGuide = TitleEpisodes(itemId: 4, episodes: [
        TitleEpisodes.Entry(season: 1, number: 1, name: "One", airDate: "2026-10-01", library: [TitleEpisodes.LibraryCopy(itemId: 11)]),
        TitleEpisodes.Entry(season: 1, number: 2, name: "", airDate: "2026-10-08"),
        TitleEpisodes.Entry(season: 1, number: 3, name: "Three", airDate: "2026-10-15"),
        TitleEpisodes.Entry(season: 0, number: 1, name: "Special", library: [TitleEpisodes.LibraryCopy(itemId: 30)]),
    ], animeSeasons: [
        AnimeSeason(season: 1, name: "Season 1", episodes: [.init(1, 1)]),
        AnimeSeason(season: 2, name: "Season 2", episodes: [.init(1, 2), .init(1, 3)]),
    ])

    @Test func theAnimesSeasonsComeFromTheGuideOfASeriesPageOnly() {
        #expect(ItemDetailView.animeSeasons(series(), guide: animeGuide).map(\.season) == [1, 2])
        #expect(ItemDetailView.animeSeasons(series(), guide: guide).isEmpty)
        #expect(ItemDetailView.animeSeasons(series(), guide: nil).isEmpty)
        // a season page never takes the series' map
        #expect(ItemDetailView.animeSeasons(series(kind: "season"), guide: animeGuide).isEmpty)
    }

    @Test func theViewIsRememberedForASeriesWithATMDBId() throws {
        let suite = "EpisodeGuideModelTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let memory = try #require(ItemDetailView.viewMemory(series(), defaults: defaults))
        #expect(memory.kind == "series" && memory.tmdbId == 1399)
        #expect(memory.view == .released)
        #expect(ItemDetailView.viewMemory(series(kind: "season"), defaults: defaults) == nil)
        #expect(ItemDetailView.viewMemory(ItemDetail(card: Card(id: 4, kind: "series", title: "Show"), seasons: library), defaults: defaults) == nil)
    }

    @Test func aRowReadsByItsNumberInTheAnimesSeason() throws {
        let tmdb = ItemDetailView.episodeSeasons(series(), guide: animeGuide, today: "2026-11-14")
        let released = try #require(EpisodeGuide.releasedSeasons(tmdb, anime: animeGuide.animeSeasons))
        #expect(released.map(\.id) == ["a1", "a2", "t0"])
        // «Сезон 2» is the anime's own; what lies outside says whose it is, the specials as ever
        #expect(EpisodeText.seasonLabel(released[1], released: true) == "Сезон 2")
        #expect(EpisodeText.seasonLabel(tmdb[0], released: true) == "Сезон 1 в TMDB")
        #expect(EpisodeText.seasonLabel(released[2], released: true) == L10n.specials)
        #expect(EpisodeText.seasonLabel(tmdb[0], released: false) == "Сезон 1")
        #expect(L10n.translate(" в TMDB", to: "en") == " on TMDB")
        // the second season's first episode is TMDB's second, which has no name: the title counts as the row does
        let second = released[1].episodes[0]
        #expect(second.shownNumber == 1 && second.tmdbNumber == 2)
        #expect(EpisodeText.title(second) == L10n.episodeNumber(1))
        #expect(EpisodeText.title(tmdb[0].episodes[1]) == L10n.episodeNumber(2))
        #expect(EpisodeText.title(released[1].episodes[1]) == "Three")
        // the library's own title wins, as it does in TMDB's view ; where that is only a number, the name TMDB has
        #expect(EpisodeText.title(released[0].episodes[0]) == "One")
        #expect(EpisodeText.title(released[0].episodes[0]) == EpisodeText.title(tmdb[0].episodes[0]))
        // the row is the library's episode all the same: it plays
        #expect(released[0].episodes[0].playable && released[0].episodes[0].itemId == 11)
        // the views' words
        #expect(GuideView.allCases.map(EpisodeText.viewLabel) == ["Как в релизах", "Как в TMDB"])
        #expect(L10n.episodeView == "Вид")
        #expect(L10n.translate("Как в релизах", to: "en") == "As Released")
        #expect(L10n.translate("Как в TMDB", to: "en") == "As on TMDB")
    }
}
