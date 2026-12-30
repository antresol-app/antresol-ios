import Foundation
import Testing
import VaultCore
@testable import VaultUI

/// The words of a «Продолжить» card, as the TV app's «Continue Watching»:
/// «▶ С1, Э2 · 48 мин», a film's «2 ч 11 мин», the time left of one under way.
@MainActor
@Suite struct ContinueCardTests {
    private func episode(progress: Double = 0, season: Int = 1, number: Int = 2, duration: Int = 2880,
                         subtitle: String = "Fixture Show · Сезон 1, серия 2") -> Card {
        Card(id: 7, kind: "episode", title: "Серия 2", subtitle: subtitle, progress: progress, seriesId: 4,
             season: season, episode: number, durationSec: duration)
    }

    @Test func episodeNotStartedShowsCodeAndLength() {
        #expect(ContinueText.meta(episode()) == "С1, Э2 · 48 мин")
        #expect(ContinueText.title(episode()) == "Fixture Show")
        #expect(ContinueText.accessibilityLabel(episode()) == "Fixture Show · С1, Э2 · 48 мин")
    }

    @Test func underWayShowsTheTimeLeft() {
        // 48 min, a quarter watched: 36 min left
        #expect(ContinueText.meta(episode(progress: 0.25)) == "С1, Э2 · 36 мин")
        let film = Card(id: 1, kind: "movie", title: "Фильм", progress: 0.5, durationSec: 7860)
        #expect(ContinueText.meta(film) == "1 ч 6 мин")
        #expect(ContinueText.title(film) == "Фильм")
    }

    @Test func filmShowsItsLengthOnly() {
        #expect(ContinueText.meta(Card(id: 1, kind: "movie", title: "Фильм", durationSec: 7860)) == "2 ч 11 мин")
        #expect(ContinueText.meta(Card(id: 1, kind: "movie", title: "Фильм")) == "")
    }

    @Test func specialsAndOlderServers() {
        #expect(ContinueText.meta(episode(season: 0, number: 3)) == "Спецвыпуск 3 · 48 мин")
        // an older server sends no numbers and no length: the subtitle's words stand in
        #expect(ContinueText.meta(episode(season: 0, number: 0, duration: 0)) == "Сезон 1, серия 2")
        // a show whose title has « · » in it keeps it
        #expect(ContinueText.title(episode(subtitle: "Шоу · Ночь · Сезон 1, серия 2")) == "Шоу · Ночь")
    }

    @Test func aTitleOffTheLibraryNamesItsEpisode() {
        let online = Card(id: 0, kind: "series", title: "Далёкий сериал", tmdbKind: "series", tmdbId: 5, season: 2, episode: 4)
        #expect(ContinueText.meta(online) == "С2, Э4")
        #expect(ContinueText.title(online) == "Далёкий сериал")
    }

    /// An addon's card of «Продолжить» (and the Family's): the server sends its `logo` like a library card's,
    /// in the viewer's language, and an empty one when it has none (the face then draws the title as words).
    @Test func anAddonCardKeepsItsLogoElseItsTitleIsTheWords() throws {
        let withLogo = try JSONDecoder().decode(Card.self, from: Data(
            #"{"kind":"series","title":"Addon Show","addonId":"alpha","key":"addon:alpha:series-9002","tmdbKind":"series","tmdbId":9002,"logo":"/api/images/tmdb/logo.png","onServer":false}"#.utf8))
        #expect(withLogo.logo == "/api/images/tmdb/logo.png")
        #expect(withLogo.addonId == "alpha" && withLogo.isOnline)
        #expect(ContinueText.title(withLogo) == "Addon Show")
        for none in [#"{"kind":"movie","title":"Addon Film","addonId":"alpha","key":"addon:alpha:movie-9001","tmdbId":9001}"#,
                     #"{"kind":"movie","title":"Addon Film","addonId":"alpha","key":"addon:alpha:movie-9001","tmdbId":9001,"logo":null}"#,
                     #"{"kind":"movie","title":"Addon Film","addonId":"alpha","key":"addon:alpha:movie-9001","tmdbId":9001,"logo":""}"#] {
            let card = try JSONDecoder().decode(Card.self, from: Data(none.utf8))
            #expect(card.logo.isEmpty)
            #expect(ContinueText.title(card) == "Addon Film")
        }
    }

    @Test func decodesTheNewFieldsAndDefaultsThemToZero() throws {
        let json = #"{"id":7,"kind":"episode","title":"Серия 2","season":1,"episode":2,"durationSec":2880}"#
        let card = try JSONDecoder().decode(Card.self, from: Data(json.utf8))
        #expect(card.season == 1 && card.episode == 2 && card.durationSec == 2880)
        let old = try JSONDecoder().decode(Card.self, from: Data(#"{"id":7,"kind":"episode","title":"x"}"#.utf8))
        #expect(old.season == 0 && old.episode == 0 && old.durationSec == 0)
    }
}
