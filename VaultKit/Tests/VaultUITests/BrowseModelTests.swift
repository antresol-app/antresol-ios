import Foundation
import SwiftUI
import Synchronization
import Testing
import VaultCore
@testable import VaultUI

private func decode<T: Decodable>(_ type: T.Type, _ name: String) throws -> T {
    try APIClient.decoder.decode(T.self, from: FakeServer.capture(name))
}

/// A fake player: records what the Mac commands asked for.
@MainActor
private final class FakeTarget: CommandTarget {
    var calls: [String] = []
    func togglePlay() { calls.append("toggle") }
    func step(_ direction: Int) { calls.append("step\(direction)") }
    func close() { calls.append("close") }
}

/// A page of `count` copies of the captured movie card with ids from `first`.
private func page(first: Int, count: Int = 100, total: Int) throws -> Data {
    let card = try decode(ItemsPage.self, "items-movies").items[0]
    let cards = (0..<count).map { i -> Card in var c = card; c.id = Int64(first + i); return c }
    return try APIClient.encoder.encode(ItemsPage(items: cards, total: total))
}

@MainActor
@Suite struct BrowseModelTests {
    private let defaults = UserDefaults(suiteName: UUID().uuidString)!

    private func signedIn(_ server: FakeServer) async throws -> AppModel {
        let m = AppModel(defaults: defaults, tokens: MemoryTokenStore(), session: FakeServer.session(), plainSession: FakeServer.session())
        await m.connect(address: server.base)
        let admin = try #require(m.profiles.first { $0.hasPassword })
        await m.signIn(admin, password: "fixture-admin", deviceName: "iPhone")
        #expect(m.phase == .main)
        return m
    }

    // MARK: ActionBar

    @Test func primaryActionLabel() throws {
        var movie = try decode(ItemDetail.self, "item-movie")
        movie.files = [MediaFile(id: 1, name: "Film.mkv", size: 1, durationMs: 7_200_000)]
        movie.progress = 0
        #expect(ActionBarState(item: movie, offline: false).playLabel == "Смотреть")
        movie.progress = 0.3
        #expect(ActionBarState(item: movie, offline: false).playLabel == "Продолжить · осталось 1 ч 24 мин")
        #expect(ActionBarState(item: movie, offline: false).remaining == "Осталось 1 ч 24 мин")
        movie.progress = 0.92
        #expect(ActionBarState(item: movie, offline: false).playLabel == "Смотреть")
        #expect(ActionBarState(item: movie, offline: false).watched)
        // no file durations: the runtime in minutes
        movie.files = []
        movie.runtime = 120
        movie.progress = 0.5
        #expect(ActionBarState(item: movie, offline: false).playLabel == "Продолжить · осталось 1 ч")

        var series = try decode(ItemDetail.self, "item-series")
        var next = try #require(series.next)
        next.seasonNo = 1
        next.episodeNo = 3
        next.progress = 0
        series.next = next
        let state = ActionBarState(item: series, offline: false)
        #expect(state.playLabel == "Смотреть С1, Э3")
        // where it does not fit on one line (a narrow phone with «Трейлер»)
        #expect(state.shortPlayLabel == "Смотреть")
        #expect(state.playTarget == next.id)
        series.next?.durationMs = 3_000_000
        series.next?.progress = 0.5
        #expect(ActionBarState(item: series, offline: false).playLabel == "Продолжить С1, Э3")
        #expect(ActionBarState(item: series, offline: false).shortPlayLabel == "Продолжить")
    }

    @Test func watchedDisabledOffline() async throws {
        // the real path: a write fails offline while browsing → the session is
        // offline, MainView stays, and the action row disables the writes
        let server = FakeServer()
        server.route("GET /api/items/1", body: FakeServer.capture("item-movie"))
        let m = try await signedIn(server)
        let api = try #require(m.api)
        let detail = try await api.item(id: 1)
        #expect(!ActionBarState(item: detail, offline: m.isOffline).watchedDisabled)
        server.offline.withLock { $0 = true }
        do {
            try await api.setWatched(id: 1, watched: true)
            Issue.record("expected an offline error")
        } catch {
            #expect(m.consume(error) == false)
        }
        #expect(m.phase == .main)
        #expect(m.isOffline)
        let state = ActionBarState(item: detail, offline: m.isOffline)
        #expect(state.watchedDisabled)
        #expect(state.watchlistDisabled)
        // back online: the next refresh clears it
        server.offline.withLock { $0 = false }
        await m.refreshAddress()
        #expect(!m.isOffline)
        #expect(!ActionBarState(item: detail, offline: m.isOffline).watchedDisabled)
    }

    @Test func offlineKeepsMainView() async throws {
        let server = FakeServer()
        server.route("GET /api/home", body: FakeServer.capture("home"))
        let m = try await signedIn(server)
        m.paths[.home] = [.item(1)]
        server.offline.withLock { $0 = true }
        // Главная and a grid fail offline: their own error, no full-screen offline
        await m.loadHome()
        #expect(m.phase == .main)
        #expect(m.isOffline)
        #expect(m.homeError == L10n.offline)
        let grid = BrowseGridModel(kind: "movie")
        await grid.load(api: try #require(m.api), onError: { m.consume($0) }, onOnline: { m.noteOnline() })
        #expect(grid.error == L10n.offline)
        #expect(m.phase == .main)
        #expect(m.paths[.home] == [.item(1)])
        server.offline.withLock { $0 = false }
        await m.loadHome()
        #expect(!m.isOffline)
        #expect(m.homeError == nil)
    }

    @Test func actionStatesFromOfflineFlag() throws {
        let movie = try decode(ItemDetail.self, "item-movie")
        let online = ActionBarState(item: movie, offline: false)
        #expect(!online.watchedDisabled)
        #expect(!online.watchlistDisabled)
        #expect(online.watchedLabel == "Отметить как просмотренное")
        let offline = ActionBarState(item: movie, offline: true)
        #expect(offline.watchedDisabled)
        #expect(offline.watchlistDisabled)

        let series = try decode(ItemDetail.self, "item-series")
        // one of two episodes watched: not watched as a whole
        #expect(ActionBarState(item: series, offline: false).watchedLabel == "Отметить как просмотренное")
        var all = series
        all.seasons[0].episodes = all.seasons[0].episodes.map { var e = $0; e.watched = true; return e }
        #expect(ActionBarState(item: all, offline: false).watchedLabel == "Отметить как непросмотренное")
    }

    /// One quality badge: «HD» from the files, never «HD» and «1080p» together.
    @Test func detailBadgesKeepOneQuality() throws {
        var movie = try decode(ItemDetail.self, "item-movie")
        movie.rating = "16+"
        var file = MediaFile(id: 1, name: "Film.mkv", size: 1, durationMs: 1)
        file.resolution = "1080p"
        movie.files = [file]
        movie.card.badges = ["1080p", "Audio RU EN"]
        #expect(DetailText.badges(movie) == ["16+", "HD", "Audio RU EN"])
        // no file resolution: the card's own badge stands for the quality
        movie.files = []
        #expect(DetailText.badges(movie) == ["16+", "1080p", "Audio RU EN"])
        #expect(DetailText.isResolution("2160p") && DetailText.isResolution("4K") && !DetailText.isResolution("Audio RU"))
    }

    @Test func episodeLabels() throws {
        let series = try decode(ItemDetail.self, "item-series")
        let ep = series.seasons[0].episodes[1]
        #expect(EpisodeText.code(ep) == "С1, Э2")
        #expect(EpisodeText.title(ep) == "Серия 2")
        #expect(EpisodeText.seasonLabel(series.seasons[0]) == "Сезон 1")
        #expect(EpisodeText.seasonLabel(Season(id: 1, number: 0, title: "", episodes: [])) == "Спецвыпуски")
        #expect(L10n.episodesCount(2) == "2 серии")
        #expect(L10n.humanMinutes(166) == "2 ч 46 мин")
        #expect(L10n.humanMinutes(45) == "45 мин")
        #expect(L10n.humanMinutes(120) == "2 ч")
        #expect(DetailText.meta(series) == ["1 сезон"])
    }

    /// Reloads of the item page: only the latest one's answer is applied
    /// (an older response arriving later is dropped).
    @Test func latestLoadWins() {
        var g = LoadGeneration()
        let first = g.next(), second = g.next()
        #expect(!g.isCurrent(first))
        #expect(g.isCurrent(second))
        let third = g.next()
        #expect(!g.isCurrent(second) && g.isCurrent(third))
    }

    /// A tapped film or series opens its page with the card's header; other
    /// cards and titles the library lacks have none.
    @Test func pageSeedFromTheTappedCard() {
        let movie = Card(id: 4, kind: "movie", title: "Фильм")
        #expect(ItemDetailView.seed(from: movie)?.title == "Фильм")
        #expect(ItemDetailView.seed(from: Card(id: 5, kind: "series", title: "Сериал"))?.id == 5)
        #expect(ItemDetailView.seed(from: Card(id: 6, kind: "episode", title: "Серия")) == nil)
        #expect(ItemDetailView.seed(from: Card(id: 0, kind: "movie", title: "Вне библиотеки")) == nil)
        #expect(ItemDetailView.seed(from: nil) == nil)
    }

    /// The tile that opened a route keeps its card for the page (and still
    /// names the tile for the zoom).
    @Test func tappedTileKeepsItsCard() {
        let zoom = ZoomTransition(namespace: Namespace().wrappedValue, tab: .home)
        let card = Card(id: 4, kind: "movie", title: "Фильм")
        ZoomNote(zoom: zoom, context: "shelf")(card) { _ in }
        #expect(zoom.openedCard(.item(4)) == card)
        #expect(zoom.openedSource(.item(4)) != nil)
        #expect(zoom.openedCard(.item(5)) == nil)
    }

    /// The rows under the cast: the collection, then «Похожие»; none empty.
    @Test func relatedShelves() {
        #expect(ItemDetailView.relatedShelves(nil).isEmpty)
        #expect(ItemDetailView.relatedShelves(RelatedRows()).isEmpty)
        let a = Card(id: 1, kind: "movie", title: "A"), b = Card(id: 2, kind: "movie", title: "B", watched: true)
        let rows = RelatedRows(similar: [a], collection: CollectionRow(id: 9, name: "Матрица", parts: [a, b]))
        let shelves = ItemDetailView.relatedShelves(rows)
        #expect(shelves.map(\.id) == ["collection", "similar"])
        #expect(shelves[0].title == "Коллекция «Матрица»")
        #expect(shelves[1].title == "Похожие")
        #expect(ItemDetailView.relatedShelves(RelatedRows(similar: [a])).map(\.id) == ["similar"])
    }

    // MARK: grids

    @Test func gridPaging() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        let first = try page(first: 1, total: 150), second = try page(first: 101, total: 150)
        server.respond { seen in
            guard seen.path == "/api/items" else { return nil }
            return ((200, [:], seen.value("offset") == "100" ? second : first), 0)
        }

        let grid = BrowseGridModel(kind: "movie")
        await grid.load(api: try #require(m.api))
        #expect(grid.items.count == 100)
        #expect(grid.hasMore)
        await grid.loadMore(api: try #require(m.api))
        let calls = server.requests.filter { $0.path == "/api/items" }
        #expect(calls.count == 2)
        #expect(calls[0].value("kind") == "movie")
        #expect(calls[0].value("limit") == "100")
        #expect(calls[0].value("offset") == nil)
        #expect(calls[1].value("offset") == "100")
        #expect(calls[1].value("limit") == "100")
        #expect(grid.items.count == 200)
        #expect(Set(grid.items.map(\.id)).count == 200)
        #expect(!grid.hasMore)

        // a quiet reload (library.updated) brings back every page that was loaded
        await grid.load(api: try #require(m.api), quiet: true)
        #expect(server.requests.filter { $0.path == "/api/items" }.suffix(2).map { $0.value("offset") } == [nil, "100"])
        #expect(grid.items.count == 200)
        #expect(!grid.hasMore)

        grid.sort = .year
        await grid.load(api: try #require(m.api))
        #expect(server.requests.last?.value("sort") == "year")
        #expect(server.requests.last?.value("offset") == nil)
    }

    /// A library change reads the grid on screen again; a grid that is not shown waits until it is.
    @Test func aHiddenGridIsReadOnlyWhenShown() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        let api = try #require(m.api)
        let first = try page(first: 1, total: 100)
        server.respond { seen in seen.path == "/api/items" ? ((200, [:], first), 0) : nil }
        let shown = BrowseGridModel(kind: ""), hidden = BrowseGridModel(kind: "movie"), never = BrowseGridModel(kind: "series")
        await shown.show(api: api)
        await hidden.show(api: api)
        let calls = { server.requests.filter { $0.path == "/api/items" }.map { $0.value("kind") ?? "" } }
        #expect(calls() == ["", "movie"])
        for g in [shown, hidden, never] { g.markStale() }
        await shown.show(api: api)
        #expect(calls() == ["", "movie", ""])
        #expect(hidden.stale && !shown.stale && !never.stale)
        await hidden.show(api: api)
        await hidden.show(api: api)
        #expect(calls() == ["", "movie", "", "movie"])
    }

    @Test func staleSortPageDropped() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        let api = try #require(m.api)
        let recent1 = try page(first: 1, total: 300), recent2 = try page(first: 101, total: 300)
        let year1 = try page(first: 1001, total: 300)
        // the second «Недавно добавленные» page is slow
        server.respond { seen in
            guard seen.path == "/api/items" else { return nil }
            switch (seen.value("sort"), seen.value("offset")) {
            case ("recent", "100"): return ((200, [:], recent2), 0.4)
            case ("recent", _): return ((200, [:], recent1), 0)
            default: return ((200, [:], year1), 0)
            }
        }
        let grid = BrowseGridModel(kind: "movie")
        await grid.load(api: api)
        let more = Task { await grid.loadMore(api: api) }
        try await Task.sleep(for: .milliseconds(50))
        grid.sort = .year
        await grid.load(api: api)
        await more.value
        // the late page of the old sort is dropped
        #expect(grid.items.count == 100)
        #expect(grid.items.first?.id == 1001)
        #expect(grid.items.allSatisfy { $0.id >= 1001 })
        // and paging goes on for the new sort
        #expect(grid.hasMore)
    }

    @Test func outOfOrderFirstPagesKeepLastSort() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        let api = try #require(m.api)
        let title = try page(first: 1, total: 100), year = try page(first: 501, total: 100)
        server.respond { seen in
            guard seen.path == "/api/items" else { return nil }
            return seen.value("sort") == "title" ? ((200, [:], title), 0.4) : ((200, [:], year), 0)
        }
        let grid = BrowseGridModel(kind: "movie")
        grid.sort = .title
        let slow = Task { await grid.load(api: api) }
        try await Task.sleep(for: .milliseconds(50))
        grid.sort = .year
        await grid.load(api: api)
        await slow.value
        #expect(grid.items.first?.id == 501)
    }

    @Test func gridErrorAndEmpty() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("GET /api/items", body: Data(#"{"items":[],"total":0}"#.utf8))
        let grid = BrowseGridModel(kind: "series")
        await grid.load(api: try #require(m.api))
        #expect(grid.loaded && grid.items.isEmpty)
        #expect(BrowseGridModel.emptyTitle(kind: "series") == "Сериалов пока нет")
        #expect(BrowseGridModel.emptyTitle(kind: "movie") == "Фильмов пока нет")
        server.route("GET /api/items", status: 502, body: Data())
        await grid.load(api: try #require(m.api))
        #expect(grid.error == L10n.loadFailed)
    }

    // MARK: profile menu

    @Test func profileMenuHasNoWebUI() throws {
        let kid = try decode(Me.self, "me-kid")
        #expect(kid.isKid)
        #expect(ProfileMenu.roleLabel(kid.user) == "Детский профиль")
        // no way into the server's web UI, even for an admin
        // (a kid who may ask a parent has «Мои запросы» too: KidRequestsModelTests)
        #expect(ProfileMenu.Item.allCases == [.downloads, .requests, .settings, .pairTV, .switchProfile])
        #expect(ProfileMenu.items(for: kid.user) == [.downloads, .settings, .pairTV, .switchProfile])
        #expect(L10n.privacyPolicy == "Политика конфиденциальности")
        let admin = try decode(Me.self, "me")
        #expect(ProfileMenu.roleLabel(admin.user) == "Администратор")
        var adult = admin.user
        adult.isAdmin = false
        #expect(ProfileMenu.roleLabel(adult) == "Профиль")
    }

    /// «Вышло новое» lists followed titles off the library as TMDB cards with
    /// id 0 (two share kind and id, one may come without an id): Главная gets
    /// only the cards it can open, each once — the library's, and those with a
    /// TMDB id, which open their title page (Family & TV ruling) — so no row
    /// repeats an identity and no tap asks for /api/items/0.
    @Test func homeShowsOnlyCardsTheAppCanOpen() async throws {
        let server = FakeServer()
        server.route("GET /api/home", body: Data(#"""
        {"hero":[{"id":5,"kind":"series","title":"Show","onServer":true},{"id":0,"kind":"movie","title":"Far Film","onServer":false}],
         "shelves":[{"id":"tracked-new","title":"Вышло новое","cards":[
            {"id":5,"kind":"series","title":"Show","onServer":true},{"id":5,"kind":"series","title":"Show","onServer":true},
            {"id":0,"kind":"series","title":"Far Show","onServer":false,"tmdbId":9001},
            {"id":0,"kind":"series","title":"Other Far Show","onServer":false,"tmdbId":9002},
            {"kind":"movie","title":"Far Film"}]},
          {"id":"watchlist","title":"Хочу посмотреть","cards":[{"id":0,"kind":"movie","title":"Far Film","onServer":false}]}]}
        """#.utf8))
        let m = try await signedIn(server)
        await m.loadHome()
        let home = try #require(m.home)
        #expect(home.hero.map(\.id) == [5])
        #expect(home.shelves.map(\.id) == ["tracked-new"])
        #expect(home.shelves[0].cards.map(\.shelfKey) == ["series-5", "tmdb-series-9001", "tmdb-series-9002"])
        #expect(home.shelves[0].cards.map { Route.of($0) } == [.item(5), .title(kind: "series", tmdbId: 9001), .title(kind: "series", tmdbId: 9002)])
    }

    // MARK: events

    @Test func homeRefreshOnLibraryUpdated() async throws {
        let server = FakeServer()
        server.route("GET /api/home", body: FakeServer.capture("home"))
        let m = try await signedIn(server)
        await m.loadHome()
        #expect(m.home?.hero.isEmpty == false)
        let homeCalls = { server.requests.filter { $0.path == "/api/home" }.count }
        #expect(homeCalls() == 1)

        // a scan sends a burst of events: the screens reload once for all of them
        let event = "event: library.updated\ndata: {}\n\n"
        server.route("GET /api/events", headers: ["Content-Type": "text/event-stream"],
                     body: Data(("retry: 5000\n: connected\n\n" + event + event + event).utf8))
        m.eventRetryDelay = .seconds(30)
        m.libraryDebounce = .milliseconds(100)
        let version = m.libraryVersion
        m.startEvents()
        await eventually { homeCalls() >= 2 && m.libraryVersion != version }
        try await Task.sleep(for: .milliseconds(250))
        m.stopEvents()
        #expect(homeCalls() >= 2)
        #expect(m.libraryVersion == version + 1)
        #expect(server.requests.contains { $0.path == "/api/events" && $0.authorization == "Bearer tok" })
    }

    /// A scan sends an event per file: Главная is asked for once per burst, not once per event.
    @Test func aScanAsksForHomeOncePerBurst() async throws {
        let server = FakeServer()
        server.route("GET /api/home", body: FakeServer.capture("home"))
        let m = try await signedIn(server)
        await m.loadHome()
        let homeCalls = { server.requests.filter { $0.path == "/api/home" }.count }
        m.libraryDebounce = .milliseconds(200)
        for _ in 0..<20 { m.receive(ServerEvent(type: "library.updated", data: Data("{}".utf8))) }
        #expect(m.homeReload == nil, "nothing is asked for while the burst is on")
        await eventually { m.homeReload != nil }
        await m.homeReload?.value
        #expect(homeCalls() == 2)
    }

    /// Главная with an empty hero: an answer that can be told from the captured one.
    private func homeWithoutHero() throws -> Data {
        var object = try #require(try JSONSerialization.jsonObject(with: FakeServer.capture("home")) as? [String: Any])
        object["hero"] = [Any]()
        return try JSONSerialization.data(withJSONObject: object)
    }

    /// The first request for Главная is answered `delay` s late with the
    /// captured (older) one, every later request at once with the newer.
    private func slowFirstHome(_ server: FakeServer, delay: TimeInterval) throws -> HomeCalls {
        let full = FakeServer.capture("home"), later = try homeWithoutHero()
        let calls = HomeCalls()
        server.respond { seen in
            guard seen.path == "/api/home" else { return nil }
            return calls.next() == 1 ? ((200, [:], full), delay) : ((200, [:], later), 0)
        }
        return calls
    }

    /// The requests for Главная so far.
    final class HomeCalls: Sendable {
        private let n = Mutex(0)
        func next() -> Int { n.withLock { $0 += 1; return $0 } }
        var count: Int { n.withLock { $0 } }
    }

    /// Two events in a row: the first reload is dropped, the second's answer stays.
    @Test func aBurstOfLibraryEventsKeepsTheNewestHome() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        let calls = try slowFirstHome(server, delay: 0.5)
        m.libraryDebounce = .milliseconds(10)
        m.receive(ServerEvent(type: "library.updated", data: Data("{}".utf8)))
        // the first reload's request is on its way when the second burst comes
        await eventually { calls.count >= 1 }
        let first = try #require(m.homeReload)
        m.receive(ServerEvent(type: "library.updated", data: Data("{}".utf8)))
        await eventually { m.homeReload != first }
        let second = try #require(m.homeReload)
        // both are over: nothing is left to land later
        await first.value
        await second.value
        #expect(first.isCancelled)
        #expect(calls.count == 2)
        #expect(m.home?.hero.isEmpty == true)
    }

    /// Any two reloads, whoever asked (the screen coming back, a closed
    /// player, the pull to refresh): the earlier request's answer comes
    /// last and does not replace the later one's.
    @Test func anEarlierHomeAnswerNeverReplacesALaterOne() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        let calls = try slowFirstHome(server, delay: 0.5)
        let first = Task { await m.loadHome(quiet: true) }
        await eventually { calls.count >= 1 }
        await m.loadHome(quiet: true)
        #expect(m.home?.hero.isEmpty == true)
        // the earlier request is answered now, with the older library
        await first.value
        #expect(calls.count == 2)
        #expect(m.home?.hero.isEmpty == true)
        // and the next request is shown as usual
        await m.loadHome(quiet: true)
        #expect(calls.count == 3)
        #expect(m.home != nil)
    }

    /// «Сменить профиль» while Главная is on its way: the answer belongs
    /// to the profile that was left and is not shown to the next one.
    @Test func aHomeAnswerForAProfileThatWasLeftIsDropped() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        let calls = try slowFirstHome(server, delay: 0.5)
        let load = Task { await m.loadHome() }
        await eventually { calls.count >= 1 }
        m.libraryDebounce = .milliseconds(10)
        m.receive(ServerEvent(type: "library.updated", data: Data("{}".utf8)))
        await eventually { m.homeReload != nil }
        let reload = try #require(m.homeReload)
        await m.switchProfile()
        #expect(m.phase == .profiles)
        server.routeKidSignIn()
        let kid = try #require(m.profiles.first { !$0.hasPassword })
        await m.signIn(kid, password: nil, deviceName: "iPhone")
        #expect(m.phase == .main)
        #expect(m.homeReload == nil)
        await load.value
        await reload.value
        #expect(m.home == nil)
        #expect(m.homeError == nil)
    }

    /// A book page's «Хочу прочитать» is what Главная's «+» shows next; a refusal is taken back, and the marks go
    /// with the profile.
    @Test func thePagesWatchlistChoiceReachesHome() async throws {
        let server = FakeServer()
        server.route("GET /api/books/30", body: try APIClient.encoder.encode(
            BookDetail(card: Card(id: 30, kind: "book", title: "Book"), kind: "book")))
        server.route("POST /api/watchlist/30", status: 204, body: Data())
        let m = try await signedIn(server)
        let loader = PageLoader<BookDetail>()
        await loader.load(bookId: 30, model: m, notFound: "", fallback: "")
        #expect(m.watchlist.isOn(30) == nil)
        #expect(await loader.toggleWant(model: m) == nil)
        #expect(m.watchlist.isOn(30) == true)
        // the server refuses the way back
        _ = await loader.toggleWant(model: m)
        #expect(m.watchlist.isOn(30) == true)
        await m.switchProfile()
        server.routeKidSignIn()
        let kid = try #require(m.profiles.first { !$0.hasPassword })
        await m.signIn(kid, password: nil, deviceName: "iPhone")
        #expect(m.watchlist.isOn(30) == nil)
    }

    // MARK: Mac commands

    @Test func macCommandsWired() throws {
        let m = AppModel(defaults: defaults, tokens: MemoryTokenStore())
        let bindings = MacCommands.bindings(model: m)
        func run(_ key: KeyEquivalent, _ modifiers: EventModifiers) throws {
            let b = try #require(bindings.first { $0.key.character == key.character && $0.modifiers == modifiers }, "no binding for \(key.character)")
            b.action()
        }
        #expect(m.tab == .home)
        try run("f", .command)
        #expect(m.tab == .search)
        try run("2", .command)
        #expect(m.tab == .video)
        try run("3", .command)
        #expect(m.tab == .tv)
        try run("5", .command)
        #expect(m.tab == .books)
        #expect(!bindings.contains { $0.key.character == "6" && $0.modifiers == .command })

        // without a player or reader the playback commands are off
        #expect(!m.hasCommandTarget)
        let target = FakeTarget()
        m.commandTarget = target
        #expect(m.hasCommandTarget)
        try run(.space, [])
        try run(.rightArrow, [])
        try run(.leftArrow, [])
        try run("w", .command)
        #expect(target.calls == ["toggle", "step1", "step-1", "close"])
        m.commandTarget = nil
        #expect(!m.hasCommandTarget)
    }

    @Test func macPlaybackCommandsFollowTarget() {
        let m = AppModel(defaults: defaults, tokens: MemoryTokenStore())
        func enabled(_ key: KeyEquivalent) -> Bool? {
            MacCommands.bindings(model: m).first { $0.key.character == key.character && $0.modifiers.isEmpty }?.enabled
        }
        #expect(enabled(.space) == false)
        #expect(enabled(.leftArrow) == false)
        #expect(enabled(.rightArrow) == false)
        let target = FakeTarget()
        m.commandTarget = target
        #expect(enabled(.space) == true)
        #expect(enabled(.rightArrow) == true)
        m.commandTarget = nil
        #expect(enabled(.space) == false)
    }

    /// «Поиск» is a tab on iPad and Mac: ⌘F selects it, routes go on its
    /// own stack, and it starts with the scope of the section it was opened
    /// from. On iPhone (five tabs fit: «ТВ» is one) it is pushed on the
    /// section's stack from the top bar.
    @Test func searchIsATab() {
        let m = AppModel(defaults: defaults, tokens: MemoryTokenStore())
        m.select(.music)
        try? MacCommands.bindings(model: m).first { $0.key.character == "f" }.map { $0.action() }
        #expect(m.tab == .search)
        #expect(m.search.scope == .music)
        m.open(.item(7))
        #expect(m.paths[.search] == [.item(7)])
        #expect(m.paths[.music] == nil)
        // iPhone: on the stack of the section it was opened from, once
        m.setCompactWidth(true)
        #expect(m.tab == .home)
        m.select(.music)
        m.select(.search)
        m.select(.search)
        #expect(m.tab == .music && m.paths[.music] == [.search] && m.search.scope == .music)
        m.setCompactWidth(false)
        m.select(.video)
        m.open(.item(8))
        #expect(m.paths[.video] == [.item(8)])
        #expect(MainTab.numbered == [.home, .video, .tv, .music, .books])
    }

    // MARK: routes

    @Test func demoRoutesListed() {
        for r in ["home", "movies", "detail-movie", "detail-series", "search", "menu", "tv"] {
            #expect(DemoMode.routes.contains(r))
        }
    }
}
