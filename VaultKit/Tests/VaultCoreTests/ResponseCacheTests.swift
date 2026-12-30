import Foundation
import Synchronization
import Testing
@testable import VaultCore

@Suite struct ResponseCacheTests {
    private let dir = FileManager.default.temporaryDirectory.appending(path: "vault-answers-\(UUID().uuidString)")

    private func cache(_ limits: ResponseCache.Limits = .standard) -> ResponseCache {
        ResponseCache(directory: dir, limits: limits)
    }

    private func put(_ c: ResponseCache, _ key: String, _ text: String, in p: String = "p") async {
        await c.write(Data(text.utf8), for: key, in: p, stamp: await c.stamp(p))
    }

    // A kept answer reads back; another key, another partition and a fresh process (a new cache on the same folder) see what they should.
    @Test func hitMissAndPersistence() async throws {
        let c = cache()
        #expect(await c.read("/api/home?#ru", in: "p") == nil)
        await put(c, "/api/home?#ru", "home")
        #expect(await c.read("/api/home?#ru", in: "p") == Data("home".utf8))
        #expect(await c.read("/api/home?#en", in: "p") == nil)
        #expect(await c.read("/api/home?#ru", in: "other") == nil)
        let reopened = cache()
        #expect(await reopened.read("/api/home?#ru", in: "p") == Data("home".utf8))
        #expect(await reopened.totalBytes() == 4)
        try? FileManager.default.removeItem(at: dir)
    }

    // Over its byte bound the least recently used answer goes first: a read keeps an answer.
    @Test func lruEvictionKeepsTheSizeBound() async throws {
        let c = cache(.init(maxBytes: 30, maxEntries: 100, maxEntryBytes: 30))
        await put(c, "a", String(repeating: "a", count: 10))
        await put(c, "b", String(repeating: "b", count: 10))
        await put(c, "c", String(repeating: "c", count: 10))
        _ = await c.read("a", in: "p")
        await put(c, "d", String(repeating: "d", count: 10))
        #expect(await c.read("b", in: "p") == nil)
        for key in ["a", "c", "d"] { #expect(await c.read(key, in: "p") != nil) }
        #expect(await c.totalBytes() <= 30)
        // too large for one entry: not kept
        await put(c, "huge", String(repeating: "h", count: 31))
        #expect(await c.read("huge", in: "p") == nil)
        try? FileManager.default.removeItem(at: dir)
    }

    // The entry cap holds across partitions too.
    @Test func entryCap() async throws {
        let c = cache(.init(maxBytes: 1 << 20, maxEntries: 3, maxEntryBytes: 1 << 20))
        for i in 0..<5 { await put(c, "k\(i)", "v", in: i % 2 == 0 ? "p" : "q") }
        #expect(await c.count() == 3)
        #expect(await c.read("k0", in: "p") == nil)
        #expect(await c.read("k1", in: "q") == nil)
        #expect(await c.read("k4", in: "p") != nil)
        try? FileManager.default.removeItem(at: dir)
    }

    // An invalidation forgets one partition only, and an answer asked before it is not kept when it lands.
    @Test func invalidationAndStaleStamps() async throws {
        let c = cache()
        await put(c, "home", "mine", in: "p")
        await put(c, "home", "theirs", in: "q")
        let asked = await c.stamp("p")
        await c.invalidate("p")
        #expect(await c.read("home", in: "p") == nil)
        #expect(await c.read("home", in: "q") == Data("theirs".utf8))
        await c.write(Data("late".utf8), for: "home", in: "p", stamp: asked)
        #expect(await c.read("home", in: "p") == nil)
        let all = await c.stamp("q")
        await c.removeAll()
        await c.write(Data("late".utf8), for: "home", in: "q", stamp: all)
        #expect(await c.count() == 0)
        #expect(await c.totalBytes() == 0)
        try? FileManager.default.removeItem(at: dir)
    }

    // What is kept and what is not.
    @Test func cacheablePaths() {
        for path in ["/api/home", "/api/items", "/api/items/12", "/api/items/12/related", "/api/tracking/series/1399/episodes", "/api/me"] {
            #expect(ResponseCache.cacheable(path), "\(path)")
        }
        for path in ["/api/search", "/api/items/12/trailers", "/api/items/12/family", "/api/play/3", "/api/progress", "/api/auth/token",
                     "/api/device-copies", "/api/admin/users", "/api/items/x", "/api/music/home", "/api/hls/a/b"] {
            #expect(!ResponseCache.cacheable(path), "\(path)")
        }
    }

    // What each write forgets.
    @Test func writeChanges() {
        typealias C = ResponseCache.Change
        #expect(ResponseCache.change(method: "PUT", path: "/api/hls/abc/seg.ts") == nil)
        #expect(ResponseCache.change(method: "POST", path: "/api/play/42") == nil)
        #expect(ResponseCache.change(method: "PUT", path: "/api/me/playback-prefs/auto-skip") == nil)
        #expect(ResponseCache.change(method: "PATCH", path: "/api/me/device") == nil)
        #expect(ResponseCache.change(method: "PUT", path: "/api/annotations/5/a") == nil)
        #expect(ResponseCache.change(method: "GET", path: "/api/home") == nil)
        #expect(ResponseCache.change(method: "PUT", path: "/api/progress/5") == C(home: true, items: [5]))
        #expect(ResponseCache.change(method: "POST", path: "/api/progress/5/adopt") == C(home: true, items: [5]))
        #expect(ResponseCache.change(method: "POST", path: "/api/progress/5/own") == C(home: true, items: [5]))
        #expect(ResponseCache.change(method: "POST", path: "/api/items/5/watched") == C(home: true, items: [5]))
        #expect(ResponseCache.change(method: "DELETE", path: "/api/watchlist/5") == C(home: true, items: [5]))
        #expect(ResponseCache.change(method: "PUT", path: "/api/items/5/track-prefs") == C(items: [5]))
        #expect(ResponseCache.change(method: "PUT", path: "/api/play/input/ab/progress") == C(home: true))
        #expect(ResponseCache.change(method: "PUT", path: "/api/addons/yt/x/app/progress") == C(home: true))
        #expect(ResponseCache.change(method: "PUT", path: "/api/me/ui-language") == C(me: true))
        #expect(ResponseCache.change(method: "POST", path: "/api/requests") == .all)
        #expect(ResponseCache.change(method: "PUT", path: "/api/progress/x") == .all)
    }

    private static func k(_ path: String) -> String { ResponseCache.key(path: path, query: [], language: "ru") }
    private static let seriesPage = #"{"id":10,"kind":"series","title":"S","seasons":[{"id":900,"number":1,"episodes":[{"id":11,"kind":"episode","title":"E1"},{"id":12,"kind":"episode","title":"E2"}]}]}"#
    private static let guide = #"{"itemId":10,"episodes":[{"season":1,"number":1,"watched":false,"library":[{"itemId":11,"fileId":3}]}]}"#

    /// One profile's answers: Главная, `/api/me`, a list (movie 1, series 10), a movie's page and «Похожие» (5), a
    /// series page (10, episodes 11 and 12) and its guide (TMDB 777).
    private func fill(_ c: ResponseCache) async {
        await put(c, Self.k("/api/home"), #"{"hero":[],"shelves":[]}"#)
        await put(c, Self.k("/api/me"), #"{"id":1,"name":"A"}"#)
        await put(c, ResponseCache.key(path: "/api/items", query: [.init(name: "kind", value: "movie")], language: "ru"),
                  #"{"items":[{"id":1,"kind":"movie"},{"id":10,"kind":"series"}],"total":2}"#)
        await put(c, Self.k("/api/items/5"), #"{"id":5,"kind":"movie","title":"M"}"#)
        await put(c, Self.k("/api/items/5/related"), #"{"rows":[{"cards":[{"id":6,"kind":"movie"}]}]}"#)
        await put(c, Self.k("/api/items/10"), Self.seriesPage)
        await put(c, Self.k("/api/tracking/series/777/episodes"), Self.guide)
    }

    private func kept(_ c: ResponseCache) async -> Set<String> {
        var out: Set<String> = []
        for (name, path) in [("home", "/api/home"), ("me", "/api/me"), ("movie", "/api/items/5"), ("related", "/api/items/5/related"),
                             ("series", "/api/items/10"), ("guide", "/api/tracking/series/777/episodes")] {
            if await c.read(Self.k(path), in: "p") != nil { out.insert(name) }
        }
        if await c.read(ResponseCache.key(path: "/api/items", query: [.init(name: "kind", value: "movie")], language: "ru"), in: "p") != nil {
            out.insert("list")
        }
        return out
    }

    // A place in an episode forgets Главная, its series' page and guide and the list with the series' card; the movie's
    // page, «Похожие» and `/api/me` stay. The same after a relaunch (what each answer shows is kept with its file).
    @Test func targetedInvalidation() async throws {
        let c = cache()
        await fill(c)
        await c.invalidate(ResponseCache.change(method: "PUT", path: "/api/progress/11")!, in: "p")
        #expect(await kept(c) == ["me", "movie", "related"])

        await fill(c)
        let reopened = cache()
        await reopened.invalidate(ResponseCache.change(method: "POST", path: "/api/items/12/watched")!, in: "p")
        #expect(await kept(reopened) == ["me", "movie", "related"])

        // a mark on the movie: Главная and its own page and «Похожие»; the series and the list stay
        await fill(reopened)
        await reopened.invalidate(ResponseCache.change(method: "POST", path: "/api/items/5/watched")!, in: "p")
        #expect(await kept(reopened) == ["me", "series", "guide", "list"])

        // a movie in the list: the list goes, Главная too
        await fill(reopened)
        await reopened.invalidate(ResponseCache.change(method: "PUT", path: "/api/progress/1")!, in: "p")
        #expect(await kept(reopened) == ["me", "movie", "related", "series", "guide"])

        // an addon's place: Главная only; the language: `/api/me` only
        await fill(reopened)
        await reopened.invalidate(.init(home: true), in: "p")
        await reopened.invalidate(.init(me: true), in: "p")
        #expect(await kept(reopened) == ["movie", "related", "series", "guide", "list"])
        try? FileManager.default.removeItem(at: dir)
    }

    // An answer asked before an invalidation is kept when it lands only if that invalidation does not cover it.
    @Test func staleStampsAreTargeted() async throws {
        let c = cache()
        let asked = await c.stamp("p")
        await c.invalidate(ResponseCache.change(method: "PUT", path: "/api/progress/11")!, in: "p")
        await c.write(Data(#"{"id":5,"kind":"movie"}"#.utf8), for: Self.k("/api/items/5"), in: "p", stamp: asked)
        await c.write(Data(Self.seriesPage.utf8), for: Self.k("/api/items/10"), in: "p", stamp: asked)
        await c.write(Data(#"{"hero":[],"shelves":[]}"#.utf8), for: Self.k("/api/home"), in: "p", stamp: asked)
        await c.write(Data(#"{"id":1}"#.utf8), for: Self.k("/api/me"), in: "p", stamp: asked)
        #expect(await c.read(Self.k("/api/items/5"), in: "p") != nil)
        #expect(await c.read(Self.k("/api/items/10"), in: "p") == nil)
        #expect(await c.read(Self.k("/api/home"), in: "p") == nil)
        #expect(await c.read(Self.k("/api/me"), in: "p") != nil)
        try? FileManager.default.removeItem(at: dir)
    }

    // Through the client: a GET is kept for this profile only, a cache-only client answers from it without the network
    // (a miss throws), and a write that changes what screens show forgets the partition.
    @Test func clientKeepsReadsAndForgetsOnWrites() async throws {
        let c = cache()
        let homeBody = Mutex(#"{"hero":[],"shelves":[{"id":"continue","title":"Продолжить","cards":[{"id":1,"kind":"movie","title":"A"}]}]}"#)
        let host = Stub.host()
        let base = URL(string: "http://\(host):8420")!
        let stub = Stub { req in
            switch (req.method, req.path) {
            case ("GET", "/api/home"): .respond(.json(homeBody.withLock { $0 }))
            case ("GET", "/api/search"): .respond(.json(#"{"items":[]}"#))
            case ("PUT", _): .fail(URLError(.notConnectedToInternet))
            case ("POST", _): .respond(.init(status: 204))
            default: .respond(.json("{}", status: 404))
            }
        }
        Stub.register(stub, host: host)
        let resolver = AddressResolver(addresses: [base], probe: { _ in nil })
        let account = ServerAccount(serverId: "s", addresses: [base], userId: 1, userName: "A", avatar: "")
        let kid = ServerAccount(serverId: "s", addresses: [base], userId: 2, userName: "K", avatar: "")
        let api = APIClient(resolver: resolver, token: "tok", session: Stub.session(), plainSession: Stub.session(),
                            answers: (c, ResponseCache.partition(for: account)))
        let kidAPI = APIClient(resolver: resolver, token: "tok2", session: Stub.session(), plainSession: Stub.session(),
                               answers: (c, ResponseCache.partition(for: kid)))
        let reads = try #require(api.cachedReads())
        await #expect(throws: ResponseCacheMiss.self) { _ = try await reads.home() }
        #expect(try await api.home().shelves.first?.cards.first?.title == "A")
        #expect(try await reads.home().shelves.first?.cards.first?.title == "A")
        // another profile never reads it
        await #expect(throws: ResponseCacheMiss.self) { _ = try await kidAPI.cachedReads()!.home() }
        // search is never kept
        _ = try await api.search("x")
        await #expect(throws: ResponseCacheMiss.self) { _ = try await reads.search("x") }
        let before = stub.requests.count
        _ = try await reads.home()
        #expect(stub.requests.count == before)
        // a play session leaves it
        _ = try? await api.sendNoContent("POST", "/api/play/3", body: nil as EmptyBody?)
        #expect(try await reads.home().shelves.first?.cards.first?.title == "A")
        // «Просмотрено» changes «Продолжить»: the kept Главная goes
        try await api.setWatched(id: 1, watched: true)
        await #expect(throws: ResponseCacheMiss.self) { _ = try await reads.home() }
        // a write that found no server forgets nothing
        _ = try await api.home()
        _ = try? await api.saveProgress(itemId: 1, .position(positionMs: 1, durationMs: 2, updatedAt: Date()))
        #expect(try await reads.home().shelves.first?.cards.first?.title == "A")
        // a client without a token keeps nothing
        let signedOut = APIClient(resolver: resolver, token: nil, session: Stub.session(), answers: (c, "x"))
        #expect(signedOut.cachedReads() == nil)
        // sign-out
        homeBody.withLock { $0 = #"{"hero":[],"shelves":[]}"# }
        _ = try await api.home()
        #expect(await c.count(in: ResponseCache.partition(for: account)) == 1)
        await api.removeCachedResponses().value
        #expect(await c.count(in: ResponseCache.partition(for: account)) == 0)
        try? FileManager.default.removeItem(at: dir)
    }
}
