import Foundation
import Synchronization
import Testing
import SwiftUI
import VaultCore
@testable import VaultUI

/// A kid's «Попросить»: the request store, the search section and the menu.
@MainActor
@Suite struct KidRequestsModelTests {
    private func api(_ server: FakeServer) -> APIClient {
        APIClient(resolver: AddressResolver(addresses: [URL(string: server.base)!], probe: { _ in nil }), token: "tok",
                  session: FakeServer.session(), plainSession: FakeServer.session())
    }

    private func request(_ id: Int64, _ kind: String = "movie", key: String = "tmdb:1", status: KidRequest.Status = .pending) -> KidRequest {
        KidRequest(id: id, key: key, kind: kind, tmdbId: 1, title: "T\(id)", status: status)
    }

    // MARK: the store

    @Test func askingPutsTheAnswerInAtOnce() async throws {
        let server = FakeServer()
        server.route("POST /api/requests", body: Data(#"{"id":9,"key":"tmdb:603","kind":"movie","tmdbId":603,"title":"Матрица","status":"pending"}"#.utf8))
        let store = KidRequestsModel()
        let state = RequestState(key: "tmdb:603")
        #expect(store.request(kind: "movie", state: state) == nil)
        let outcome = await store.ask(KidRequestAsk(kind: "movie", tmdbId: 603, title: "Матрица"), slot: "movie|tmdb:603", api: api(server))
        guard case .asked(let made) = outcome else {
            Issue.record("asked, got \(outcome)")
            return
        }
        #expect(made.id == 9)
        #expect(store.request(kind: "movie", state: state)?.id == 9)
        #expect(store.asking.isEmpty && store.failed.isEmpty)
        // what the page came with shows until the store knows better
        let page = RequestState(key: "tmdb:1", request: request(1))
        #expect(store.request(kind: "movie", state: page)?.id == 1)
        #expect(store.request(kind: "movie", state: nil) == nil)
    }

    @Test func aTitleAboveTheLimitIsBlockedWithTheServersWords() async {
        let server = FakeServer()
        server.error("POST /api/requests", status: 403, message: "Это 16+, а в твоём профиле можно до 12+")
        let store = KidRequestsModel()
        let outcome = await store.ask(KidRequestAsk(kind: "movie", tmdbId: 5, title: "X"), slot: "movie|tmdb:5", api: api(server))
        #expect(outcome == .blocked("Это 16+, а в твоём профиле можно до 12+"))
        #expect(store.blocked["movie|tmdb:5"] == "Это 16+, а в твоём профиле можно до 12+")
        #expect(store.mine.isEmpty)
    }

    @Test func aFailedAskCanBeTriedAgain() async {
        let server = FakeServer()
        server.error("POST /api/requests", status: 429, message: "Подожди пару секунд и попроси ещё раз")
        let store = KidRequestsModel()
        let outcome = await store.ask(KidRequestAsk(kind: "movie", tmdbId: 5, title: "X"), slot: "movie|tmdb:5", api: api(server))
        #expect(outcome == .failed("Подожди пару секунд и попроси ещё раз"))
        #expect(store.failed == ["movie|tmdb:5"] && store.blocked.isEmpty)
        server.route("POST /api/requests", body: Data(#"{"id":1,"key":"tmdb:5","kind":"movie","title":"X","status":"pending"}"#.utf8))
        _ = await store.ask(KidRequestAsk(kind: "movie", tmdbId: 5, title: "X"), slot: "movie|tmdb:5", api: api(server))
        #expect(store.failed.isEmpty && store.mine.count == 1)
    }

    @Test func loadReadsOnceAndRefreshReplaces() async {
        let server = FakeServer()
        server.route("GET /api/requests/mine", body: Data(#"[{"id":1,"key":"tmdb:1","kind":"movie","title":"A","status":"pending","createdAt":"2026-11-24T10:00:00Z"},{"id":2,"key":"ext:b","kind":"music","title":"B","status":"pending","createdAt":"2026-11-25T10:00:00Z"}]"#.utf8))
        let store = KidRequestsModel()
        let client = api(server)
        await store.load(api: client)
        await store.load(api: client)
        #expect(server.requests.filter { $0.path == "/api/requests/mine" }.count == 1)
        // newest first
        #expect(store.list.map(\.id) == [2, 1])
        server.route("GET /api/requests/mine", body: Data(#"[{"id":1,"key":"tmdb:1","kind":"movie","title":"A","status":"approved","createdAt":"2026-11-24T10:00:00Z"}]"#.utf8))
        await store.refresh(api: client)
        #expect(store.list.map(\.status) == [.approved])
        // a failed read keeps what is shown
        server.error("GET /api/requests/mine", status: 500, message: "x")
        await store.refresh(api: client)
        #expect(store.list.count == 1)
        store.reset()
        #expect(store.list.isEmpty && !store.loaded)
    }

    // MARK: the search section

    @Test func scopesAskForTheirKinds() {
        #expect(SearchModel.askKinds(for: .all) == [.video])
        #expect(SearchModel.askKinds(for: .movies) == [.video] && SearchModel.askKinds(for: .series) == [.video])
        #expect(SearchModel.askKinds(for: .music) == [.music])
        #expect(SearchModel.askKinds(for: .books) == [.book, .audiobook, .comic])
    }

    private func waitForAsks(_ search: SearchModel, scope: SearchScope) async {
        await eventually { !search.askSection(scope).loading }
    }

    @Test func aKidsSearchAsksTheServerAndNarrowsByScope() async {
        let server = FakeServer()
        let seen = Mutex<[String]>([])
        let search = SearchModel()
        search.asking = { true }
        search.askSearch = { _, q, kind in
            seen.withLock { $0.append("\(kind.rawValue):\(q)") }
            return kind == .video ? [KidCandidate(kind: "movie", tmdbId: 1, title: "F", kidRequest: RequestState(key: "tmdb:1")),
                                     KidCandidate(kind: "series", tmdbId: 2, title: "S", kidRequest: RequestState(key: "tmdb:2"))] : []
        }
        let client = api(server)
        search.startAsks("дюна", api: client)
        #expect(search.askSection(.all).loading)
        await waitForAsks(search, scope: .all)
        #expect(search.askSection(.all).items.map(\.title) == ["F", "S"])
        #expect(search.askSection(.movies).items.map(\.title) == ["F"])
        #expect(search.askSection(.series).items.map(\.title) == ["S"])
        #expect(seen.withLock { $0 } == ["video:дюна"])
        // music was not asked yet: the scope switch asks it, and only it
        search.scope = .music
        search.scopeChanged(api: client)
        await waitForAsks(search, scope: .music)
        #expect(seen.withLock { $0 } == ["video:дюна", "music:дюна"])
        #expect(!search.askSection(.music).visible)
        // back: nothing asked twice
        search.scope = .all
        search.scopeChanged(api: client)
        #expect(seen.withLock { $0.count } == 2 && search.askSection(.all).items.count == 2)
        // a new query starts over; clearing it empties the section
        search.startAsks("матрица", api: client)
        await waitForAsks(search, scope: .all)
        #expect(seen.withLock { $0.last } == "video:матрица")
    }

    @Test func booksAskThreeKindsAndShowTheirMix() async {
        let search = SearchModel()
        search.asking = { true }
        search.scope = .books
        search.askSearch = { _, _, kind in
            kind == .book ? [KidCandidate(kind: "book", extId: "b", title: "Book")] : kind == .comic ? [KidCandidate(kind: "comic", extId: "c", title: "Manga")] : []
        }
        search.startAsks("x", api: api(FakeServer()))
        await waitForAsks(search, scope: .books)
        #expect(search.askSection(.books).items.map(\.title) == ["Book", "Manga"])
    }

    @Test func aProfileThatDoesNotAskGetsNothing() async {
        let called = Mutex(false)
        let search = SearchModel()
        search.asking = { false }
        search.askSearch = { _, _, _ in called.withLock { $0 = true }; return [] }
        search.startAsks("x", api: api(FakeServer()))
        try? await Task.sleep(for: .milliseconds(50))
        #expect(!called.withLock { $0 } && !search.askSection(.all).visible)
    }

    @Test func closedRequestsStayQuietAndFailuresSayso() async {
        let search = SearchModel()
        search.asking = { true }
        search.askSearch = { _, _, kind in
            if kind == .video { throw APIError.forbidden("Запросы здесь не принимаются", remotePasswordless: false) }
            throw APIError.server(status: 503, message: nil)
        }
        let client = api(FakeServer())
        search.startAsks("x", api: client)
        await waitForAsks(search, scope: .all)
        #expect(!search.askSection(.all).visible)
        search.scope = .music
        search.scopeChanged(api: client)
        await waitForAsks(search, scope: .music)
        let section = search.askSection(.music)
        #expect(section.failed && section.items.isEmpty && section.visible)
    }

    // MARK: the menu and the events

    @Test func theMenuHasMyRequestsForAKidWhoMayAsk() {
        let kid = User(id: 2, name: "K", avatar: "", hasPassword: false, isAdmin: false, isKid: true, maxRating: nil)
        let adult = User(id: 1, name: "A", avatar: "", hasPassword: true, isAdmin: true, isKid: false, maxRating: nil)
        #expect(ProfileMenu.items(for: kid, canRequest: true) == [.downloads, .requests, .settings, .pairTV, .switchProfile])
        #expect(ProfileMenu.items(for: kid, canRequest: false) == [.downloads, .settings, .pairTV, .switchProfile])
        #expect(ProfileMenu.items(for: adult, canRequest: true) == [.downloads, .settings, .pairTV, .switchProfile])
    }

    /// A kid who may ask signs in; the server's events keep the list current.
    @Test func aKidsEventsRefreshTheirRequests() async throws {
        let server = FakeServer()
        let user = #"{"id":2,"name":"Ребёнок","avatar":"grad-2","hasPassword":false,"isAdmin":false,"isKid":true,"maxRating":"12+","remote":false,"canRequest":true}"#
        server.route("POST /api/auth/token", body: Data(#"{"token":"kid-tok","user":\#(user)}"#.utf8))
        server.route("GET /api/me", body: Data(user.utf8))
        server.route("GET /api/requests/mine", body: Data(#"[{"id":1,"key":"tmdb:1","kind":"movie","title":"A","status":"pending"}]"#.utf8))
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let m = AppModel(defaults: defaults, tokens: MemoryTokenStore(), session: FakeServer.session(), plainSession: FakeServer.session(),
                         supportDirectory: FileManager.default.temporaryDirectory.appending(path: "vault-tests-\(UUID().uuidString)"))
        m.pathWatch = { _ in {} }
        await m.connect(address: server.base)
        let kid = try #require(m.profiles.first { !$0.hasPassword })
        await m.signIn(kid, password: nil, deviceName: "iPhone")
        #expect(m.phase == .main && m.canRequest)
        // before anything asked for the list, an event reads nothing
        m.receive(ServerEvent(type: "request.changed", data: Data()))
        #expect(!server.requests.contains { $0.path == "/api/requests/mine" })
        await m.requests.load(api: m.api)
        #expect(m.requests.list.map(\.status) == [.pending])
        server.route("GET /api/requests/mine", body: Data(#"[{"id":1,"key":"tmdb:1","kind":"movie","title":"A","status":"approved"}]"#.utf8))
        m.receive(ServerEvent(type: "request.changed", data: Data()))
        await eventually { m.requests.list.first?.status == .approved }
        #expect(m.requests.list.map(\.status) == [.approved])
        // another profile signs in: nothing of the kid's stays
        await m.switchProfile()
        server.route("POST /api/auth/token", body: FakeServer.capture("auth-token"))
        let admin = try #require(m.profiles.first { $0.hasPassword })
        await m.signIn(admin, password: "fixture-admin", deviceName: "iPhone")
        #expect(m.phase == .main && m.requests.list.isEmpty && !m.requests.loaded && !m.canRequest)
        m.stopEvents()
    }

    @Test func requestStatusWordsAreTheWebs() {
        #expect(RequestStatusLine.text(.pending) == L10n.requestPending)
        #expect(Set([KidRequest.Status.pending, .approved, .declined, .inLibrary].map(RequestStatusLine.text)).count == 4)
        #expect(Set([KidRequest.Status.pending, .approved, .declined, .inLibrary].map(RequestStatusLine.symbol)).count == 3)
        #expect(RequestRow<EmptyControl>.kindLabel("music") == L10n.kindAlbum && RequestRow<EmptyControl>.kindLabel("comic") == L10n.kindManga)
    }
}

private struct EmptyControl: View {
    var body: some View { EmptyView() }
}
