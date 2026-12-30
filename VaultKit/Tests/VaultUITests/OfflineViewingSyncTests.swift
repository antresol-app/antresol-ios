import Foundation
import Synchronization
import Testing
import VaultCore
@testable import VaultUI

/// The whole way of a video watched from a saved copy without the server:
/// the player queues each position under the item's own id with the time it
/// was made, and once the server answers again (the app returning to the
/// foreground, the network path coming back, a relaunch, the profile left)
/// the queue goes out with that time, so the server's only-newer-wins rule
/// orders the viewing where it happened (the server side:
/// `TestOfflineViewingReplayedLater`).
@MainActor
@Suite(.serialized, .mediaCenter) struct OfflineViewingSyncTests {
    private let defaults = UserDefaults(suiteName: UUID().uuidString)!
    private let tokens = MemoryTokenStore()
    private let support = FileManager.default.temporaryDirectory.appending(path: "vault-tests-\(UUID().uuidString)")
    private let saved = URL(fileURLWithPath: "/tmp/vault-local/movie-7.mp4")

    /// A model that takes the network path from `paths` (nothing: the machine's own is not used).
    private func model(paths: @escaping @Sendable (@escaping @Sendable (NetworkPath) -> Void) -> Void = { _ in }) -> AppModel {
        let m = AppModel(defaults: defaults, tokens: tokens, session: FakeServer.session(), plainSession: FakeServer.session(),
                         supportDirectory: support)
        m.pathWatch = { report in
            paths(report)
            return {}
        }
        return m
    }

    private func signedIn(_ server: FakeServer, _ m: AppModel? = nil) async throws -> AppModel {
        let m = m ?? model()
        await m.connect(address: server.base)
        let profiles = try APIClient.decoder.decode([ProfileSummary].self, from: FakeServer.capture("profiles"))
        let admin = try #require(profiles.first { $0.hasPassword })
        await m.signIn(admin, password: "fixture-admin", deviceName: "iPhone")
        #expect(m.phase == .main)
        server.route("GET /api/home", body: FakeServer.capture("home"))
        for id in [7, 8, 100] { server.route("PUT /api/progress/\(id)", status: 204, body: Data()) }
        return m
    }

    private func movie() -> ItemDetail {
        ItemDetail(card: Card(id: 7, kind: "movie", title: "Fixture Two", year: 2021),
                   files: [MediaFile(id: 9, name: "Fixture Two (2021).mkv", size: 1, durationMs: 7_200_000)])
    }

    /// An episode (id 8) of a series (id 100) saved on the device.
    private func episode() -> ItemDetail {
        var item = ItemDetail(card: Card(id: 8, kind: "episode", title: "Two"),
                              files: [MediaFile(id: 10, name: "s01e02.mkv", size: 1, durationMs: 1_300_000)])
        item.seriesId = 100
        return item
    }

    private func savedCopy(_ m: AppModel, _ engine: FakeEngine, id: Int64, durationMs: Int64) throws -> VideoPlayerController {
        m.makePlayerEngine = { engine }
        m.localMedia = OneLocalVideo(video: LocalVideo(parts: [saved], partDurationsMs: [durationMs]))
        return try #require(m.makeVideoController())
    }

    /// Plays the saved copy up to `seconds` and closes the player.
    private func watch(_ item: ItemDetail, to seconds: Double, on m: AppModel, fromStart: Bool = true) async throws {
        let engine = FakeEngine()
        let c = try savedCopy(m, engine, id: item.id, durationMs: item.files[0].durationMs ?? 0)
        await c.start(item: item, fileIndex: 0, fromStart: fromStart)
        await c.settle()
        engine.becomeReady()
        await c.settle()
        engine.currentTime = seconds
        c.tick()
        c.close()
        await c.closeTask?.value
    }

    private func puts(_ server: FakeServer, _ id: Int64) -> [FakeServer.Seen] {
        server.requests.filter { $0.method == "PUT" && $0.path == "/api/progress/\(id)" }
    }

    /// Waits for `done`; the flush of a probe runs in the background.
    private func until(_ done: () -> Bool) async throws {
        await eventually { done() }
    }

    /// The server is gone as far as the app knows: it asked and was refused.
    private func goOffline(_ m: AppModel, _ server: FakeServer) {
        server.offline.withLock { $0 = true }
        #expect(!m.consume(APIError.offline))
        #expect(m.isOffline)
    }

    // MARK: the player

    /// The player closes while the server has not answered the report before: the final position is in the
    /// queue (and its file) at once, not after that answer.
    @Test func theFinalPositionIsQueuedWhileTheServerHangs() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.respond { $0.method == "PUT" && $0.path == "/api/progress/7" ? ((204, [:], Data()), 30) : nil }
        let engine = FakeEngine()
        let c = try savedCopy(m, engine, id: 7, durationMs: 7_200_000)
        await c.start(item: movie(), fileIndex: 0, fromStart: true)
        await c.settle()
        engine.becomeReady()
        await c.settle()
        engine.currentTime = 600
        c.tick()
        c.togglePlay()
        try await until { puts(server, 7).count == 1 }
        #expect(puts(server, 7).count == 1)
        engine.currentTime = 700
        c.close()
        var queued: Int64?
        await eventually {
            queued = await c.deps.progress.pending().first { $0.itemId == 7 }?.positionMs
            return queued == 700_000
        }
        #expect(queued == 700_000)
    }

    /// A movie watched offline: the final position is queued under the movie's id, nothing is sent, and
    /// the back-online flush sends it as of when it was made (not when the server was reached).
    @Test func aMovieWatchedOfflineIsQueuedAndSentWithItsOwnTime() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        let userId = try #require(m.account?.userId)
        // reachable, but the app is told it is not: a PUT would show in the log
        m.isOffline = true
        try await watch(movie(), to: 2520, on: m)
        let queued = try #require(await m.progressSync()?.pending().first)
        #expect(queued.itemId == 7)
        #expect(queued.userId == userId)
        #expect(queued.positionMs == 2_520_000)
        #expect(queued.durationMs == 7_200_000)
        #expect(puts(server, 7).isEmpty)

        try await Task.sleep(for: .milliseconds(100))
        let reached = Date()
        #expect(await m.refreshAddress())
        let sent = try #require(puts(server, 7).first)
        #expect(puts(server, 7).count == 1)
        #expect(sent.json?["positionMs"] as? Int == 2_520_000)
        #expect(sent.json?["durationMs"] as? Int == 7_200_000)
        let at = try #require((sent.json?["updatedAt"] as? String).flatMap { RFC3339.date(from: $0) })
        #expect(abs(at.timeIntervalSince(queued.at)) < 0.002)
        #expect(reached.timeIntervalSince(at) > 0.05)
        #expect(await m.progressSync()?.pending().isEmpty == true)
        #expect(!m.isOffline)
    }

    /// An episode finished offline goes under the episode's id (never the series'), with the whole duration:
    /// the server marks it watched, and «Продолжить» goes on to the next one.
    @Test func anEpisodeFinishedOfflineIsQueuedAsWatchedUnderItsOwnId() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        m.isOffline = true
        let engine = FakeEngine()
        let c = try savedCopy(m, engine, id: 8, durationMs: 1_300_000)
        await c.start(item: episode(), fileIndex: 0, fromStart: true)
        await c.settle()
        engine.becomeReady()
        await c.settle()
        engine.currentTime = 1295
        engine.onChange?(.ended)
        await c.settle()
        let sync = try #require(m.progressSync())
        try await until { c.isClosed }
        var queued = await sync.pending()
        await eventually {
            queued = await sync.pending()
            return !queued.isEmpty
        }
        #expect(queued.map(\.itemId) == [8])
        #expect(queued.first?.positionMs == 1_300_000)
        #expect(queued.first?.durationMs == 1_300_000)
        #expect(c.isClosed)

        #expect(await m.refreshAddress())
        let sent = try #require(puts(server, 8).first)
        #expect(sent.json?["positionMs"] as? Int == 1_300_000)
        #expect(sent.json?["durationMs"] as? Int == 1_300_000)
        #expect(puts(server, 100).isEmpty)
        #expect(await sync.pending().isEmpty)
    }

    /// At the end of a video the player closes at once; what follows it (Главная's «Продолжить») asks the
    /// server for the next episode only after the final position has reached it.
    @Test func theEndOfAVideoIsOnTheServerBeforeThePlayerIsDone() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.respond { $0.method == "PUT" && $0.path == "/api/progress/8" ? ((204, [:], Data()), 0.3) : nil }
        let engine = FakeEngine()
        let c = try savedCopy(m, engine, id: 8, durationMs: 1_300_000)
        await c.start(item: episode(), fileIndex: 0, fromStart: true)
        await c.settle()
        engine.becomeReady()
        await c.settle()
        engine.currentTime = 1295
        engine.onChange?(.ended)
        await c.settle()
        #expect(c.isClosed)
        await c.closeTask?.value
        #expect(puts(server, 8).count == 1)
        #expect(await m.progressSync()?.pending().isEmpty == true)
    }

    /// The saved copy that was watched offline opens where it was left, before any server answer.
    @Test func theSavedCopyOpensWhereItWasLeftOffline() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        m.isOffline = true
        try await watch(movie(), to: 2520, on: m)
        let engine = FakeEngine()
        let c = try savedCopy(m, engine, id: 7, durationMs: 7_200_000)
        await c.start(item: movie(), fileIndex: 0, fromStart: false)
        await c.settle()
        #expect(c.startSec == 2520)
        c.close()
        await c.closeTask?.value
    }

    // MARK: back online

    /// The app comes back from the background while the server is unreachable, and the server is there again.
    @Test func comingBackToTheForegroundSendsTheQueue() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        goOffline(m, server)
        try await watch(movie(), to: 2520, on: m)
        #expect(await m.progressSync()?.pending().map(\.itemId) == [7])
        await m.sceneWentBackground()
        server.offline.withLock { $0 = false }
        await m.sceneBecameActive()
        #expect(puts(server, 7).count == 1)
        #expect(await m.progressSync()?.pending().isEmpty == true)
        m.stopEvents()
    }

    /// The network path comes back (Wi-Fi joined): the watch's report probes the server, which flushes.
    @Test func theNetworkPathComingBackSendsTheQueue() async throws {
        let server = FakeServer()
        let report = Mutex<(@Sendable (NetworkPath) -> Void)?>(nil)
        let m = model { r in report.withLock { $0 = r } }
        _ = try await signedIn(server, m)
        await m.startWatchingNetwork()
        let watcher = try #require(m.connectivity)
        goOffline(m, server)
        // the probe that the failed request started has found the server gone (the path report comes after it)
        await eventually { await watcher.isOffline }
        #expect(await watcher.isOffline)
        try await watch(movie(), to: 2520, on: m)
        #expect(puts(server, 7).isEmpty)
        server.offline.withLock { $0 = false }
        let path = try #require(report.withLock { $0 })
        path(NetworkPath(satisfied: true, interface: "en0 wifi"))
        try await until { !puts(server, 7).isEmpty }

        #expect(puts(server, 7).count == 1)
        try await until { !m.isOffline }
        #expect(!m.isOffline)
        #expect(await m.progressSync()?.pending().isEmpty == true)
        m.stopEvents()
    }

    /// The app is killed with the queue on disk; the next launch (the server there) sends it.
    @Test func aRelaunchSendsWhatWasQueuedBeforeTheKill() async throws {
        let server = FakeServer()
        let first = try await signedIn(server)
        first.isOffline = true
        try await watch(movie(), to: 2520, on: first)
        let queued = try #require(await first.progressSync()?.pending().first)
        #expect(puts(server, 7).isEmpty)

        // a new process: nothing in memory, the same files
        let second = model()
        await second.launch()
        #expect(second.phase == .main)
        let sent = try #require(puts(server, 7).first)
        let at = try #require((sent.json?["updatedAt"] as? String).flatMap { RFC3339.date(from: $0) })
        #expect(abs(at.timeIntervalSince(queued.at)) < 0.002)
        #expect(await second.progressSync()?.pending().isEmpty == true)
        second.stopEvents()
    }

    /// Launched without the server (the offline screen), then it answers: the sign-in that follows sends the queue.
    @Test func theOfflineScreenSendsTheQueueOnceTheServerAnswers() async throws {
        let server = FakeServer()
        let first = try await signedIn(server)
        first.isOffline = true
        try await watch(movie(), to: 2520, on: first)

        server.offline.withLock { $0 = true }
        let second = model()
        await second.launch()
        #expect(second.phase == .offline)
        #expect(await second.progressSync()?.pending().map(\.itemId) == [7])
        #expect(puts(server, 7).isEmpty)
        server.offline.withLock { $0 = false }
        #expect(await second.refreshAddress())
        #expect(second.phase == .main)
        #expect(puts(server, 7).count == 1)
        #expect(await second.progressSync()?.pending().isEmpty == true)
        second.stopEvents()
    }

    /// The app believed the server was there; the final position finds it gone. The position stays queued,
    /// and the app now knows: the probe starts, and the next answer from the server sends it.
    @Test func aServerFoundGoneWhenThePlayerClosesIsProbedAndFlushedLater() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        #expect(!m.isOffline)
        server.offline.withLock { $0 = true }
        try await watch(movie(), to: 2520, on: m)
        #expect(m.isOffline)
        #expect(m.needsReconcile)
        #expect(await m.progressSync()?.pending().map(\.itemId) == [7])
        server.offline.withLock { $0 = false }
        #expect(await m.refreshAddress())
        #expect(puts(server, 7).count == 1)
        await m.reconcileTask?.value
        #expect(!m.needsReconcile)
        #expect(await m.progressSync()?.pending().isEmpty == true)
        m.stopEvents()
    }

    // MARK: profiles

    /// Two profiles on one device: each has its own queue. The profile being left sends its queue under
    /// its own token before that token is revoked, and the new profile's flush never carries it.
    @Test func aProfileLeftSendsItsOwnQueueFirst() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        let admin = try #require(m.account)
        m.isOffline = true
        try await watch(movie(), to: 2520, on: m)
        m.isOffline = false
        #expect(await m.progressSync()?.pending().map(\.itemId) == [7])

        await m.switchProfile()
        let kid = try #require(m.profiles.first { !$0.hasPassword })
        server.routeKidSignIn()
        await m.signIn(kid, password: nil, deviceName: "iPhone")
        #expect(m.account?.userId == 2)

        let sent = try #require(puts(server, 7).first)
        #expect(puts(server, 7).count == 1)
        #expect(sent.authorization == "Bearer tok")
        let all = server.requests
        let putAt = try #require(all.firstIndex { $0.method == "PUT" && $0.path == "/api/progress/7" })
        let logoutAt = try #require(all.firstIndex { $0.path == "/api/logout" })
        #expect(putAt < logoutAt)
        // the kid's own queue is its own and empty; the admin's file is empty too
        #expect(await m.progressSync()?.pending().isEmpty == true)
        let adminFile = ProgressSync.file(for: admin, in: support)
        let adminQueue = ProgressSync(file: adminFile, clock: ServerClock(defaults: defaults, serverId: "srv-1"))
        #expect(await adminQueue.pending().isEmpty)
    }

    /// A profile's queue is its own: another profile's flush on the same server leaves it where it is.
    @Test func anotherProfilesFlushLeavesTheQueueAlone() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        m.isOffline = true
        try await watch(movie(), to: 2520, on: m)
        let admin = try #require(m.account)
        let kid = ServerAccount(serverId: admin.serverId, addresses: admin.addresses, userId: 2, userName: "Ребёнок", avatar: "grad-2")
        let clock = ServerClock(defaults: defaults, serverId: "srv-1")
        let theirs = ProgressSync(file: ProgressSync.file(for: kid, in: support), clock: clock)
        #expect(await theirs.pending().isEmpty)
        m.isOffline = false
        _ = await theirs.flush(try #require(m.api), userId: kid.userId)
        #expect(puts(server, 7).isEmpty)
        #expect(await m.progressSync()?.pending().map(\.itemId) == [7])
    }
}
