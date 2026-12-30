import Foundation
import Testing
@testable import VaultCore

/// «Вышло новое» (`tracked-new`) as servers write it: a followed title off the
/// library is a TMDB card with id 0 and `onServer` false (no `id` is the same),
/// so two of them share kind and id. A shelf row keyed by `shelfKey` holds one
/// identity several times (undefined in SwiftUI), and opening such a card asks
/// for `/api/items/0`; every screen built on Главная, Музыка and Книги gets only
/// the cards it can open, each once.
@Suite struct OpenableCardsTests {
    /// A library show, two titles off the library, one more without an id, and repeats.
    static let homeJSON = #"""
    {"hero":[{"id":5,"kind":"series","title":"Show","onServer":true},{"id":5,"kind":"series","title":"Show","onServer":true},
             {"id":0,"kind":"movie","title":"Far Film","onServer":false}],
     "shelves":[
      {"id":"continue","title":"Продолжить","cards":[{"id":7,"kind":"movie","title":"Film","progress":0.4,"onServer":true}]},
      {"id":"tracked-new","title":"Вышло новое","cards":[
        {"id":5,"kind":"series","title":"Show","subtitle":"S2 · E1","onServer":true},
        {"id":0,"kind":"series","title":"Far Show","onServer":false,"tmdbKind":"series","tmdbId":9001,"season":2,"episode":1},
        {"id":0,"kind":"series","title":"Other Far Show","onServer":false,"tmdbKind":"series","tmdbId":9002,"season":1,"episode":3},
        {"kind":"movie","title":"Far Film","tmdbKind":"movie","tmdbId":9003}]},
      {"id":"watchlist","title":"Хочу посмотреть","cards":[{"id":0,"kind":"movie","title":"Far Film","onServer":false}]},
      {"id":"recent-movies","title":"Фильмы","cards":[
        {"id":7,"kind":"movie","title":"Film","onServer":true},{"id":7,"kind":"movie","title":"Film","onServer":true},
        {"id":7,"kind":"episode","title":"E","onServer":true}]},
      {"id":"recent-series","title":"Сериалы","cards":[{"id":5,"kind":"series","title":"Show","onServer":true}]}
     ]}
    """#

    static let musicJSON = #"""
    {"shelves":[
      {"id":"recent-albums","title":"Недавно добавленные","cards":[
        {"id":3,"kind":"album","title":"A","onServer":true},{"id":3,"kind":"album","title":"A","onServer":true},
        {"id":0,"kind":"album","title":"Far","onServer":false}]},
      {"id":"artists","title":"Артисты","cards":[{"kind":"artist","title":"Far Artist"}]}]}
    """#

    static let booksJSON = #"""
    {"shelves":[
      {"id":"reading","title":"Читаю сейчас","cards":[
        {"id":11,"kind":"book","title":"B","onServer":true},{"id":0,"kind":"book","title":"Far B","onServer":false},
        {"id":0,"kind":"comic","title":"Far C","onServer":false},{"id":11,"kind":"book","title":"B","onServer":true}]},
      {"id":"want","title":"Хочу прочитать","cards":[{"id":0,"kind":"book","title":"Far B","onServer":false}]}]}
    """#

    @Test func cardWithoutIdIsOffTheLibrary() throws {
        let card = try APIClient.decoder.decode(Card.self, from: Data(#"{"kind":"movie","title":"Far Film"}"#.utf8))
        #expect(card.id == 0)
        #expect(!card.inLibrary)
        // one such card does not fail the whole response
        let home = try APIClient.decoder.decode(Home.self, from: Data(Self.homeJSON.utf8))
        let tracked = try #require(home.shelves.first { $0.id == "tracked-new" })
        #expect(tracked.cards.map(\.id) == [5, 0, 0, 0])
    }

    @Test func homeKeepsLibraryCardsEachOnce() throws {
        let home = try APIClient.decoder.decode(Home.self, from: Data(Self.homeJSON.utf8)).openable
        #expect(home.hero.map(\.id) == [5])
        // «Хочу посмотреть» held only a title off the library, so it is gone
        #expect(home.shelves.map(\.id) == ["continue", "tracked-new", "recent-movies", "recent-series"])
        #expect(home.shelves[1].cards.map(\.id) == [5])
        // a movie and an episode of the same id are two cards
        #expect(home.shelves[2].cards.map(\.shelfKey) == ["movie-7", "episode-7"])
        #expect(home.shelves[0].cards.first?.progress == 0.4)
        for shelf in home.shelves {
            #expect(Set(shelf.cards.map(\.shelfKey)).count == shelf.cards.count, "\(shelf.id)")
            #expect(shelf.cards.allSatisfy { $0.id > 0 }, "\(shelf.id)")
        }
    }

    @Test func clientGivesScreensOnlyOpenableCards() async throws {
        let h = StubClient { req in
            switch (req.method, req.path) {
            case ("GET", "/api/home"): .respond(.json(Self.homeJSON))
            case ("GET", "/api/music/home"): .respond(.json(Self.musicJSON))
            case ("GET", "/api/books/home"): .respond(.json(Self.booksJSON))
            default: .respond(.json("{}", status: 404))
            }
        }
        let home = try await h.client.home()
        #expect(home.shelves.map(\.id) == ["continue", "tracked-new", "recent-movies", "recent-series"])
        #expect(home.shelves[1].cards.map(\.id) == [5])
        #expect(home.hero.map(\.id) == [5])

        let music = try await h.client.musicHome()
        #expect(music.shelves.map(\.id) == ["recent-albums"])
        #expect(music.shelves[0].cards.map(\.id) == [3])

        let books = try await h.client.booksHome()
        #expect(books.shelves.map(\.id) == ["reading"])
        #expect(books.shelves[0].cards.map(\.id) == [11])
    }

    // MARK: online cards (Family & TV): /api/home?addons=1&family=1

    /// The addon's own place in a film off the library, Anna's in a show (a member's card of the Family's «Продолжить»),
    /// the same show from a second addon, a card without a TMDB id, a library film, and «Семья смотрит» online.
    static let onlineJSON = #"""
    {"hero":[{"id":0,"kind":"movie","title":"Far Away Film","tmdbKind":"movie","tmdbId":9001},{"id":7,"kind":"movie","title":"Film","onServer":true}],
     "shelves":[
      {"id":"continue","title":"Продолжить","cards":[
        {"id":0,"kind":"movie","title":"Far Away Film","subtitle":"0:10:00","tmdbKind":"movie","tmdbId":9001,"resumeSec":600,
         "addonId":"alpha","key":"addon:alpha:movie-9001","onServer":false},
        {"id":0,"kind":"series","title":"Far Away Show","subtitle":"Anna · 0:43","tmdbKind":"series","tmdbId":9002,"season":1,"episode":2,
         "addonId":"alpha","key":"addon:alpha:series-9002","onServer":false,
         "viewer":{"userId":2,"name":"Anna","avatar":"grad-2","positionMs":43000}},
        {"id":0,"kind":"series","title":"Far Away Show","tmdbKind":"series","tmdbId":9002,"addonId":"beta","key":"addon:beta:series-9002"},
        {"id":0,"kind":"movie","title":"No Id","addonId":"alpha","key":"addon:alpha:x"},
        {"id":7,"kind":"movie","title":"Film","progress":0.4,"onServer":true}]},
      {"id":"family","title":"Семья смотрит","cards":[
        {"id":0,"kind":"series","title":"Far Away Show","tmdbKind":"series","tmdbId":9002,"onServer":false}]}
     ]}
    """#

    @Test func anOnlineCardOpensWithATmdbIdAndNotWithout() throws {
        let decode = { (json: String) in try APIClient.decoder.decode(Card.self, from: Data(json.utf8)) }
        let online = try decode(#"{"id":0,"kind":"series","title":"S","tmdbKind":"series","tmdbId":9002}"#)
        #expect(online.isOnline && !online.inLibrary && online.titleKind == "series" && online.tmdbId == 9002)
        #expect(!(try decode(#"{"id":0,"kind":"movie","title":"M"}"#)).isOnline)
        // a library card, and a kind with no title page
        #expect(!(try decode(#"{"id":7,"kind":"movie","title":"M","tmdbId":603}"#)).isOnline)
        #expect(!(try decode(#"{"id":0,"kind":"album","title":"A","tmdbId":5}"#)).isOnline)
    }

    @Test func homeOnlineAsksForTheAddonsAndTheFamilyAndKeepsTheOnlineCards() async throws {
        let h = StubClient { req in
            req.path == "/api/home" ? .respond(.json(Self.onlineJSON)) : .respond(.json("{}", status: 404))
        }
        let home = try await h.client.home(online: true)
        let asked = try #require(h.stub.requests.first)
        #expect(asked.url.query == "addons=1&family=1")
        // the hero stays the library's (its «Смотреть» and page are an item's)
        #expect(home.hero.map(\.id) == [7])
        let cont = try #require(home.shelves.first { $0.id == "continue" })
        // the same show from two addons is two cards; a card without a TMDB id has no page
        #expect(cont.cards.map(\.shelfKey) == ["addon:alpha:movie-9001", "addon:alpha:series-9002", "addon:beta:series-9002", "movie-7"])
        #expect(Set(cont.cards.map(\.shelfKey)).count == cont.cards.count)
        #expect(cont.cards[1].viewer == CardViewer(userId: 2, name: "Anna", avatar: "grad-2", positionMs: 43_000))
        #expect(home.shelves.first { $0.id == "family" }?.cards.first?.shelfKey == "tmdb-series-9002")

        // left out, Home is the library's: no query, no online card
        let library = try await h.client.home()
        #expect(h.stub.requests.last?.url.query == nil)
        #expect(library.shelves.map(\.id) == ["continue"])
        #expect(library.shelves[0].cards.map(\.id) == [7])
    }

    @Test func anOnlineCardStartsItsAddonsWayForTheTitle() throws {
        let home = try APIClient.decoder.decode(Home.self, from: Data(Self.onlineJSON.utf8)).openableOnline
        let cont = try #require(home.shelves.first { $0.id == "continue" })
        // the addon's own place: the title, not an episode; nobody's place is taken
        #expect(cont.cards[0].onlineStart == OnlineStart(addonId: "alpha", target: WayTarget(kind: "movie", tmdbId: 9001)))
        // Anna's card: her place first becomes this profile's own
        #expect(cont.cards[1].onlineStart == OnlineStart(addonId: "alpha", target: WayTarget(kind: "series", tmdbId: 9002), adoptFrom: 2))
        // a followed title no addon sent, and a library card, start nothing by themselves: they open their page
        #expect(home.shelves.first { $0.id == "family" }?.cards.first?.onlineStart == nil)
        #expect(cont.cards[3].onlineStart == nil)
        // a member who has not started it has no place to take
        var fresh = cont.cards[1]
        fresh.viewer?.positionMs = 0
        #expect(fresh.onlineStart?.adoptFrom == nil)
    }

    /// A tap on a member's card: the place is taken (`POST /api/title/series/9002/adopt`), then the way runs `quick`.
    @Test func aMembersCardAdoptsTheirPlaceThenRunsQuick() async throws {
        let h = StubClient { req in
            switch (req.method, req.path) {
            case ("POST", "/api/title/series/9002/adopt"): .respond(.json("", status: 204))
            case ("POST", "/api/addons/alpha/x/app/run"): .respond(.json(#"{"done":"ok"}"#))
            default: .respond(.json("{}", status: 404))
            }
        }
        let card = Card(id: 0, kind: "series", title: "Far Away Show", tmdbKind: "series", tmdbId: 9002, addonId: "alpha",
                        key: "addon:alpha:series-9002", viewer: CardViewer(userId: 2, name: "Anna", positionMs: 43_000))
        let start = try #require(card.onlineStart)
        try await h.client.takePlace(of: start)
        _ = try await h.client.wayRun(addon: start.addonId, WayRunCall(call: WayCall(way: "w1", target: start.target, ref: nil), quick: true))
        #expect(h.stub.requests.map(\.path) == ["/api/title/series/9002/adopt", "/api/addons/alpha/x/app/run"])
        let adopt = try #require(h.stub.requests[0].body.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] })
        #expect(adopt["userId"] as? Int == 2 && adopt["addonId"] as? String == "alpha")
        let run = try #require(h.stub.requests[1].body.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] })
        #expect(run["quick"] as? Bool == true && run["tmdbId"] as? Int == 9002 && run["season"] == nil)
    }

    /// A library-only reload keeps the online cards of the last online answer at their places.
    @Test func aLibraryReloadKeepsTheOnlineCards() throws {
        let previous = try APIClient.decoder.decode(Home.self, from: Data(Self.onlineJSON.utf8)).openableOnline
        let library = Home(hero: [], shelves: [
            Shelf(id: "continue", title: "Продолжить", cards: [Card(id: 8, kind: "movie", title: "New"), Card(id: 7, kind: "movie", title: "Film")]),
            Shelf(id: "recent-movies", title: "Фильмы", cards: [Card(id: 8, kind: "movie", title: "New")]),
        ])
        let merged = library.keepingOnline(from: previous)
        #expect(merged.shelves.map(\.id) == ["continue", "family", "recent-movies"])
        #expect(merged.shelves[0].cards.map(\.shelfKey)
            == ["addon:alpha:movie-9001", "addon:alpha:series-9002", "addon:beta:series-9002", "movie-8", "movie-7"])
        #expect(merged.shelves[1].cards.map(\.shelfKey) == ["tmdb-series-9002"])
        #expect(library.keepingOnline(from: nil) == library)
    }
}
