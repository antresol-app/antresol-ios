import Foundation
import Testing
@testable import VaultCore

/// An anime TMDB lists as one season of five (and a special): the guide's
/// `animeSeasons` counts two seasons over the same episodes.
private func entry(_ season: Int, _ number: Int, watched: Bool = false, state: GuideEpisode.State = .inLibrary) -> GuideEpisode {
    GuideEpisode(season: season, number: number, name: "E\(season).\(number)", state: state, itemId: state == .inLibrary ? Int64(season * 100 + number) : nil,
                 watched: watched)
}

private func season(_ number: Int, _ episodes: [GuideEpisode]) -> GuideSeason {
    GuideSeason(number: number, season: Season(id: Int64(number), number: number, title: "Season \(number)", episodes: []), episodes: episodes)
}

private let tmdb = [
    season(1, (1...5).map { entry(1, $0) }),
    season(0, [entry(0, 1)]),
]

private let map = [
    AnimeSeason(season: 1, name: "Season 1", episodes: [.init(1, 1), .init(1, 2)]),
    AnimeSeason(season: 2, name: "Season 2", episodes: [.init(1, 3), .init(1, 4), .init(1, 5)]),
]

@Suite struct AnimeSeasonsTests {
    // MARK: the model

    @Test func decodesTheMapOfTheGuide() throws {
        let json = #"""
        {"title":{"itemId":4},"episodes":[{"season":1,"number":1}],
         "animeSeasons":[{"season":3,"name":"Part 3","episodes":[[1,49],[1,50],[1,51]]},{"season":4,"episodes":[[1,52]]}]}
        """#
        let g = try APIClient.decoder.decode(TitleEpisodes.self, from: Data(json.utf8))
        #expect(g.animeSeasons == [
            AnimeSeason(season: 3, name: "Part 3", episodes: [.init(1, 49), .init(1, 50), .init(1, 51)]),
            AnimeSeason(season: 4, name: "", episodes: [.init(1, 52)]),
        ])
        // the episode list is what it was
        #expect(g.episodes.count == 1)
        #expect(g.itemId == 4)
    }

    @Test func aGuideWithoutTheMapHasNone() throws {
        let g = try APIClient.decoder.decode(TitleEpisodes.self, from: Data(#"{"episodes":[{"season":1,"number":1}]}"#.utf8))
        #expect(g.animeSeasons.isEmpty)
        #expect(g.episodes == [TitleEpisodes.Entry(season: 1, number: 1)])
        #expect(TitleEpisodes(episodes: []).animeSeasons.isEmpty)
    }

    @Test func aMapTheAppCannotReadNeverHoldsTheListBack() throws {
        let json = #"{"episodes":[{"season":1,"number":1},{"season":1,"number":2}],"animeSeasons":{"season":1}}"#
        let g = try APIClient.decoder.decode(TitleEpisodes.self, from: Data(json.utf8))
        #expect(g.episodes.count == 2)
        #expect(g.animeSeasons.isEmpty)
        // a pair of the wrong length keeps its place in the numbering
        let odd = try APIClient.decoder.decode(AnimeSeason.self, from: Data(#"{"season":2,"episodes":[[1,3],[1],[1,5]]}"#.utf8))
        #expect(odd.episodes == [.init(1, 3), nil, .init(1, 5)])
    }

    // MARK: the grouping

    @Test func groupsByTheAnimesSeasonsNumberedInsideThem() throws {
        let released = try #require(EpisodeGuide.releasedSeasons(tmdb, anime: map))
        // the anime's two seasons, then what they do not hold under TMDB's own (the special)
        #expect(released.map(\.id) == ["a1", "a2", "t0"])
        #expect(released.map(\.kind) == [.anime, .anime, .tmdb])
        #expect(released.map(\.episodes.count) == [2, 3, 1])
        // the first season: TMDB numbers the same, so no second number
        #expect(released[0].episodes.map(\.shownNumber) == [1, 2])
        #expect(released[0].episodes.map(\.tmdbNumber) == [nil, nil])
        // the second: the first of the season is TMDB's third, and so on
        #expect(released[1].episodes.map(\.numbering?.season) == [2, 2, 2])
        #expect(released[1].episodes.map(\.shownNumber) == [1, 2, 3])
        #expect(released[1].episodes.map(\.tmdbNumber) == [3, 4, 5])
        // the special keeps TMDB's numbering and no pair
        #expect(released[2].episodes.map(\.season) == [0])
        #expect(released[2].episodes[0].numbering == nil)
        #expect(released[2].episodes[0].tmdbNumber == nil)
    }

    @Test func theRowsAreTheSameEpisodes() throws {
        let released = try #require(EpisodeGuide.releasedSeasons(tmdb, anime: map))
        var back = released.flatMap(\.episodes)
        // only the numbers shown differ: identity, state and the TMDB place are the guide's
        for i in back.indices { back[i].numbering = nil }
        #expect(Set(back) == Set(tmdb.flatMap(\.episodes)))
        let fourth = released[1].episodes[1]
        #expect(fourth.id == "1:4")
        #expect(fourth.season == 1 && fourth.number == 4)
        #expect(fourth.itemId == 104)
        #expect(fourth.state == .inLibrary)
    }

    @Test func followsTheOrderOfTheMapAndSortsItsSeasons() throws {
        let released = try #require(EpisodeGuide.releasedSeasons(tmdb, anime: [
            AnimeSeason(season: 2, episodes: [.init(1, 5), .init(1, 3)]),
            AnimeSeason(season: 1, episodes: [.init(1, 1)]),
        ]))
        #expect(released.map(\.id) == ["a1", "a2", "t1", "t0"])
        #expect(released[1].episodes.map(\.id) == ["1:5", "1:3"])
        #expect(released[1].episodes.map(\.shownNumber) == [1, 2])
        // what no season holds (TMDB's 2 and 4 of season 1) stays under TMDB's season 1, in TMDB's order
        #expect(released[2].episodes.map(\.id) == ["1:2", "1:4"])
        #expect(released[2].episodes.map(\.numbering) == [nil, nil])
    }

    @Test func anEpisodeTheListLacksKeepsItsPlaceInTheNumbering() throws {
        let list = [season(1, [entry(1, 1), entry(1, 3), entry(1, 4)])]
        let released = try #require(EpisodeGuide.releasedSeasons(list, anime: [
            AnimeSeason(season: 3, episodes: [.init(1, 3), .init(1, 99), .init(1, 4)]),
            AnimeSeason(season: 1, episodes: [.init(1, 1)]),
        ]))
        #expect(released.map(\.id) == ["a1", "a3"])
        // the missing one is the second of the season: the next is the third
        #expect(released[1].episodes.map(\.shownNumber) == [1, 3])
        #expect(released[1].episodes.map(\.tmdbNumber) == [3, 4])
        // an entry the app could not read counts too
        let odd = try #require(EpisodeGuide.releasedSeasons(list, anime: [AnimeSeason(season: 1, episodes: [nil, .init(1, 1)])]))
        #expect(odd[0].episodes.map(\.shownNumber) == [2])
    }

    @Test func anEpisodeNamedTwiceStaysInTheFirstSeasonThatNamesIt() throws {
        let list = [season(1, [entry(1, 1)])]
        let released = try #require(EpisodeGuide.releasedSeasons(list, anime: [
            AnimeSeason(season: 1, episodes: [.init(1, 1)]),
            AnimeSeason(season: 2, episodes: [.init(1, 1)]),
        ]))
        #expect(released.map(\.id) == ["a1"])
    }

    @Test func aSeasonOfTheMapWithNoEpisodeOfTheListIsLeftOut() throws {
        let released = try #require(EpisodeGuide.releasedSeasons(tmdb, anime: [
            AnimeSeason(season: 1, episodes: [.init(7, 1)]),
            AnimeSeason(season: 2, episodes: [.init(1, 1), .init(1, 2), .init(1, 3), .init(1, 4), .init(1, 5)]),
        ]))
        #expect(released.map(\.id) == ["a2", "t0"])
    }

    @Test func theLibrarySeasonStaysWhereNoneOfItMoved() throws {
        let released = try #require(EpisodeGuide.releasedSeasons(tmdb, anime: map))
        // the anime's own seasons are not the library's: no season download there
        #expect(released[0].season == nil && released[1].season == nil)
        // the specials are the whole of TMDB's season 0: its download stays
        #expect(released[2].season?.number == 0)
        // a season of TMDB's only partly moved is no longer the library's season
        let part = try #require(EpisodeGuide.releasedSeasons(tmdb, anime: [AnimeSeason(season: 1, episodes: [.init(1, 1)])]))
        #expect(part.map(\.id) == ["a1", "t1", "t0"])
        #expect(part[1].season == nil)
        #expect(part[2].season?.number == 0)
    }

    @Test func noMapOrNoHitLeavesNoSecondView() {
        #expect(EpisodeGuide.releasedSeasons(tmdb, anime: []) == nil)
        #expect(EpisodeGuide.releasedSeasons(tmdb, anime: [AnimeSeason(season: 1, episodes: [.init(7, 1)])]) == nil)
        #expect(EpisodeGuide.releasedSeasons([], anime: map) == nil)
        // and TMDB's grouping is the guide's, with the ids of its seasons
        #expect(tmdb.map(\.id) == ["t1", "t0"])
        #expect(tmdb.allSatisfy { $0.kind == .tmdb && $0.episodes.allSatisfy { $0.numbering == nil && $0.tmdbNumber == nil } })
    }

    @Test func aSeasonOfTheAnimeAndTheSameNumberOfTMDBsAreTwoSeasons() throws {
        let released = try #require(EpisodeGuide.releasedSeasons(tmdb, anime: [AnimeSeason(season: 1, episodes: [.init(1, 1)])]))
        #expect(released.map(\.number) == [1, 1, 0])
        #expect(Set(released.map(\.id)).count == 3)
    }

    // MARK: where the view opens and where a switch keeps the viewer

    @Test func theReleasedViewOpensOnTheFirstSeasonWithSomethingToWatch() throws {
        let released = try #require(EpisodeGuide.releasedSeasons(tmdb, anime: map))
        #expect(EpisodeGuide.openingSeason(in: released, released: true, initialSeason: nil)?.id == "a1")
        // the page's season is a TMDB number: ignored here
        #expect(EpisodeGuide.openingSeason(in: released, released: true, initialSeason: 0)?.id == "a1")
        let watchedFirst = tmdb.map { s in
            var s = s
            s.episodes = s.episodes.map { var e = $0; e.watched = e.season == 1 && e.number <= 2; return e }
            return s
        }
        let next = try #require(EpisodeGuide.releasedSeasons(watchedFirst, anime: map))
        #expect(EpisodeGuide.openingSeason(in: next, released: true, initialSeason: 1)?.id == "a2")
        // an episode still to air is nothing to watch yet
        let upcoming = try #require(EpisodeGuide.releasedSeasons([season(1, [entry(1, 1, watched: true), entry(1, 2, state: .upcoming)])],
                                                                 anime: [AnimeSeason(season: 1, episodes: [.init(1, 1)]), AnimeSeason(season: 2, episodes: [.init(1, 2)])]))
        #expect(EpisodeGuide.openingSeason(in: upcoming, released: true, initialSeason: nil)?.id == "a1")
        // all watched: the first
        let all = tmdb.map { s in
            var s = s
            s.episodes = s.episodes.map { var e = $0; e.watched = true; return e }
            return s
        }
        let done = try #require(EpisodeGuide.releasedSeasons(all, anime: map))
        #expect(EpisodeGuide.openingSeason(in: done, released: true, initialSeason: nil)?.id == "a1")
        #expect(EpisodeGuide.openingSeason(in: [], released: true, initialSeason: nil) == nil)
    }

    @Test func theTMDBViewOpensOnThePagesSeasonAsBefore() {
        #expect(EpisodeGuide.openingSeason(in: tmdb, released: false, initialSeason: 0)?.id == "t0")
        #expect(EpisodeGuide.openingSeason(in: tmdb, released: false, initialSeason: 1)?.id == "t1")
        #expect(EpisodeGuide.openingSeason(in: tmdb, released: false, initialSeason: 7)?.id == "t1")
        #expect(EpisodeGuide.openingSeason(in: tmdb, released: false, initialSeason: nil)?.id == "t1")
    }

    @Test func aSwitchOfViewKeepsTheSeasonOfTheEpisodeTheViewerWasAt() throws {
        let released = try #require(EpisodeGuide.releasedSeasons(tmdb, anime: map))
        // on «Сезон 2» of the anime, whose first episode is TMDB's third: TMDB's season 1
        let here = released[1].episodes.first?.id
        #expect(EpisodeGuide.season(containing: here, in: tmdb)?.id == "t1")
        // and back: the season of the anime holding it
        #expect(EpisodeGuide.season(containing: tmdb[0].episodes[3].id, in: released)?.id == "a2")
        #expect(EpisodeGuide.season(containing: tmdb[1].episodes[0].id, in: released)?.id == "t0")
        #expect(EpisodeGuide.season(containing: nil, in: released) == nil)
        #expect(EpisodeGuide.season(containing: "9:9", in: released) == nil)
    }

    // MARK: the numbers a row shows

    @Test func aRowShowsItsNumberInTheSeasonAndTMDBsOnlyWhenItDiffers() {
        var e = entry(1, 53)
        #expect(e.shownNumber == 53 && e.tmdbNumber == nil)
        e.numbering = .init(season: 2, number: 5)
        #expect(e.shownNumber == 5 && e.tmdbNumber == 53)
        // TMDB's place stays: what the addons are asked for and what the episode is
        #expect(e.season == 1 && e.number == 53 && e.id == "1:53")
        e.numbering = .init(season: 1, number: 53)
        #expect(e.tmdbNumber == nil)
    }

    // MARK: the view remembered for a title

    @Test func theViewIsRememberedPerTitleAndStartsAsReleased() throws {
        let suite = "AnimeSeasonsTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let a = EpisodeViewMemory(kind: "series", tmdbId: 5, defaults: defaults)
        let b = EpisodeViewMemory(kind: "series", tmdbId: 6, defaults: defaults)
        #expect(a.view == .released)
        a.remember(.tmdb)
        #expect(a.view == .tmdb)
        // asked again later (a new value over the same defaults), and another title has its own
        #expect(EpisodeViewMemory(kind: "series", tmdbId: 5, defaults: defaults).view == .tmdb)
        #expect(b.view == .released)
        a.remember(.released)
        #expect(a.view == .released)
        // an unknown stored word is the default
        defaults.set("other", forKey: a.key)
        #expect(a.view == .released)
        #expect(a.key != b.key)
    }
}
