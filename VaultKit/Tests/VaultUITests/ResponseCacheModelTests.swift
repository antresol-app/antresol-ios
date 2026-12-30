import Foundation
import Testing
import VaultCore
@testable import VaultUI

/// The kept answers (`ResponseCache`) as the app uses them: Главная from the last answer at once, then the
/// server's; a launch without the server; per-profile partitions; writes, sign-out and «Очистить кэш».
@MainActor
@Suite struct ResponseCacheModelTests {
    private let defaults = UserDefaults(suiteName: UUID().uuidString)!
    private let tokens = MemoryTokenStore()
    private let support = FileManager.default.temporaryDirectory.appending(path: "vault-tests-\(UUID().uuidString)")
    private let cache = ResponseCache(directory: FileManager.default.temporaryDirectory.appending(path: "vault-answers-\(UUID().uuidString)"))

    private func model() -> AppModel {
        let m = AppModel(defaults: defaults, tokens: tokens, session: FakeServer.session(), plainSession: FakeServer.session(),
                         supportDirectory: support, responseCache: cache)
        m.pathWatch = { _ in {} }
        return m
    }

    private func signedIn(_ server: FakeServer) async throws -> AppModel {
        let m = model()
        await m.connect(address: server.base)
        let admin = try #require(try APIClient.decoder.decode([ProfileSummary].self, from: FakeServer.capture("profiles")).first { $0.hasPassword })
        await m.signIn(admin, password: "fixture-admin", deviceName: "iPhone")
        #expect(m.phase == .main)
        return m
    }

    nonisolated private static func home(_ title: String) -> Data {
        Data(#"{"hero":[],"shelves":[{"id":"continue","title":"Продолжить","cards":[{"id":1,"kind":"movie","title":"\#(title)"}]}]}"#.utf8)
    }

    private func title(_ m: AppModel) -> String? { m.home?.shelves.first?.cards.first?.title }

    private func partition(_ m: AppModel) throws -> String { ResponseCache.partition(for: try #require(m.account)) }

    // Stale-while-revalidate: the next launch shows the kept Главная at once, then the server's replaces it.
    @Test func homeShowsTheKeptAnswerThenTheServers() async throws {
        let server = FakeServer()
        server.route("GET /api/home", body: Self.home("Old"))
        let first = try await signedIn(server)
        await first.loadHome()
        #expect(title(first) == "Old")

        server.route("GET /api/home", body: Self.home("New"))
        server.respond { seen in seen.path == "/api/home" ? ((200, [:], Self.home("New")), 0.5) : nil }
        let next = model()
        await next.launch()
        #expect(next.phase == .main)
        let load = Task { await next.loadHome() }
        #expect(await eventually { title(next) != nil })
        #expect(title(next) == "Old")
        await load.value
        #expect(title(next) == "New" && next.homeError == nil)
        // the fresh answer is kept for the launch after
        #expect(try await next.api?.cachedReads()?.home(online: true).shelves.first?.cards.first?.title == "New")
    }

    // Away from home the kept session opens before the address is known: Главная waits for it and never goes to
    // the home address, where it would hang until its timeout.
    @Test func launchAwayAsksHomeAtTheAddressThatAnswers() async throws {
        let home = FakeServer(), away = FakeServer()
        let first = try await signedIn(home)
        _ = try await first.api?.me() // the session is kept
        var stored = try #require(first.account)
        stored.addresses.append(try #require(URL(string: away.base)))
        AccountStore(defaults: defaults).save(stored)
        let before = home.requests.count
        home.respond { _ in ((200, [:], Data()), 60) } // unreachable from here: silence
        away.route("GET /api/home", body: Self.home("Away"))

        let next = model()
        let launch = Task { await next.launch() }
        #expect(await eventually { next.phase == .main })
        #expect(next.sessionFromCache) // the screens are up while the address is still being chosen
        let started = ContinuousClock.now
        await next.loadHome()
        #expect(title(next) == "Away" && next.homeError == nil)
        #expect(ContinuousClock.now - started < .seconds(5))
        await launch.value
        #expect(Set(home.requests.dropFirst(before).map(\.path)) == ["/api/health"])
        #expect(!next.isOffline)
    }

    // Without the server the kept session opens: Главная from the kept answer, «Нет связи», no error screen.
    @Test func offlineLaunchOpensTheKeptScreens() async throws {
        let server = FakeServer()
        server.route("GET /api/home", body: Self.home("Kept"))
        let first = try await signedIn(server)
        await first.loadHome()
        // a sign-in answers with the user, not `/api/me`: the session is kept from its first launch (or check) on
        _ = try await first.api?.me()

        server.offline.withLock { $0 = true }
        let next = model()
        await next.launch()
        #expect(next.phase == .main && next.isOffline && next.me != nil)
        await next.loadHome()
        #expect(title(next) == "Kept")

        // back online: the server's session and Главная replace the kept ones
        server.offline.withLock { $0 = false }
        server.route("GET /api/home", body: Self.home("Fresh"))
        await next.refreshAddress()
        #expect(next.phase == .main && !next.isOffline && !next.sessionFromCache)
        #expect(title(next) == "Fresh")
    }

    // Nothing kept (another device, a cleared cache): an offline launch is the offline home as before.
    @Test func offlineLaunchWithoutKeptAnswersIsTheOfflineHome() async throws {
        let server = FakeServer()
        _ = try await signedIn(server)
        await cache.removeAll()
        server.offline.withLock { $0 = true }
        let next = model()
        await next.launch()
        #expect(next.phase == .offline)
    }

    // One profile's answers never reach another: the kid signs in over the admin, whose partition goes.
    @Test func profilesHaveTheirOwnAnswers() async throws {
        let server = FakeServer()
        server.route("GET /api/home", body: Self.home("Admin's"))
        let m = try await signedIn(server)
        await m.loadHome()
        let admin = try partition(m)
        #expect(await cache.count(in: admin) > 0)

        server.routeKidSignIn()
        server.route("GET /api/me", body: FakeServer.capture("me-kid"))
        await m.switchProfile()
        let kid = try #require(m.profiles.first { !$0.hasPassword })
        await m.signIn(kid, password: nil, deviceName: "iPhone")
        #expect(m.phase == .main && m.home == nil)
        #expect(try partition(m) != admin)
        await #expect(throws: ResponseCacheMiss.self) { _ = try await m.api!.cachedReads()!.home(online: true) }
        #expect(await eventually { await cache.count(in: admin) == 0 })
    }

    // A write that changes what Главная shows («Хочу посмотреть», «Просмотрено», progress) forgets the kept Главная:
    // the next first paint never shows what was just changed on this device. Another title's page stays (a progress
    // write every 10 s no longer empties the cache).
    @Test func writesForgetWhatTheyChange() async throws {
        let server = FakeServer()
        server.route("GET /api/home", body: Self.home("Before"))
        server.route("GET /api/items/7", body: Data(#"{"id":7,"kind":"movie","title":"Other"}"#.utf8))
        server.route("POST /api/watchlist/1", status: 204, body: Data())
        server.route("PUT /api/progress/1", status: 204, body: Data())
        let m = try await signedIn(server)
        await m.loadHome()
        let api = try #require(m.api)
        _ = try await api.item(id: 7)
        let reads = try #require(api.cachedReads())
        #expect(await keptHome(reads))
        try await api.setWatchlist(id: 1, on: true)
        #expect(!(await keptHome(reads)))
        #expect((try? await reads.item(id: 7))?.title == "Other")
        await m.loadHome(quiet: true)
        #expect(await keptHome(reads))
        try await api.saveProgress(itemId: 1, .position(positionMs: 1000, durationMs: 2000, updatedAt: Date()))
        #expect(!(await keptHome(reads)))
        #expect((try? await reads.item(id: 7))?.title == "Other")
    }

    /// Главная is kept, the library's or the online one (`loadHome` asks for the latter when addons answer).
    private func keptHome(_ reads: APIClient) async -> Bool {
        if (try? await reads.home()) != nil { return true }
        return (try? await reads.home(online: true)) != nil
    }

    // The session ends (`/api/me` says 401): its kept answers go with it.
    @Test func signOutWipesTheProfilesAnswers() async throws {
        let server = FakeServer()
        server.route("GET /api/home", body: Self.home("Mine"))
        let m = try await signedIn(server)
        await m.loadHome()
        let p = try partition(m)
        server.error("GET /api/me", status: 401, message: "expired")
        m.checkSession()
        #expect(await eventually { m.phase == .profiles })
        #expect(await eventually { await cache.count(in: p) == 0 })
    }

    // «Очистить кэш»: the size counts the kept answers and drops to nothing; downloads are not touched.
    @Test func clearCacheFromSettings() async throws {
        let server = FakeServer()
        server.route("GET /api/home", body: Self.home("Mine"))
        let m = try await signedIn(server)
        await m.loadHome()
        #expect(await m.cacheBytes() > 0)
        await m.clearCache()
        #expect(await m.cacheBytes() == 0)
        await #expect(throws: ResponseCacheMiss.self) { _ = try await m.api!.cachedReads()!.home(online: true) }
        // what is on screen stays
        #expect(title(m) == "Mine")
    }
}
