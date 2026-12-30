import Foundation
import Synchronization
import Testing
import VaultCore
@testable import VaultUI

/// The addons' search cards end to end on a fake server: they come with the
/// search, their button opens the step sheet, their state is followed, and
/// another query takes them away. Nothing here names an addon the app knows.
@MainActor
@Suite(.serialized) struct SearchCardFlowTests {
    private let defaults = UserDefaults(suiteName: UUID().uuidString)!
    private let support = FileManager.default.temporaryDirectory.appending(path: "vault-tests-\(UUID().uuidString)")

    private nonisolated static let info = #"{"v":1,"ways":[],"search":{"label":"From a link"}}"#
    private nonisolated static let oldShape = #"{"titles":[{"kind":"movie","tmdbId":603,"title":"Sample Film"}]}"#
    private nonisolated static let stepJSON = #"""
    {"title":"Quality","rows":[{"ref":"c-idle:1080","label":"1080p","detail":"about 450 MB","current":true,"final":true},
                               {"ref":"c-idle:720","label":"720p","final":true}]}
    """#
    private nonisolated static let busy = #"{"ways":{"fetch":{"active":true,"fraction":0.7,"text":"Downloading 70%","cancel":true}}}"#
    private nonisolated static let ready = #"{"ways":{"fetch":{"active":false,"libraryItemId":43}}}"#
    private nonisolated static let none = #"{"ways":{}}"#
    private nonisolated static let busyState = WayState(active: true, fraction: 0.7, text: "Downloading 70%", cancel: true)

    private nonisolated static let base = "/api/addons/alpha/x/app"
    private nonisolated static let query = "https://example.com/clip"

    /// A signed-in model whose search shows cards; `addons` routes the addon list and the info of «alpha».
    private func signedIn(_ server: FakeServer, kid: Bool = false, addons: Bool = true) async throws -> AppModel {
        let m = AppModel(defaults: defaults, tokens: MemoryTokenStore(), session: FakeServer.session(),
                         plainSession: FakeServer.session(), supportDirectory: support)
        if kid { server.routeKidSignIn() }
        await m.connect(address: server.base)
        let profiles = try APIClient.decoder.decode([ProfileSummary].self, from: FakeServer.capture("profiles"))
        if kid {
            let child = try #require(profiles.first { !$0.hasPassword })
            await m.signIn(child, password: nil, deviceName: "iPhone")
        } else {
            let admin = try #require(profiles.first { $0.hasPassword })
            await m.signIn(admin, password: "fixture-admin", deviceName: "iPhone")
        }
        #expect(m.phase == .main)
        if addons {
            server.route("GET /api/addons/web", body: Data(#"[{"id":"alpha","entry":"/e.js"}]"#.utf8))
            server.route("GET \(Self.base)", body: Data(Self.info.utf8))
        }
        server.route("GET /api/search", body: Data("{}".utf8))
        server.route("GET \(Self.base)/search", body: FakeServer.capture("cards-search"))
        m.search.showsCards = true
        m.search.searches = { [weak m] in m?.ways.searches ?? [] }
        return m
    }

    /// The model with the four sample cards on its search page.
    private func withCards(_ server: FakeServer) async throws -> AppModel {
        let m = try await signedIn(server)
        await m.ensureWays()
        m.search.query = Self.query
        m.search.startWays(Self.query, api: try #require(m.api))
        #expect(await eventually { !m.search.waySections.isEmpty && !m.search.waysPending })
        return m
    }

    private func card(_ m: AppModel, _ ref: String) throws -> SearchCard {
        try #require(m.search.waySections.first?.cards.first { $0.ref == ref })
    }

    private func body(_ server: FakeServer, _ call: String) throws -> [String: String] {
        let seen = try #require(server.requests.last { $0.method == "POST" && $0.path == "\(Self.base)/\(call)" })
        let data = try #require(seen.body)
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: String])
    }

    private func stateRequests(_ server: FakeServer) -> [FakeServer.Seen] {
        server.requests.filter { $0.path == "\(Self.base)/state" }
    }

    /// Answers each state question with the next of `answers` (the last one from then on); nil is a failure.
    private func states(_ server: FakeServer, _ answers: [String?]) {
        let asked = Mutex(0)
        server.respond { seen in
            guard seen.path == "\(Self.base)/state" else { return nil }
            let n = asked.withLock { $0 += 1; return $0 }
            guard let answer = answers[min(n, answers.count) - 1] else {
                return ((502, [:], Data(#"{"error":"down"}"#.utf8)), 0)
            }
            return ((200, [:], Data(answer.utf8)), 0)
        }
    }

    private func sections(_ cards: [SearchCard]) -> [WaySearchSection] {
        [WaySearchSection(addon: "alpha", label: "From a link", titles: [], cards: cards)]
    }

    private nonisolated static let busyCard = SearchCard(ref: "c-busy", way: "fetch", label: "Download", title: "Second clip",
                                                         state: WayState(active: true, fraction: 0.4, text: "Downloading 40%", cancel: true))

    // MARK: the search

    @Test func cardsComeUnderTheAddonsHeading() async throws {
        let server = FakeServer()
        let m = try await withCards(server)
        let section = try #require(m.search.waySections.first)
        #expect(m.search.waySections.count == 1 && section.addon == "alpha" && section.label == "From a link")
        #expect(section.titles.isEmpty && section.cards.map(\.ref) == ["c-idle", "c-busy", "c-have", "c-error"])
        // each card starts from the state the search answered with
        #expect(m.search.cards.look(addon: "alpha", card: section.cards[1])
                == .progress(fraction: 0.4, text: "Downloading 40%", cancellable: true))
        let asked = try #require(server.requests.last { $0.path == "\(Self.base)/search" })
        #expect(asked.value("q") == Self.query)
        // titles only: the section as it always was
        server.route("GET \(Self.base)/search", body: Data(Self.oldShape.utf8))
        m.search.startWays("sample", api: try #require(m.api))
        #expect(await eventually { m.search.waySections.first?.titles.map(\.title) == ["Sample Film"] })
        #expect(m.search.waySections.first?.cards.isEmpty == true && m.search.cards.states.isEmpty)
    }

    @Test func everyScopeKeepsTheCards() {
        let clip = SearchCard(ref: "c", way: "w", label: "Go", title: "Clip")
        let movie = WayTitle(kind: "movie", tmdbId: 1, title: "Film")
        let found = [WaySearchSection(addon: "alpha", label: "A", titles: [], cards: [clip]),
                     WaySearchSection(addon: "beta", label: "B", titles: [movie], cards: [clip])]
        for scope in SearchScope.allCases {
            let narrowed = scope.narrow(found)
            #expect(narrowed.map(\.addon) == ["alpha", "beta"], "\(scope)")
            #expect(narrowed.map(\.cards) == [[clip], [clip]], "\(scope)")
        }
        #expect(SearchScope.music.narrow(found).allSatisfy { $0.titles.isEmpty })
        #expect(SearchScope.books.narrow(found).allSatisfy { $0.titles.isEmpty })
        #expect(SearchScope.series.narrow(found)[1].titles.isEmpty && SearchScope.movies.narrow(found)[1].titles == [movie])
    }

    @Test func aServerWithoutAddonsOrAKidShowsNoCardAndAsksNothing() async throws {
        for kid in [false, true] {
            let server = FakeServer()
            let m = try await signedIn(server, kid: kid, addons: kid)
            let api = try #require(m.api)
            await m.ensureWays()
            m.search.query = Self.query
            await m.search.run(Self.query, api: api)
            m.search.waysChanged(api: api)
            await m.search.cards.watch(api: api, sections: m.search.waySections, settle: 3)
            try await Task.sleep(for: .milliseconds(100))
            #expect(m.search.waySections.isEmpty && !m.search.waysPending, "kid \(kid)")
            #expect(!server.requests.contains { $0.path.contains("/x/app") }, "kid \(kid)")
        }
    }

    @Test func whereCardsAreNotShownNoneComeAndNoStateIsAsked() async throws {
        #if os(macOS)
        #expect(!SearchModel.cardsSupported && !SearchModel().showsCards)
        #endif
        let server = FakeServer()
        let m = try await signedIn(server)
        m.search.showsCards = false
        await m.ensureWays()
        let api = try #require(m.api)
        m.search.startWays(Self.query, api: api)
        #expect(await eventually { !m.search.waysPending })
        #expect(server.requests.contains { $0.path == "\(Self.base)/search" })
        #expect(m.search.waySections.isEmpty && m.search.cards.states.isEmpty)
        await m.search.cards.watch(api: api, sections: m.search.waySections, settle: 3)
        #expect(stateRequests(server).isEmpty)
    }

    @Test func anotherQueryDropsTheCardsAtOnce() async throws {
        let search = SearchModel()
        search.showsCards = true
        search.searches = { [AddonCatalog.Search(addon: "alpha", label: "From a link")] }
        let late = Mutex<CheckedContinuation<Void, Never>?>(nil)
        search.askAddon = { _, _, q, _ in
            // an answer that comes however late, cancelled or not
            if q == "late" { await withCheckedContinuation { c in late.withLock { $0 = c } } }
            let titles = q == "both" ? [WayTitle(kind: "movie", tmdbId: 1, title: "Film")] : []
            return WaySearchResult(titles: titles, cards: [Self.busyCard])
        }
        let api = APIClient(resolver: AddressResolver(addresses: [URL(string: "http://cards.test:8420")!], probe: { _ in nil }), token: "t")
        search.query = "one"
        search.startWays("one", api: api)
        #expect(await eventually { !search.waySections.isEmpty })
        #expect(!search.cards.states.isEmpty)
        // the same words with a space after them are the same query
        search.query = "one "
        search.changed(api: api, debounce: .seconds(30))
        #expect(!search.waySections.isEmpty && !search.cards.states.isEmpty)
        search.query = "two"
        search.changed(api: api, debounce: .seconds(30))
        #expect(search.waySections.isEmpty && search.cards.states.isEmpty && !search.waysPending)
        // nothing is asked for the new query before its pause is over
        search.waysChanged(api: api)
        #expect(!search.waysPending)
        // a section with titles keeps them and loses its cards
        search.query = "both"
        search.startWays("both", api: api)
        #expect(await eventually { !search.waySections.isEmpty })
        search.query = "three"
        search.changed(api: api, debounce: .seconds(30))
        #expect(search.waySections.map(\.titles.count) == [1] && search.waySections.map(\.cards.count) == [0])
        // an answer of the old query that comes late is ignored
        search.query = "late"
        search.startWays("late", api: api)
        #expect(await eventually { late.withLock { $0 != nil } })
        search.query = "four"
        search.changed(api: api, debounce: .seconds(30))
        late.withLock { $0 }?.resume()
        try await Task.sleep(for: .milliseconds(100))
        #expect(search.waySections.allSatisfy { $0.cards.isEmpty } && search.cards.states.isEmpty && !search.waysPending)
        // a cleared field clears everything
        search.query = ""
        search.changed(api: api)
        #expect(search.waySections.isEmpty && search.cards.states.isEmpty)
    }

    @Test func eachScopeAsksTheAddonsForItsKinds() {
        #expect(SearchScope.all.addonKind == nil)
        #expect(SearchScope.movies.addonKind == nil && SearchScope.series.addonKind == nil)
        #expect(SearchScope.music.addonKind == "music")
        #expect(SearchScope.books.addonKind == "book,audiobook")
        // the audiobooks and comics tiles narrow to «Книги» too
        #expect(SearchTile.all.filter { $0.scope == .books }.map(\.id) == ["books", "audiobooks", "comics"])
    }

    @Test func anotherScopeAsksTheAddonsAgainWithItsKind() async throws {
        let search = SearchModel()
        search.showsCards = true
        search.searches = { [AddonCatalog.Search(addon: "alpha", label: "Catalog")] }
        let asked = Mutex<[String?]>([])
        let late = Mutex<CheckedContinuation<Void, Never>?>(nil)
        let book = SearchCard(ref: "b1", way: "keep", label: "Add", title: "Crime and Punishment",
                              art: "portrait")
        search.askAddon = { _, _, _, kind in
            asked.withLock { $0.append(kind) }
            // the music scope's answer comes late, after the scope moved on
            if kind == "music" { await withCheckedContinuation { c in late.withLock { $0 = c } } }
            switch kind {
            case "book,audiobook"?: return WaySearchResult(cards: [book])
            case "music"?: return WaySearchResult(cards: [SearchCard(ref: "m1", way: "keep", label: "Add", title: "Album", art: "square")])
            default: return WaySearchResult(titles: [WayTitle(kind: "movie", tmdbId: 1, title: "Film")], cards: [Self.busyCard])
            }
        }
        let api = APIClient(resolver: AddressResolver(addresses: [URL(string: "http://cards.test:8420")!], probe: { _ in nil }), token: "t")
        search.query = "crime"
        search.startWays("crime", api: api)
        #expect(await eventually { !search.waysPending && search.waySections.first?.cards.count == 1 })
        #expect(asked.withLock { $0 } == [nil])
        // films to shows: the same kind, nothing is asked again
        search.scope = .movies
        search.scopeChanged(api: api)
        search.scope = .series
        search.scopeChanged(api: api)
        #expect(!search.waysPending && asked.withLock { $0 } == [nil])
        // «Книги»: the old cards go at once, the titles stay until the answer
        search.scope = .books
        search.scopeChanged(api: api)
        #expect(search.waySections.map(\.titles.count) == [1] && search.waySections.allSatisfy { $0.cards.isEmpty })
        #expect(search.cards.states.isEmpty)
        #expect(await eventually { !search.waysPending && search.waySections.first?.cards.map(\.ref) == ["b1"] })
        #expect(asked.withLock { $0 } == [nil, "book,audiobook"])
        #expect(search.scope.narrow(search.waySections).first?.cards.map(\.ref) == ["b1"])
        // a scope left before its addons answered: that answer is dropped
        search.scope = .music
        search.scopeChanged(api: api)
        #expect(await eventually { late.withLock { $0 != nil } })
        search.scope = .books
        search.scopeChanged(api: api)
        #expect(await eventually { !search.waysPending && search.waySections.first?.cards.map(\.ref) == ["b1"] })
        late.withLock { $0 }?.resume()
        try await Task.sleep(for: .milliseconds(100))
        #expect(search.waySections.first?.cards.map(\.ref) == ["b1"] && !search.waysPending)
        #expect(asked.withLock { $0 } == [nil, "book,audiobook", "music", "book,audiobook"])
        // the addons changing ask with the current scope's kind
        search.waysChanged(api: api)
        #expect(await eventually { asked.withLock { $0 }.count == 5 })
        #expect(asked.withLock { $0 }.last == "book,audiobook")
        // nothing typed yet: a scope asks nothing
        let idle = SearchModel()
        idle.searches = search.searches
        idle.askAddon = search.askAddon
        idle.scope = .books
        idle.scopeChanged(api: api)
        #expect(!idle.waysPending && asked.withLock { $0 }.count == 5)
    }

    @Test func aLinkPastedBeforeTheAddonsAreKnownStillGetsItsCard() async throws {
        let search = SearchModel()
        search.showsCards = true
        let known = Mutex<[AddonCatalog.Search]>([])
        let asked = Mutex<[String]>([])
        search.searches = { known.withLock { $0 } }
        search.askAddon = { _, _, q, _ in
            asked.withLock { $0.append(q) }
            return WaySearchResult(cards: [Self.busyCard])
        }
        let api = APIClient(resolver: AddressResolver(addresses: [URL(string: "http://cards.test:8420")!], probe: { _ in nil }), token: "t")
        search.query = Self.query
        search.startWays(Self.query, api: api)
        search.waysChanged(api: api)
        #expect(search.waySections.isEmpty && !search.waysPending && asked.withLock { $0 }.isEmpty)
        known.withLock { $0 = [AddonCatalog.Search(addon: "alpha", label: "From a link")] }
        search.waysChanged(api: api)
        #expect(await eventually { search.waySections.first?.cards.count == 1 })
        #expect(asked.withLock { $0 } == [Self.query])
        // no addons any more (another profile, a kid's): the card goes and nothing is asked
        known.withLock { $0 = [] }
        search.waysChanged(api: api)
        #expect(search.waySections.isEmpty && search.cards.states.isEmpty && !search.waysPending)
        #expect(asked.withLock { $0 }.count == 1)
    }

    // The same, on the app's own model: the query is run first, the server's addons are learnt after.
    @Test func theCardComesOnceTheCatalogIsLoaded() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        let api = try #require(m.api)
        m.search.query = Self.query
        await m.search.run(Self.query, api: api)
        #expect(m.search.waySections.isEmpty)
        await m.ensureWays()
        m.search.waysChanged(api: api)
        #expect(await eventually { m.search.waySections.first?.cards.count == 4 })
    }

    @Test func askingTheSameQueryAgainKeepsWhatWasLearntOfACard() async throws {
        let server = FakeServer()
        let m = try await withCards(server)
        let api = try #require(m.api)
        let busy = try card(m, "c-busy")
        states(server, [Self.ready])
        await m.search.cards.watch(api: api, sections: m.search.waySections)
        #expect(m.search.cards.look(addon: "alpha", card: busy) == .open(itemId: 43))
        let searched = server.requests.filter { $0.path == "\(Self.base)/search" }.count
        m.search.waysChanged(api: api)
        // the cards stay on screen while the addon is asked again
        #expect(m.search.waySections.first?.cards.count == 4)
        #expect(await eventually { !m.search.waysPending })
        #expect(server.requests.filter { $0.path == "\(Self.base)/search" }.count == searched + 1)
        #expect(m.search.cards.look(addon: "alpha", card: busy) == .open(itemId: 43))
        // a card whose answer says something else starts from that; one that is gone is forgotten
        server.route("GET \(Self.base)/search", body: Data(#"""
        {"titles":[],"cards":[{"ref":"c-busy","way":"fetch","label":"Download","title":"Second clip",
                               "state":{"active":false,"text":"This clip is not available"}}]}
        """#.utf8))
        m.search.waysChanged(api: api)
        #expect(await eventually { !m.search.waysPending && m.search.waySections.first?.cards.count == 1 })
        #expect(m.search.cards.look(addon: "alpha", card: try card(m, "c-busy")) == .action(message: "This clip is not available"))
        #expect(m.search.cards.states.keys.map(\.ref) == ["c-busy"])
    }

    @Test func whileAnAddonIsStillSearchingThePageIsNotEmpty() async throws {
        let search = SearchModel()
        search.showsCards = true
        search.searches = { [AddonCatalog.Search(addon: "alpha", label: "From a link"), AddonCatalog.Search(addon: "beta", label: "Other")] }
        search.askAddon = { _, addon, _, _ in
            guard addon == "alpha" else { throw APIError.server(status: 502, message: "down") }
            try await Task.sleep(for: .milliseconds(200))
            return WaySearchResult(cards: [Self.busyCard])
        }
        let api = APIClient(resolver: AddressResolver(addresses: [URL(string: "http://cards.test:8420")!], probe: { _ in nil }), token: "t")
        #expect(!search.waysPending)
        search.startWays(Self.query, api: api)
        #expect(search.waysPending && search.waySections.isEmpty)
        try await Task.sleep(for: .milliseconds(50))
        // one addon failed already, the other is still searching
        #expect(search.waysPending)
        #expect(await eventually { !search.waysPending })
        #expect(search.waySections.map(\.addon) == ["alpha"] && search.waySections.first?.cards.count == 1)
    }

    @Test func aSecondLinkIsStillBeingSearchedNotNothingFound() async throws {
        let server = FakeServer()
        let m = try await signedIn(server, addons: false)
        let api = try #require(m.api)
        // nothing asked yet: the first answer is still to come
        m.search.query = "https://example.com/one"
        #expect(m.search.stillSearching)
        await m.search.run("https://example.com/one", api: api)
        #expect(m.search.answered == "https://example.com/one" && !m.search.stillSearching)
        // a space after the words is the same query
        m.search.query = "https://example.com/one "
        #expect(!m.search.stillSearching)
        // the second link, before the library answered it: the first one's «nothing» says nothing about it
        m.search.query = "https://example.com/two"
        m.search.changed(api: api, debounce: .seconds(30))
        #expect(m.search.stillSearching)
        await m.search.run("https://example.com/two", api: api)
        #expect(!m.search.stillSearching)
    }

    @Test func aLibraryChangeDoesNotDropTheQueryThatWaits() async throws {
        let server = FakeServer()
        let m = try await signedIn(server, addons: false)
        let api = try #require(m.api)
        m.search.query = "one"
        await m.search.run("one", api: api)
        m.search.query = "two"
        m.search.changed(api: api, debounce: .milliseconds(100))
        m.search.refresh(api: api)
        #expect(await eventually { m.search.answered == "two" })
        #expect(!m.search.stillSearching)
        // with nothing waiting, the answered query is asked again
        let asked = server.requests.filter { $0.path == "/api/search" }.count
        m.search.refresh(api: api)
        #expect(await eventually { server.requests.filter { $0.path == "/api/search" }.count == asked + 1 })
        #expect(server.requests.last { $0.path == "/api/search" }?.value("q") == "two")
    }

    @Test func aFailedReAskKeepsTheCardsOnScreen() async throws {
        let server = FakeServer()
        let m = try await withCards(server)
        let api = try #require(m.api)
        let busy = try card(m, "c-busy")
        let searched = server.requests.filter { $0.path == "\(Self.base)/search" }.count
        server.error("GET \(Self.base)/search", status: 502, message: "down")
        m.search.waysChanged(api: api)
        #expect(await eventually { !m.search.waysPending })
        #expect(server.requests.filter { $0.path == "\(Self.base)/search" }.count == searched + 1)
        #expect(m.search.waySections.first?.cards.map(\.ref) == ["c-idle", "c-busy", "c-have", "c-error"])
        #expect(m.search.cards.look(addon: "alpha", card: busy) == .progress(fraction: 0.4, text: "Downloading 40%", cancellable: true))
        // an answer that has nothing is an answer: the cards go
        server.route("GET \(Self.base)/search", body: Data(#"{"titles":[],"cards":[]}"#.utf8))
        m.search.waysChanged(api: api)
        #expect(await eventually { !m.search.waysPending && m.search.waySections.isEmpty })
        // another query whose question fails keeps nothing of the one before
        server.route("GET \(Self.base)/search", body: Data(Self.oldShape.utf8))
        m.search.startWays("sample", api: api)
        #expect(await eventually { !m.search.waysPending && !m.search.waySections.isEmpty })
        server.error("GET \(Self.base)/search", status: 502, message: "down")
        m.search.startWays("other", api: api)
        #expect(await eventually { !m.search.waysPending })
        #expect(m.search.waySections.isEmpty)
    }

    // «Повторить» and a query set before the page appeared run outside the model's own task:
    // the next query cannot cancel them.
    @Test func aLateAnswerOfAnOlderQueryIsNotTheAnswer() async throws {
        for status in [200, 502] {
            let server = FakeServer()
            let m = try await signedIn(server, addons: false)
            let api = try #require(m.api)
            // the library answers «one» late, «two» at once
            server.respond { seen in
                guard seen.path == "/api/search" else { return nil }
                let late = seen.value("q") == "one"
                return ((late ? status : 200, [:], Data("{}".utf8)), late ? 0.3 : 0)
            }
            m.search.query = "one"
            let old = Task { await m.search.run("one", api: api) }
            #expect(await eventually { server.requests.contains { $0.path == "/api/search" } })
            m.search.query = "two"
            m.search.changed(api: api, debounce: .zero)
            #expect(await eventually { m.search.answered == "two" })
            await old.value
            #expect(m.search.answered == "two" && !m.search.stillSearching, "status \(status)")
            #expect(m.search.error == nil, "status \(status)")
        }
    }

    @Test func titlesOfTheQueryBeforeAreNotKeptUnderTheNext() async throws {
        let search = SearchModel()
        search.searches = { [AddonCatalog.Search(addon: "alpha", label: "From a link")] }
        let asked = Mutex(0)
        search.askAddon = { _, _, q, _ in
            if q == "a" { return WaySearchResult(titles: [WayTitle(kind: "movie", tmdbId: 1, title: "Film of A")]) }
            // the first question for «b» takes long, the next one fails
            if asked.withLock({ $0 += 1; return $0 }) == 1 { try await Task.sleep(for: .seconds(60)) }
            throw APIError.server(status: 502, message: "down")
        }
        let api = APIClient(resolver: AddressResolver(addresses: [URL(string: "http://cards.test:8420")!], probe: { _ in nil }), token: "t")
        search.query = "a"
        search.startWays("a", api: api)
        #expect(await eventually { !search.waysPending && !search.waySections.isEmpty })
        search.query = "b"
        search.changed(api: api, debounce: .seconds(30))
        search.startWays("b", api: api)
        // the titles of «a» stay until «b» is answered
        #expect(search.waySections.map { $0.titles.map(\.title) } == [["Film of A"]])
        #expect(await eventually { asked.withLock { $0 } == 1 })
        // the addons change before that first answer, and asking again fails
        search.waysChanged(api: api)
        #expect(await eventually { !search.waysPending && asked.withLock { $0 } == 2 })
        #expect(search.waySections.isEmpty)
    }

    // MARK: the demo screen

    @Test func theDemoScreenHasItsFourCardsAndNoOtherScreenAnAddon() throws {
        #expect(DemoMode.routes.contains("search-cards"))
        for language in ["en", "ru"] {
            let data = try #require(DemoData.data("demo-cards-\(language)"))
            let info = try APIClient.decoder.decode(AppInfo.self, from: data)
            let found = try APIClient.decoder.decode(WaySearchResult.self, from: data)
            #expect(info.search != nil && info.ways.isEmpty, "\(language)")
            #expect(found.cards.map(\.ref) == ["c-idle", "c-busy", "c-have", "c-error"], "\(language)")
            #expect(found.cards.map { CardLook.of($0, state: nil) } == [
                .action(message: nil),
                .progress(fraction: 0.4, text: found.cards[1].state?.text, cancellable: true),
                .open(itemId: 1),
                .action(message: found.cards[3].state?.text),
            ], "\(language)")
            for card in found.cards {
                let poster = try #require(card.poster)
                let file = try #require(DemoData.directory).appending(path: "images" + poster.dropFirst("/api/images".count))
                #expect(FileManager.default.fileExists(atPath: file.path), "\(poster)")
            }
        }
        #expect(try DemoData.decode(SearchResult.self, "demo-cards-search").isEmpty)
        let paths = ["/api/addons/web", "/api/addons/demo/x/app", "/api/addons/demo/x/app/search", "/api/search"]
        #expect(paths.allSatisfy { DemoURLProtocol.searchCards($0, arguments: ["-VaultScreen", "search-cards"]) != nil })
        #expect(paths.allSatisfy { DemoURLProtocol.searchCards($0, arguments: ["-VaultScreen", "search"]) == nil })
        #expect(DemoURLProtocol.searchCards("/api/addons/demo/x/app/state", arguments: ["search-cards"]) == nil)
    }

    // MARK: what the control row shows

    @Test func theLookFollowsTheStateThenTheLibraryItem() {
        let idle = SearchCard(ref: "c-idle", way: "fetch", label: "Download", title: "Clip")
        let have = SearchCard(ref: "c-have", way: "fetch", label: "Download", title: "Clip", libraryItemId: 42)
        let failed = WayState(active: false, text: "This clip is not available")
        #expect(CardLook.of(idle, state: nil) == .action(message: nil))
        #expect(CardLook.of(idle, state: Self.busyState) == .progress(fraction: 0.7, text: "Downloading 70%", cancellable: true))
        #expect(CardLook.of(idle, state: WayState(active: false, libraryItemId: 43)) == .open(itemId: 43))
        #expect(CardLook.of(have, state: .idle) == .open(itemId: 42))
        #expect(CardLook.of(have, state: nil) == .open(itemId: 42))
        // the newer item wins over the card's own
        #expect(CardLook.of(have, state: WayState(active: false, libraryItemId: 43)) == .open(itemId: 43))
        // a transfer under way comes before the item
        #expect(CardLook.of(have, state: WayState(active: true)) == .progress(fraction: nil, text: nil, cancellable: false))
        #expect(CardLook.of(idle, state: failed) == .action(message: "This clip is not available"))
        // the card's own state counts until a newer one came
        #expect(CardLook.of(Self.busyCard, state: nil) == .progress(fraction: 0.4, text: "Downloading 40%", cancellable: true))
        #expect(CardLook.of(Self.busyCard, state: .idle) == .action(message: nil))
    }

    @Test func openGoesToThePageTheCardNames() {
        let book = SearchCard(ref: "b", way: "keep", label: "Add", title: "Book", libraryItemId: 41, libraryKind: "book")
        let audio = SearchCard(ref: "a", way: "keep", label: "Add", title: "Audio", libraryKind: "audiobook")
        #expect(CardLook.of(book, state: nil) == .open(itemId: 41, kind: "book"))
        // an item the state learnt keeps the card's kind
        #expect(CardLook.of(audio, state: WayState(active: false, libraryItemId: 44)) == .open(itemId: 44, kind: "audiobook"))
        #expect(Route.of(libraryItem: 41, kind: "book") == .book(41))
        #expect(Route.of(libraryItem: 44, kind: "audiobook") == .audiobook(44))
        #expect(Route.of(libraryItem: 7, kind: "album") == .album(7))
        // no kind (an older addon) or one this app does not know: the video page
        #expect(Route.of(libraryItem: 42, kind: nil) == .item(42))
        #expect(Route.of(libraryItem: 42, kind: "comic") == .item(42))
        #expect(SearchCardView.Art("portrait") == .portrait && SearchCardView.Art("square") == .square)
        #expect(SearchCardView.Art(nil) == .wide && SearchCardView.Art("round") == .wide)
        #expect(SearchCardView.Art.portrait.variant.ratio == CardView.Variant.poster.ratio)
    }

    @Test func aWayMissingFromTheAnswerIsIdle() async throws {
        let model = CardStateModel()
        model.ask = { _, _ in ["other": WayState(active: true)] }
        model.sleep = { _ in }
        let found = sections([Self.busyCard])
        model.seed(found)
        await model.watch(api: nil, sections: found)
        #expect(model.look(addon: "alpha", card: Self.busyCard) == .action(message: nil))
        model.clear()
        #expect(model.states.isEmpty)
    }

    // MARK: the button

    @Test func theButtonOpensTheStepsAndAFinalRowRuns() async throws {
        let server = FakeServer()
        let m = try await withCards(server)
        server.route("POST \(Self.base)/step", body: Data(Self.stepJSON.utf8))
        server.route("POST \(Self.base)/run", body: Data(#"{"done":"Download started"}"#.utf8))
        let clip = try card(m, "c-idle")
        let stamp = m.wayStamp
        m.openCard(clip, addon: "alpha")
        let picker = try #require(m.wayPicker)
        #expect(picker.subject.title == clip.title && picker.entry.way.label == "Download")
        await picker.start()
        #expect(picker.title == "Quality" && picker.current?.rows.map(\.ref) == ["c-idle:1080", "c-idle:720"])
        // the way and the ref, nothing of a title
        #expect(try body(server, "step") == ["way": "fetch", "ref": "c-idle"])
        let outcome = await picker.choose(try #require(picker.current?.rows.first))
        #expect(outcome == .done("Download started"))
        #expect(try body(server, "run") == ["way": "fetch", "ref": "c-idle:1080"])
        #expect(m.wayNotice?.text == "Download started" && m.wayNotice?.isError == false && m.wayStamp == stamp + 1)
        #expect(m.video == nil)
    }

    @Test func aRowThatIsNotFinalAsksTheNextListWithItsRef() async throws {
        let server = FakeServer()
        let m = try await withCards(server)
        server.route("POST \(Self.base)/step", body: Data(#"{"rows":[{"ref":"next-1","label":"More","final":false}]}"#.utf8))
        m.openCard(try card(m, "c-idle"), addon: "alpha")
        let picker = try #require(m.wayPicker)
        await picker.start()
        await picker.choose(try #require(picker.current?.rows.first))
        #expect(try body(server, "step") == ["way": "fetch", "ref": "next-1"])
        #expect(picker.steps.count == 2 && !server.requests.contains { $0.path == "\(Self.base)/run" })
    }

    @Test func aRefusedRunStaysInTheSheetWithTheServersWords() async throws {
        let server = FakeServer()
        let m = try await withCards(server)
        server.route("POST \(Self.base)/step", body: Data(Self.stepJSON.utf8))
        server.error("POST \(Self.base)/run", status: 409, message: "Not enough free space")
        let stamp = m.wayStamp
        m.openCard(try card(m, "c-idle"), addon: "alpha")
        let picker = try #require(m.wayPicker)
        await picker.start()
        await picker.choose(try #require(picker.current?.rows.first))
        #expect(picker.failure == "Not enough free space" && m.wayPicker === picker)
        #expect(m.wayStamp == stamp && m.wayNotice == nil)
    }

    @Test func anyAnswerOfARunButDoneIsAFailure() async throws {
        for answer in [#"{"pick":true}"#, #"{"input":"in1"}"#, #"{"play":{"kind":"mp4","url":"/v"}}"#, #"{"ok":true}"#, #"{"error":"x"}"#] {
            let server = FakeServer()
            let m = try await withCards(server)
            server.route("POST \(Self.base)/step", body: Data(Self.stepJSON.utf8))
            server.route("POST \(Self.base)/run", body: Data(answer.utf8))
            let stamp = m.wayStamp
            m.openCard(try card(m, "c-idle"), addon: "alpha")
            let picker = try #require(m.wayPicker)
            await picker.start()
            let outcome = await picker.choose(try #require(picker.current?.rows.first))
            #expect(outcome == .failed(L10n.actionFailed), "\(answer)")
            #expect(m.wayPicker === picker && m.video == nil && m.wayStamp == stamp, "\(answer)")
        }
    }

    @Test func aCardWhoseWayIsGoneAsksTheCatalogAgain() async throws {
        let server = FakeServer()
        let m = try await withCards(server)
        server.error("POST \(Self.base)/step", status: 404, message: "Gone")
        m.openCard(try card(m, "c-idle"), addon: "alpha")
        let picker = try #require(m.wayPicker)
        await picker.start()
        #expect(picker.isGone && picker.failure == "Gone")
        #expect(await eventually { server.requests.filter { $0.path == "/api/addons/web" }.count == 2 })
    }

    @Test func nothingOpensWhileTheServerIsUnreachable() async throws {
        let server = FakeServer()
        let m = try await withCards(server)
        m.isOffline = true
        m.openCard(try card(m, "c-idle"), addon: "alpha")
        #expect(m.wayPicker == nil)
    }

    // MARK: the state

    @Test func theStateIsAskedEveryFiveSecondsUntilTheItemIsReady() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        states(server, [Self.busy, Self.busy, Self.ready])
        let slept = Mutex<[Duration]>([])
        m.search.cards.sleep = { d in slept.withLock { $0.append(d) } }
        let found = sections([Self.busyCard])
        m.search.cards.seed(found)
        await m.search.cards.watch(api: m.api, sections: found)
        #expect(stateRequests(server).count == 3 && stateRequests(server).allSatisfy { $0.value("ref") == "c-busy" })
        #expect(slept.withLock { $0 } == [.seconds(5), .seconds(5)])
        #expect(m.search.cards.look(addon: "alpha", card: Self.busyCard) == .open(itemId: 43))
    }

    @Test func eachCardIsAskedOnceARound() async throws {
        let server = FakeServer()
        let m = try await withCards(server)
        states(server, [Self.none])
        await m.search.cards.watch(api: m.api, sections: m.search.waySections)
        #expect(stateRequests(server).compactMap { $0.value("ref") }.sorted() == ["c-busy", "c-error", "c-have", "c-idle"])
    }

    @Test func afterARunTheStateIsAskedAFewMoreTimes() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        states(server, [Self.none])
        m.search.cards.sleep = { _ in }
        let found = sections([SearchCard(ref: "c-idle", way: "fetch", label: "Download", title: "Clip")])
        await m.search.cards.watch(api: m.api, sections: found, settle: 3)
        #expect(stateRequests(server).count == 4)
        await m.search.cards.watch(api: m.api, sections: found)
        #expect(stateRequests(server).count == 5)
        // no cards, no question
        await m.search.cards.watch(api: m.api, sections: [], settle: 3)
        #expect(stateRequests(server).count == 5)
    }

    @Test func aFailedQuestionKeepsTheLastState() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        states(server, [Self.busy, nil, nil, Self.ready])
        let model = m.search.cards
        let looks = Mutex<[CardLook]>([])
        model.sleep = { [weak model] _ in
            let look = await model?.look(addon: "alpha", card: Self.busyCard)
            if let look { looks.withLock { $0.append(look) } }
        }
        let found = sections([Self.busyCard])
        model.seed(found)
        await model.watch(api: m.api, sections: found)
        let seventy = CardLook.progress(fraction: 0.7, text: "Downloading 70%", cancellable: true)
        #expect(looks.withLock { $0 } == [seventy, seventy, seventy])
        #expect(model.look(addon: "alpha", card: Self.busyCard) == .open(itemId: 43))
    }

    @Test func lookingAgainAfterReturningShowsTheEnd() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        states(server, [Self.busy])
        let model = m.search.cards
        let found = sections([Self.busyCard])
        model.seed(found)
        // the screen is open: the watch waits for the next round when the screen goes away
        model.sleep = { _ in try? await Task.sleep(for: .seconds(60)) }
        let watch = Task { await model.watch(api: m.api, sections: found) }
        #expect(await eventually { model.states.values.first == Self.busyState })
        watch.cancel()
        await watch.value
        #expect(stateRequests(server).count == 1)
        states(server, [Self.ready])
        await model.watch(api: m.api, sections: found)
        #expect(model.look(addon: "alpha", card: Self.busyCard) == .open(itemId: 43))
    }

    // MARK: cancel

    @Test func cancelAsksTheAddonAndLooksAgain() async throws {
        let server = FakeServer()
        let m = try await withCards(server)
        server.route("POST \(Self.base)/cancel", body: Data(#"{"done":"Cancelled"}"#.utf8))
        let stamp = m.wayStamp
        m.cancelCard(try card(m, "c-busy"), addon: "alpha")
        #expect(await eventually { m.wayStamp == stamp + 1 })
        #expect(try body(server, "cancel") == ["way": "fetch", "ref": "c-busy"])
        #expect(m.wayNotice?.text == "Cancelled" && m.wayNotice?.isError == false)
        server.error("POST \(Self.base)/cancel", status: 409, message: "Too late")
        m.cancelCard(try card(m, "c-busy"), addon: "alpha")
        #expect(await eventually { m.wayStamp == stamp + 2 })
        #expect(m.wayNotice?.text == "Too late" && m.wayNotice?.isError == true)
    }
}
