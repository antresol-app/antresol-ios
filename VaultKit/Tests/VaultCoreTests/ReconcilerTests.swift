import Foundation
import Synchronization
import Testing
@testable import VaultCore

@Suite struct ReconcilerTests {
    private static func utc(_ text: String) -> Date { RFC3339.date(from: text)! }

    private static func httpDate(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "GMT")
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        return f.string(from: date)
    }

    /// Today's (or yesterday's, if still ahead) `hh:mm` UTC: recent enough for the 30-day rule.
    private static func today(_ time: String) -> Date {
        let day = RFC3339.string(from: Date()).prefix(10)
        let at = utc("\(day)T\(time):00.000Z")
        return at > Date() ? at.addingTimeInterval(-86400) : at
    }

    struct World {
        let root = OfflineFixtures.root()
        let account = OfflineFixtures.account()
        let library: OfflineLibrary
        let progress: ProgressSync
        let plays: PlaySync
        let clock: ServerClock
        let h: StubClient

        /// `skew`: server time minus device time, as the `Date` header of /api/health tells it.
        init(skew: TimeInterval = 0, _ handler: @escaping @Sendable (Stub.Seen) -> Stub.Outcome) {
            library = OfflineLibrary(root: root, account: account)
            clock = ServerClock(defaults: UserDefaults(suiteName: UUID().uuidString)!, serverId: "srv")
            progress = ProgressSync(file: root.appending(path: "sync/progress.json"), clock: clock)
            plays = PlaySync(file: root.appending(path: "sync/plays.json"), clock: clock)
            let health = (try? fixture("health")) ?? Data()
            h = StubClient(clock: clock) { req in
                if req.path == "/api/health" {
                    return .respond(.data(health, headers: ["Content-Type": "application/json",
                                                            "Date": ReconcilerTests.httpDate(Date().addingTimeInterval(skew))]))
                }
                return handler(req)
            }
        }

        var reconciler: Reconciler { Reconciler(library: library, progress: progress, plays: plays) }

        /// A done movie (detail + one part) with a local resume point.
        func addMovie(_ id: Int64, local: LocalProgress?) async throws {
            let key = DownloadKey(kind: .movie, id: id)
            await library.upsert(OfflineFixtures.entry(key, assets: [OfflineFixtures.asset("detail", path: "/api/items/\(id)"),
                                                                     OfflineFixtures.asset("video-1", path: "/api/device-copies/a/file")]))
            try await OfflineFixtures.finish(library, key, 0, try fixture("item-movie"), type: "application/json", root: root)
            try await OfflineFixtures.finish(library, key, 1, Data("mp4".utf8), type: "video/mp4", root: root)
            await library.setLocalProgress(local, for: key)
        }
    }

    @Test func backOnlineFlushesThenReconciles() async throws {
        let tenAM = Self.today("10:00")
        let elevenAM = tenAM.addingTimeInterval(3600)
        let fresh = try fixtureText("item-movie").replacingOccurrences(of: "\"Fixture One\"", with: "\"Fixture One (renamed)\"")
        let serverProgress = #"{"positionMs":4200000,"durationMs":6000000,"finished":false,"locator":"","fraction":0.7,"updatedAt":"\#(RFC3339.string(from: elevenAM))"}"#
        let w = World { req in
            switch (req.method, req.path) {
            case ("PUT", "/api/progress/1"): .respond(.data(Data(), status: 204))
            case ("GET", "/api/items/1"): .respond(.json(fresh))
            case ("GET", "/api/progress/1"): .respond(.json(serverProgress))
            default: .respond(.json(#"{"error":"Не найдено"}"#, status: 404))
            }
        }
        // on the plane: 40:00 at 10:00, queued and kept as the local resume point
        await w.progress.record(PendingProgress(itemId: 1, userId: 1, at: tenAM, positionMs: 2_400_000, durationMs: 6_000_000))
        try await w.addMovie(1, local: LocalProgress(positionMs: 2_400_000, durationMs: 6_000_000, locator: nil, fraction: nil, at: tenAM))

        #expect(await w.reconciler.backOnline(w.h.client, w.account))

        let seen = w.h.stub.requests.map { "\($0.method) \($0.path)" }
        #expect(seen == ["GET /api/health", "PUT /api/progress/1", "GET /api/items/1", "GET /api/files/1/segments", "GET /api/progress/1"])
        let putBody = try #require(w.h.stub.requests[1].body)
        let put = try #require(try JSONSerialization.jsonObject(with: putBody) as? [String: Any])
        #expect(put["positionMs"] as? Int == 2_400_000)
        #expect(put["updatedAt"] as? String == RFC3339.string(from: tenAM))
        #expect(await w.progress.pending().isEmpty)
        // the Mac's 70:00 at 11:00 wins: the old 40:00 is not resurrected
        let key = DownloadKey(kind: .movie, id: 1)
        let local = try #require(await w.library.entry(key)?.localProgress)
        #expect(local.positionMs == 4_200_000)
        #expect(local.at == elevenAM)
        // the stored detail JSON is refreshed
        let detail = try Data(contentsOf: w.library.entryDirectory(key).appending(path: "detail.json"))
        #expect(String(decoding: detail, as: UTF8.self).contains("Fixture One (renamed)"))
    }

    /// Many saved items are asked about side by side, a few at a time, and none after the server is gone.
    @Test func savedItemsAreAskedAFewAtATime() async throws {
        let movie = try fixtureText("item-movie")
        let running = Mutex((now: 0, most: 0, details: 0)), gone = Mutex(false)
        let w = World { req in
            guard req.path.hasPrefix("/api/items/") else { return .respond(.json("{}", status: 500)) }
            running.withLock { r in
                r.now += 1
                r.details += 1
                r.most = max(r.most, r.now)
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.09) { running.withLock { $0.now -= 1 } }
            return gone.withLock { $0 } ? .fail(URLError(.cannotConnectToHost)) : .after(0.1, .json(movie))
        }
        for id in 1...10 { try await w.addMovie(Int64(id), local: nil) }
        #expect(await w.reconciler.backOnline(w.h.client, w.account))
        #expect(running.withLock { $0.details } == 10)
        #expect((2...Reconciler.atOnce).contains(running.withLock { $0.most }))
        gone.withLock { $0 = true }
        running.withLock { $0.details = 0 }
        #expect(await w.reconciler.backOnline(w.h.client, w.account) == false)
        #expect(running.withLock { $0.details } == Reconciler.atOnce)
    }

    /// Another server at the address (its health has another id): nothing is settled, removed or sent.
    @Test func anotherServerReconcilesNothing() async throws {
        let w = World { _ in .respond(.json("{}", status: 404)) }
        try await w.addMovie(1, local: nil)
        let base = w.h.base
        let own = APIClient(resolver: AddressResolver(addresses: [base], serverId: "mine", probe: { _ in "mine" }), token: "tok",
                            session: Stub.session(), plainSession: Stub.session())
        #expect(await w.reconciler.backOnline(own, w.account) == false)
        #expect(w.h.stub.requests.map(\.path) == ["/api/health"])
        #expect(await w.library.entry(DownloadKey(kind: .movie, id: 1)) != nil)
    }

    @Test func reconcileUsesServerClock() async throws {
        let tenAM = Self.today("10:00")
        let local = LocalProgress(positionMs: 2_400_000, durationMs: 6_000_000, locator: nil, fraction: nil, at: tenAM)
        func world(skew: TimeInterval, serverAt: Date) -> World {
            let body = #"{"positionMs":4200000,"durationMs":6000000,"updatedAt":"\#(RFC3339.string(from: serverAt))"}"#
            let movie = (try? fixtureText("item-movie")) ?? ""
            return World(skew: skew) { req in
                switch req.path {
                case "/api/items/1": .respond(.json(movie))
                case "/api/progress/1": .respond(.json(body))
                default: .respond(.json("{}", status: 404))
                }
            }
        }
        // the device clock runs 3 minutes fast: 10:00 on the device is 09:57 on the server, so the
        // server's 09:59 is newer (a raw device-time comparison would keep the local 40:00)
        let fast = world(skew: -180, serverAt: tenAM.addingTimeInterval(-60))
        try await fast.addMovie(1, local: local)
        #expect(await fast.reconciler.backOnline(fast.h.client, fast.account))
        #expect(abs(await fast.clock.offset + 180) < 2) // the Date header has whole seconds
        #expect(await fast.library.entry(DownloadKey(kind: .movie, id: 1))?.localProgress?.positionMs == 4_200_000)
        // the device clock runs 3 minutes slow: 10:00 on the device is 10:03 on the server, so the
        // server's 10:02 is older and the local position stays
        let slow = world(skew: 180, serverAt: tenAM.addingTimeInterval(120))
        try await slow.addMovie(1, local: local)
        #expect(await slow.reconciler.backOnline(slow.h.client, slow.account))
        #expect(await slow.library.entry(DownloadKey(kind: .movie, id: 1))?.localProgress == local)
    }

    /// Marked unwatched elsewhere (the server: no position, the mark's time):
    /// a video's resume point starts over, a book's place (a locator) stays.
    @Test func reconcileAfterRemoteUnmark() async throws {
        let tenAM = Self.today("10:00")
        let tombstone = #"{"positionMs":0,"durationMs":0,"finished":false,"locator":"","fraction":0,"updatedAt":"\#(RFC3339.string(from: tenAM.addingTimeInterval(600)))"}"#
        func world() -> World {
            let movie = (try? fixtureText("item-movie")) ?? ""
            return World { req in
                switch req.path {
                case "/api/items/1": .respond(.json(movie))
                case "/api/progress/1": .respond(.json(tombstone))
                default: .respond(.json("{}", status: 404))
                }
            }
        }
        let video = world()
        try await video.addMovie(1, local: LocalProgress(positionMs: 2_400_000, durationMs: 6_000_000, locator: nil, fraction: nil, at: tenAM))
        #expect(await video.reconciler.backOnline(video.h.client, video.account))
        #expect(await video.library.entry(DownloadKey(kind: .movie, id: 1))?.localProgress?.positionMs == 0)
        let book = world()
        let place = LocalProgress(positionMs: nil, durationMs: nil, locator: "epubcfi(/6/14)", fraction: 0.4, at: tenAM)
        try await book.addMovie(1, local: place)
        #expect(await book.reconciler.backOnline(book.h.client, book.account))
        #expect(await book.library.entry(DownloadKey(kind: .movie, id: 1))?.localProgress == place)
    }

    /// core-offline-4: each volume of a saved comic series is compared on its own.
    @Test func reconcileComparesComicVolumes() async throws {
        let tenAM = Self.today("10:00")
        let elevenAM = tenAM.addingTimeInterval(3600)
        let body = #"{"positionMs":0,"durationMs":0,"locator":"page:120","fraction":0.9,"updatedAt":"\#(RFC3339.string(from: elevenAM))"}"#
        let w = World { req in
            switch req.path {
            case "/api/books/17": .respond(.json("{}"))
            case "/api/progress/18": .respond(.json(body))
            default: .respond(.json(#"{"error":"Не найдено"}"#, status: 404))
            }
        }
        let key = DownloadKey(kind: .comic, id: 17)
        await w.library.upsert(OfflineFixtures.entry(key, assets: [OfflineFixtures.asset("detail", path: "/api/books/17"),
                                                                   OfflineFixtures.asset("vol-18/detail", path: "/api/books/18")]))
        try await OfflineFixtures.finish(w.library, key, 0, Data("{}".utf8), type: "application/json", root: w.root)
        try await OfflineFixtures.finish(w.library, key, 1, Data("{}".utf8), type: "application/json", root: w.root)
        await w.library.recordLocalProgress(LocalProgress(positionMs: nil, durationMs: nil, locator: "page:80", fraction: 0.6, at: tenAM),
                                            itemId: 18)
        #expect(await w.reconciler.backOnline(w.h.client, w.account))
        #expect(w.h.stub.requests.contains { $0.path == "/api/progress/18" })
        let local = try #require(await w.library.entry(key)?.volumeProgress?[18])
        #expect(local.locator == "page:120")
        #expect(local.at == elevenAM)
    }

    // MARK: a title the server answers «not found» for (hidden from the profile, or gone: the answers are the same)

    private static let gone = #"{"error":"Не найдено"}"#

    /// The status the server answers the title's page with, changed between runs.
    final class Answer: Sendable {
        private let status = Mutex(404)
        var now: Int {
            get { status.withLock { $0 } }
            set { status.withLock { $0 = newValue } }
        }
    }

    /// A saved title in a world where the server answers its page as `answer` says at the time.
    struct Held {
        let w: World
        let key: DownloadKey
        let answer: Answer
        let media: OfflineMedia

        /// One reconcile run, `weeks` after the first.
        @discardableResult
        func run(week weeks: Double, from start: Date) async -> Bool {
            await Reconciler(library: w.library, progress: w.progress, plays: w.plays, now: { start.addingTimeInterval(weeks * (Reconciler.missingSpan + 1)) })
                .backOnline(w.h.client, w.account)
        }

        var kept: Bool { get async { await w.library.entry(key) != nil } }
        var listed: Bool { get async { await media.entries().contains { $0.key == key } } }
        var playable: Bool { get async { await media.localVideo(itemId: key.id) != nil } }
    }

    private func held() async throws -> Held {
        let answer = Answer()
        let movie = try fixtureText("item-movie")
        let w = World { req in
            guard req.path == "/api/items/1" else { return .respond(.json("{}", status: 404)) }
            let status = answer.now
            return .respond(.json(status == 200 ? movie : Self.gone, status: status))
        }
        try await w.addMovie(1, local: nil)
        let tokens = MemoryTokenStore()
        try tokens.save("tok", for: w.account)
        return Held(w: w, key: DownloadKey(kind: .movie, id: 1), answer: answer, media: OfflineMedia(library: w.library, tokens: tokens))
    }

    /// The first answer keeps the files and takes the copy away from the profile, as before: a title a parent hid is
    /// not playable a moment longer.
    @Test func firstNotFoundHoldsTheCopyUnplayable() async throws {
        let h = try await held()
        #expect(await h.playable)
        #expect(await h.listed)
        #expect(await h.run(week: 0, from: Date()))
        #expect(await h.kept)
        #expect(await !h.playable)
        #expect(await !h.listed)
        #expect(await h.media.doneEntry(h.key) == nil)
        #expect(await h.media.item(id: 1) == nil)
        #expect(await h.media.savedItem(id: 1) == nil)
        #expect(await h.media.savedCover(h.key) == nil)
        #expect(FileManager.default.fileExists(atPath: h.w.library.entryDirectory(h.key).appending(path: "video-1.mp4").path(percentEncoded: false)))
    }

    @Test func thirdNotFoundAWeekAfterTheFirstDeletesTheCopy() async throws {
        let h = try await held()
        let start = Date()
        await h.run(week: 0, from: start)
        await h.run(week: 0.5, from: start)
        #expect(await h.kept)
        await h.run(week: 1, from: start)
        #expect(await !h.kept)
        #expect(!FileManager.default.fileExists(atPath: h.w.library.entryDirectory(h.key).path(percentEncoded: false)))
    }

    /// A 404 without the server's own words comes from something in between: it says nothing about the title.
    @Test func aBare404LeavesTheCopyAlone() async throws {
        let w = World { _ in .respond(.data(Data("404 page not found".utf8), status: 404)) }
        try await w.addMovie(1, local: nil)
        let start = Date()
        for week in [0, 1, 2, 3] {
            #expect(await Reconciler(library: w.library, progress: w.progress, plays: w.plays,
                                     now: { start.addingTimeInterval(Double(week) * Reconciler.missingSpan) }).backOnline(w.h.client, w.account))
        }
        let entry = await w.library.entry(DownloadKey(kind: .movie, id: 1))
        #expect(entry != nil)
        #expect(entry?.missing == nil)
    }

    @Test func threeNotFoundWithinAWeekKeepTheCopy() async throws {
        let h = try await held()
        let start = Date()
        for week in [0, 0.1, 0.2, 0.9] { await h.run(week: week, from: start) }
        #expect(await h.kept)
        await h.run(week: 1.1, from: start)
        #expect(await !h.kept)
    }

    @Test func twoNotFoundWeeksApartKeepTheCopy() async throws {
        let h = try await held()
        let start = Date()
        await h.run(week: 0, from: start)
        await h.run(week: 30, from: start)
        #expect(await h.kept)
    }

    @Test func anAnswerBringsTheCopyBackAndStartsTheCountOver() async throws {
        let h = try await held()
        let start = Date()
        await h.run(week: 0, from: start)
        await h.run(week: 1, from: start)
        h.answer.now = 200
        await h.run(week: 2, from: start)
        #expect(await h.playable)
        #expect(await h.listed)
        h.answer.now = 404
        await h.run(week: 3, from: start)
        await h.run(week: 4, from: start)
        #expect(await h.kept)
        #expect(await !h.playable)
        await h.run(week: 5, from: start)
        #expect(await !h.kept)
    }

    /// Another failure says nothing about the title: it neither counts nor brings the copy back.
    @Test func anotherErrorNeitherCountsNorClears() async throws {
        let h = try await held()
        let start = Date()
        await h.run(week: 0, from: start)
        await h.run(week: 1, from: start)
        h.answer.now = 500
        await h.run(week: 2, from: start)
        #expect(await h.kept)
        #expect(await !h.playable)
        h.answer.now = 404
        await h.run(week: 3, from: start)
        #expect(await !h.kept)
    }

    @Test func theCountSurvivesARestart() async throws {
        let h = try await held()
        let start = Date()
        await h.run(week: 0, from: start)
        await h.run(week: 0.5, from: start)
        // the app started again: the manifest is read anew
        let again = OfflineLibrary(root: h.w.root, account: h.w.account)
        #expect(await again.entry(h.key) != nil)
        let tokens = MemoryTokenStore()
        try tokens.save("tok", for: h.w.account)
        #expect(await OfflineMedia(library: again, tokens: tokens).entries().isEmpty)
        #expect(await Reconciler(library: again, progress: h.w.progress, plays: h.w.plays, now: { start.addingTimeInterval(Reconciler.missingSpan + 1) })
            .backOnline(h.w.h.client, h.w.account))
        #expect(await again.entry(h.key) == nil)
    }

    /// A song and an album are held the same way.
    @Test func aHiddenSongIsHeldThenDropped() async throws {
        let w = World { _ in .respond(.json(Self.gone, status: 404)) }
        let key = DownloadKey(kind: .track, id: 42)
        await w.library.upsert(OfflineFixtures.entry(key, assets: [OfflineFixtures.asset("detail", path: "/api/music/tracks/42"),
                                                                   OfflineFixtures.asset("track-42")]))
        try await OfflineFixtures.finish(w.library, key, 0, try APIClient.encoder.encode(DownloadPlanTests.song42()),
                                         type: "application/json", root: w.root)
        try await OfflineFixtures.finish(w.library, key, 1, Data("m4a".utf8), type: "audio/mp4", root: w.root)
        let tokens = MemoryTokenStore()
        try tokens.save("tok", for: w.account)
        let media = OfflineMedia(library: w.library, tokens: tokens)
        #expect(await media.localAudio(trackIds: [42]).count == 1)
        let start = Date()
        func run(_ week: Double) async {
            #expect(await Reconciler(library: w.library, progress: w.progress, plays: w.plays, now: { start.addingTimeInterval(week * (Reconciler.missingSpan + 1)) })
                .backOnline(w.h.client, w.account))
        }
        await run(0)
        #expect(w.h.stub.requests.contains { $0.path == "/api/music/tracks/42" })
        #expect(await media.localAudio(trackIds: [42]).isEmpty)
        #expect(await media.localAudio(trackId: 42) == nil)
        #expect(await media.track(id: 42) == nil)
        #expect(await w.library.entry(key) != nil)
        await run(0.5)
        await run(1)
        #expect(await w.library.entry(key) == nil)
        #expect(!FileManager.default.fileExists(atPath: w.library.entryDirectory(key).path(percentEncoded: false)))
    }

    @Test func backOnlineStaysOfflineWithoutHealth() async throws {
        let root = OfflineFixtures.root()
        let clock = ServerClock(defaults: UserDefaults(suiteName: UUID().uuidString)!, serverId: "srv")
        let progress = ProgressSync(file: root.appending(path: "p.json"), clock: clock)
        await progress.record(PendingProgress(itemId: 1, userId: 1, at: Date(), positionMs: 1, durationMs: 2))
        let h = StubClient(clock: clock) { _ in .fail(URLError(.cannotConnectToHost)) }
        let r = Reconciler(library: OfflineLibrary(root: root, account: OfflineFixtures.account()), progress: progress,
                           plays: PlaySync(file: root.appending(path: "q.json"), clock: clock))
        #expect(await r.backOnline(h.client, OfflineFixtures.account()) == false)
        #expect(h.stub.requests.map(\.path) == ["/api/health"])
        #expect(await progress.pending().count == 1)
    }

    @Test func connectivitySceneActiveReprobes() async throws {
        let probes = Counter()
        let c = Connectivity(retryInterval: .seconds(30), probe: { _ = probes.next(); return true }, onChange: { _ in })
        await c.sceneBecameActive()
        #expect(probes.count == 1)
        await c.sceneBecameActive()
        #expect(probes.count == 2)
        #expect(await c.isOffline == false)
    }

    /// The watch starts before launch. The monitor's first report is the
    /// path launch itself probes on: it asks for nothing; later ones do.
    @Test func connectivityLeavesThePathLaunchProbedOn() async throws {
        let probes = Counter()
        let c = Connectivity(retryInterval: .seconds(30), probe: { _ = probes.next(); return true }, onChange: { _ in })
        await c.pathChanged(satisfied: false)
        #expect(probes.count == 0)
        await c.pathChanged(satisfied: true)
        #expect(probes.count == 1)
        await c.holdForLaunch()
        await c.pathChanged(satisfied: true)
        await c.launched(reached: true)
        #expect(probes.count == 1)
        await c.pathChanged(satisfied: true)
        #expect(probes.count == 2)
    }

    /// The path changed while launch ran (Wi-Fi came up after the address
    /// was picked): the server is probed again on the new path.
    @Test func connectivityProbesAPathThatChangedDuringLaunch() async throws {
        let probes = Counter()
        let c = Connectivity(retryInterval: .seconds(30), probe: { _ = probes.next(); return true }, onChange: { _ in })
        await c.holdForLaunch()
        await c.pathChanged(NetworkPath(satisfied: true, interface: "pdp_ip0 cellular"))
        await c.pathChanged(NetworkPath(satisfied: true, interface: "en0 wifi", gateways: ["192.168.1.1"]))
        #expect(probes.count == 0) // launch probes for itself
        await c.launched(reached: true)
        #expect(probes.count == 1)
        // a second call changes nothing
        await c.launched(reached: true)
        #expect(probes.count == 1)
    }

    /// The monitor often reports the same path twice as it starts (and again
    /// when something beside the way to the server changes): that is not a
    /// change, and launch's own probe stays the only one.
    @Test func connectivityDoesNotProbeAPathReportedTwiceDuringLaunch() async throws {
        let probes = Counter()
        let wifi = NetworkPath(satisfied: true, interface: "en0 wifi", gateways: ["192.168.1.1"])
        let c = Connectivity(retryInterval: .seconds(30), probe: { _ = probes.next(); return true }, onChange: { _ in })
        await c.holdForLaunch()
        await c.pathChanged(wifi)
        await c.pathChanged(wifi)
        await c.pathChanged(wifi)
        await c.launched(reached: true)
        #expect(probes.count == 0)
        // away and back to the same path while launching: the same path again
        await c.holdForLaunch()
        await c.pathChanged(wifi)
        await c.pathChanged(NetworkPath(satisfied: false))
        await c.pathChanged(wifi)
        await c.launched(reached: true)
        #expect(probes.count == 0)
        // after launch the first usable report is probed
        await c.pathChanged(wifi)
        #expect(probes.count == 1)
    }

    /// The watch is the injected one, and its reports are taken in the order
    /// they were made: the last one decides.
    @Test func connectivityTakesTheWatchsReportsInOrder() async throws {
        let probes = Counter()
        let report = Mutex<(@Sendable (NetworkPath) -> Void)?>(nil)
        let stopped = Counter()
        let c = Connectivity(retryInterval: .seconds(30),
                             watch: { r in report.withLock { $0 = r }; return { _ = stopped.next() } },
                             probe: { _ = probes.next(); return true }, onChange: { _ in })
        await c.start(duringLaunch: true)
        let send = try #require(report.withLock { $0 })
        let wifi = NetworkPath(satisfied: true, interface: "en0 wifi")
        send(wifi)
        for _ in 0..<20 { send(NetworkPath(satisfied: false)); send(wifi) }
        send(NetworkPath(satisfied: false))
        try await Task.sleep(for: .milliseconds(100))
        // the last report is "no path": changed, but nothing to probe on
        await c.launched(reached: true)
        #expect(probes.count == 0)
        send(wifi)
        await eventually { probes.count > 0 }
        #expect(probes.count == 1)
        await c.stop()
        #expect(stopped.count == 1)
    }

    /// Launch did not reach the server: it is probed once launch is over
    /// (the retry while offline starts), unless there is no usable path.
    @Test func connectivityProbesAfterALaunchThatDidNotReachTheServer() async throws {
        let probes = Counter()
        let c = Connectivity(retryInterval: .seconds(30), probe: { _ = probes.next(); return false }, onChange: { _ in })
        await c.holdForLaunch()
        await c.pathChanged(satisfied: true)
        await c.launched(reached: false)
        #expect(probes.count == 1)
        #expect(await c.isOffline)
        await c.stop()
        let none = Counter()
        let d = Connectivity(retryInterval: .seconds(30), probe: { _ = none.next(); return false }, onChange: { _ in })
        await d.holdForLaunch()
        await d.pathChanged(satisfied: false)
        await d.launched(reached: false)
        #expect(none.count == 0)
    }

    /// The monitor's first report came only after launch was over: it is
    /// still the path launch probed on.
    @Test func connectivityLeavesAFirstPathReportedAfterLaunch() async throws {
        let probes = Counter()
        let c = Connectivity(retryInterval: .seconds(30), probe: { _ = probes.next(); return true }, onChange: { _ in })
        await c.holdForLaunch()
        await c.launched(reached: true)
        await c.pathChanged(satisfied: true)
        #expect(probes.count == 0)
        await c.pathChanged(satisfied: true)
        #expect(probes.count == 1)
    }

    /// On cellular the system reports the same path many times a minute: the
    /// server is asked once, and again after a loss or on another path.
    @Test func connectivityProbesAnUnchangedPathOnce() async throws {
        let probes = Counter()
        let online = Mutex(true)
        let cell = NetworkPath(satisfied: true, interface: "pdp_ip0 cellular")
        let wifi = NetworkPath(satisfied: true, interface: "en0 wifi", gateways: ["192.168.1.1"])
        let c = Connectivity(retryInterval: .seconds(30), probe: { _ = probes.next(); return online.withLock { $0 } }, onChange: { _ in })
        for _ in 0..<5 { await c.pathChanged(cell) }
        #expect(probes.count == 1)
        await c.pathChanged(wifi)
        #expect(probes.count == 2)
        await c.pathChanged(NetworkPath(satisfied: false))
        await c.pathChanged(wifi)
        #expect(probes.count == 3)
        // no answer: every report of a usable path is worth a try
        online.withLock { $0 = false }
        await c.sceneBecameActive()
        await c.pathChanged(wifi)
        await c.pathChanged(wifi)
        #expect(probes.count == 6)
        await c.stop()
    }

    @Test func connectivityRetriesWhileOffline() async throws {
        let probes = Counter()
        let online = Mutex(false)
        let changes = Mutex<[Bool]>([])
        let c = Connectivity(retryInterval: .milliseconds(20), probe: { _ = probes.next(); return online.withLock { $0 } },
                             onChange: { offline in changes.withLock { $0.append(offline) } })
        await c.sceneBecameActive()
        #expect(await c.isOffline)
        #expect(await eventually { probes.count >= 3 }) // retried on its own
        online.withLock { $0 = true }
        #expect(await eventually { await c.isOffline == false })
        let settled = probes.count
        try await Task.sleep(for: .milliseconds(100))
        #expect(probes.count <= settled + 1) // the retry loop stopped once online
        #expect(changes.withLock { $0 } == [true, false])
        await c.stop()
    }

    /// The path came back while a probe that fails was still running (it
    /// started on the dead path): the report is not lost in that probe, one
    /// more probe follows it at once instead of the 30 s retry.
    @Test func connectivityProbesAgainForAPathRestoredDuringAFailingProbe() async throws {
        let probes = Counter()
        let gate = Mutex<CheckedContinuation<Void, Never>?>(nil)
        let started = Counter()
        let c = Connectivity(retryInterval: .seconds(30), probe: {
            let n = probes.next()
            if n == 1 {
                // the first probe hangs until the test lets it fail
                await withCheckedContinuation { k in gate.withLock { $0 = k }; _ = started.next() }
                return false
            }
            return true
        }, onChange: { _ in })
        let first = Task { await c.sceneBecameActive() }
        #expect(await eventually { started.count == 1 })
        let restored = Task { await c.pathChanged(satisfied: true) }
        #expect(await eventually { await c.pathReportedDuringProbe })
        gate.withLock { $0?.resume(); $0 = nil }
        await first.value
        await restored.value
        #expect(await eventually { probes.count == 2 })
        #expect(await c.isOffline == false)
        // a failed probe with no report during it is not repeated
        let d = Counter()
        let e = Connectivity(retryInterval: .seconds(30), probe: { _ = d.next(); return false }, onChange: { _ in })
        await e.sceneBecameActive()
        #expect(d.count == 1)
        await c.stop()
        await e.stop()
    }
}
