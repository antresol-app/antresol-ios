import Foundation
import Synchronization
import Testing
@testable import VaultCore

private let account = ServerAccount(serverId: "srv-1", addresses: [URL(string: "http://127.0.0.1:1")!], userId: 1, userName: "A", avatar: "grad-1")
private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

private func ep(_ id: Int64, season: Int = 1, no: Int, watched: Bool = false) -> Episode {
    Episode(card: Card(id: id, kind: "episode", title: "E\(no)", subtitle: "Show · S\(season)E\(no)", poster: "", backdrop: "",
                       logo: "", progress: watched ? 1 : 0, seriesId: 100),
            seasonNo: season, episodeNo: no, watched: watched)
}

private func request(_ id: Int64, season: Int = 1, no: Int? = nil) -> DownloadRequest {
    DownloadRequest.episode(ep(id, season: season, no: no ?? Int(id)), seriesId: 100, seriesTitle: "Show", quality: "720")
}

private func queued(_ id: Int64, season: Int = 1, origin: QueueOrigin = .season, started: Bool = false, attempts: Int = 0,
                    notBefore: Date? = nil) -> QueuedDownload {
    QueuedDownload(request: request(id, season: season), origin: origin, attempts: attempts, notBefore: notBefore, started: started,
                   addedAt: t0)
}

private func entry(_ id: Int64, _ state: OfflineEntry.State, error: DownloadFailure? = nil, progress: LocalProgress? = nil) -> OfflineEntry {
    OfflineEntry(key: DownloadKey(kind: .episode, id: id), title: "E\(id)", subtitle: "", poster: nil, savedAt: t0, bytes: 0, state: state,
                 assets: [], error: error, localProgress: progress, group: request(id).group)
}

private func map(_ list: [OfflineEntry]) -> [DownloadKey: OfflineEntry] {
    Dictionary(uniqueKeysWithValues: list.map { ($0.key, $0) })
}

private func key(_ id: Int64) -> DownloadKey { DownloadKey(kind: .episode, id: id) }

@Suite struct DownloadQueuePolicyTests {
    @Test func backoffDoublesUpToAnHour() {
        #expect(DownloadQueuePolicy.backoff(attempt: 1) == 30)
        #expect(DownloadQueuePolicy.backoff(attempt: 2) == 60)
        #expect(DownloadQueuePolicy.backoff(attempt: 3) == 120)
        #expect(DownloadQueuePolicy.backoff(attempt: 20) == 3600)
    }

    @Test func dispositions() {
        typealias P = DownloadQueuePolicy
        #expect(P.disposition(state: .failed, error: .noSpace, attempts: 1) == .noSpace)
        #expect(P.disposition(state: .failed, error: .serverNoSpace, attempts: 1) == .giveUp)
        #expect(P.disposition(state: .failed, error: .http(404), attempts: 1) == .giveUp)
        // the server's copy limit waits, however many tries
        #expect(P.disposition(state: .failed, error: .http(429), attempts: 1) == .wait(after: P.limitWait))
        #expect(P.disposition(state: .failed, error: .tooMany, attempts: 99) == .wait(after: P.limitWait))
        #expect(P.disposition(state: .failed, error: .http(503), attempts: 1) == .retry(after: 30))
        #expect(P.disposition(state: .failed, error: .other, attempts: 2) == .retry(after: 60))
        #expect(P.disposition(state: .failed, error: .other, attempts: P.maxAttempts) == .giveUp)
        // a force quit resumes at once
        #expect(P.disposition(state: .interrupted, error: nil, attempts: 3) == .retry(after: 0))
    }

    @Test func startsInOrderUpToTheLimit() {
        let step = DownloadQueuePolicy.step([queued(1), queued(2), queued(3)], entries: [:], launching: [], now: t0, onWiFi: true)
        #expect(step.actions == [.save(request(1)), .save(request(2))])
        #expect(step.items.map(\.id) == [key(1), key(2), key(3)])
        #expect(step.items.map(\.started) == [true, true, false])
        #expect(step.items.map(\.attempts) == [1, 1, 0])
        #expect(step.wakeAt == nil)
    }

    @Test func savesUnderWayHoldTheSlots() {
        let items = [queued(1, started: true, attempts: 1), queued(2, started: true, attempts: 1), queued(3)]
        let busy = DownloadQueuePolicy.step(items, entries: map([entry(1, .downloading), entry(2, .preparing)]), launching: [],
                                            now: t0, onWiFi: true)
        #expect(busy.actions.isEmpty)
        // one launch not back yet counts too
        let launching = DownloadQueuePolicy.step(items, entries: map([entry(1, .downloading)]), launching: [key(2)], now: t0, onWiFi: true)
        #expect(launching.actions.isEmpty)
        #expect(launching.items.count == 3)
        // the first one saved: it leaves the queue, the third starts
        let next = DownloadQueuePolicy.step(items, entries: map([entry(1, .done), entry(2, .downloading)]), launching: [],
                                            now: t0, onWiFi: true)
        #expect(next.items.map(\.id) == [key(2), key(3)])
        #expect(next.actions == [.save(request(3))])
    }

    @Test func removedEpisodesLeaveTheQueue() {
        let items = [queued(1, started: true, attempts: 1), queued(2)]
        let step = DownloadQueuePolicy.step(items, entries: [:], launching: [], now: t0, onWiFi: true)
        #expect(step.items.map(\.id) == [key(2)])
        #expect(step.actions == [.save(request(2))])
    }

    @Test func failuresRetryAfterTheBackoff() {
        let items = [queued(1, started: true, attempts: 1)]
        let failed = map([entry(1, .failed, error: .http(503))])
        let first = DownloadQueuePolicy.step(items, entries: failed, launching: [], now: t0, onWiFi: true)
        #expect(first.actions.isEmpty)
        #expect(first.items.first?.notBefore == t0.addingTimeInterval(30))
        #expect(first.wakeAt == t0.addingTimeInterval(30))
        let early = DownloadQueuePolicy.step(first.items, entries: failed, launching: [], now: t0.addingTimeInterval(10), onWiFi: true)
        #expect(early.actions.isEmpty)
        let due = DownloadQueuePolicy.step(first.items, entries: failed, launching: [], now: t0.addingTimeInterval(31), onWiFi: true)
        #expect(due.actions == [.retry(key(1))])
        #expect(due.items.first?.attempts == 2)
        #expect(due.items.first?.notBefore == nil)
    }

    @Test func interruptedSavesResumeAtOnce() {
        let step = DownloadQueuePolicy.step([queued(1, started: true, attempts: 1)], entries: map([entry(1, .interrupted)]),
                                            launching: [], now: t0, onWiFi: true)
        #expect(step.actions == [.retry(key(1))])
    }

    @Test func givingUpDropsTheEpisode() {
        let items = [queued(1, started: true, attempts: 1), queued(2)]
        let step = DownloadQueuePolicy.step(items, entries: map([entry(1, .failed, error: .http(404))]), launching: [], now: t0, onWiFi: true)
        #expect(step.items.map(\.id) == [key(2)])
        #expect(step.actions == [.save(request(2))])
    }

    @Test func aFullDeviceStopsItsSeasonOnly() {
        let items = [queued(1, started: true, attempts: 1), queued(2, started: true, attempts: 1), queued(3), queued(50, season: 2)]
        let step = DownloadQueuePolicy.step(items, entries: map([entry(1, .failed, error: .noSpace), entry(2, .downloading)]),
                                            launching: [], now: t0, onWiFi: true)
        #expect(step.noSpace == [key(1)])
        // season 1's unstarted episode goes; season 2's stays (and starts in the free slot)
        #expect(step.items.map(\.id) == [key(2), key(50)])
        #expect(step.actions == [.save(request(50, season: 2))])
    }

    @Test func theServerCopyLimitPausesWithoutBurningTries() {
        let items = [queued(1, started: true, attempts: 1), queued(2)]
        let limited = map([entry(1, .failed, error: .tooMany)])
        let first = DownloadQueuePolicy.step(items, entries: limited, launching: [], now: t0, onWiFi: true)
        // nothing new starts while the limit holds
        #expect(first.actions.isEmpty)
        #expect(first.items[0].limited)
        #expect(first.wakeAt == t0.addingTimeInterval(DownloadQueuePolicy.limitWait))
        let later = DownloadQueuePolicy.step(first.items, entries: limited, launching: [],
                                             now: t0.addingTimeInterval(DownloadQueuePolicy.limitWait + 1), onWiFi: true)
        #expect(later.actions == [.retry(key(1)), .save(request(2))])
        #expect(later.items[0].attempts == 1) // the wait was not a try
        #expect(!later.items[0].limited)
    }

    @Test func smartRetriesNeedWiFiToo() {
        let items = [queued(1, origin: .smart, started: true, attempts: 1)]
        let failed = map([entry(1, .interrupted)])
        #expect(DownloadQueuePolicy.step(items, entries: failed, launching: [], now: t0, onWiFi: false).actions.isEmpty)
        #expect(DownloadQueuePolicy.step(items, entries: failed, launching: [], now: t0, onWiFi: true).actions == [.retry(key(1))])
    }

    @Test func smartDownloadsWaitForWiFi() {
        let items = [queued(1, origin: .smart), queued(2)]
        let cellular = DownloadQueuePolicy.step(items, entries: [:], launching: [], now: t0, onWiFi: false)
        #expect(cellular.actions == [.save(request(2))])
        let wifi = DownloadQueuePolicy.step(cellular.items, entries: [:], launching: [key(2)], now: t0, onWiFi: true)
        #expect(wifi.actions == [.save(request(1))])
    }

    @Test func doneOnesAreNotSavedAgain() {
        let step = DownloadQueuePolicy.step([queued(1)], entries: map([entry(1, .done)]), launching: [], now: t0, onWiFi: true)
        #expect(step.items.isEmpty)
        #expect(step.actions.isEmpty)
    }
}

@Suite struct SmartDownloadPolicyTests {
    /// Smart on, having fetched `fetched` itself.
    private func settings(fetched: Set<Int64> = [], seen: [Int64: Date] = [:]) -> SmartSeries {
        SmartSeries(seriesId: 100, seriesTitle: "Show", fetched: fetched, watchedSeen: seen)
    }

    private func plan(_ eps: [Episode], _ s: SmartSeries, kept: Set<Int64> = [], saved: [Int64: OfflineEntry] = [:],
                      queued: Set<Int64> = [], at: Date = t0) -> SmartDownloadPolicy.Plan {
        SmartDownloadPolicy.plan(episodes: eps, settings: s, kept: kept, saved: saved, queued: queued, now: at)
    }

    @Test func viewingOrderLeavesSpecialsOut() {
        let seasons = [Season(id: 2, number: 2, title: "", episodes: [ep(21, season: 2, no: 1)]),
                       Season(id: 0, number: 0, title: "", episodes: [ep(9, season: 0, no: 1)]),
                       Season(id: 1, number: 1, title: "", episodes: [ep(12, no: 2), ep(11, no: 1)])]
        #expect(SmartDownloadPolicy.order(seasons).map(\.id) == [11, 12, 21])
    }

    @Test func keepsTheNextTwoAfterTheLastWatched() {
        let eps = [ep(1, no: 1, watched: true), ep(2, no: 2, watched: true), ep(3, no: 3), ep(4, no: 4), ep(5, no: 5)]
        #expect(plan(eps, settings()).fetch.map(\.id) == [3, 4])
        // saved or queued ones are not fetched again
        #expect(plan(eps, settings(), saved: [3: entry(3, .downloading)], queued: [4]).fetch.isEmpty)
        var three = settings()
        three.count = 3
        #expect(plan(eps, three).fetch.map(\.id) == [3, 4, 5])
    }

    @Test func onlyItsOwnCopiesGoAfterTheGrace() {
        let eps = [ep(1, no: 1, watched: true), ep(2, no: 2, watched: true), ep(3, no: 3)]
        let saved: [Int64: OfflineEntry] = [1: entry(1, .done), 2: entry(2, .done), 3: entry(3, .done)]
        // episode 1 it fetched; episode 2 was saved by hand
        let first = plan(eps, settings(fetched: [1, 3]), saved: saved)
        #expect(first.delete.isEmpty) // just seen watched: the grace starts
        #expect(first.watchedSeen == [1: t0])
        let s = settings(fetched: [1, 3], seen: first.watchedSeen)
        #expect(plan(eps, s, saved: saved, at: t0.addingTimeInterval(3600)).delete.isEmpty)
        let day = plan(eps, s, saved: saved, at: t0.addingTimeInterval(SmartSeries.grace))
        #expect(day.delete == [key(1)]) // never the hand-saved episode 2
        // «Оставить» keeps it
        #expect(plan(eps, s, kept: [1], saved: saved, at: t0.addingTimeInterval(2 * SmartSeries.grace)).delete.isEmpty)
    }

    @Test func handSavedEpisodesAreNeverDeleted() {
        let eps = [ep(1, no: 1, watched: true)]
        let old = settings(seen: [1: t0.addingTimeInterval(-10 * SmartSeries.grace)])
        #expect(plan(eps, old, saved: [1: entry(1, .done)]).delete.isEmpty)
        #expect(!SmartDownloadPolicy.mayDelete(1, settings: old, kept: []))
    }

    @Test func onlyTheServersWatchedCounts() {
        // played to the end on the device but not watched on the server: not watched
        let end = LocalProgress(positionMs: 99_000, durationMs: 100_000, locator: nil, fraction: nil, at: t0)
        let eps = [ep(1, no: 1), ep(2, no: 2), ep(3, no: 3)]
        let p = plan(eps, settings(fetched: [1], seen: [1: t0.addingTimeInterval(-2 * SmartSeries.grace)]),
                     saved: [1: entry(1, .done, progress: end)])
        #expect(p.delete.isEmpty)
        #expect(p.watchedSeen.isEmpty)
        #expect(p.fetch.map(\.id) == [2])
    }

    @Test func unmarkedOnTheServerCancelsTheGrace() {
        let saved: [Int64: OfflineEntry] = [1: entry(1, .done)]
        let watched = plan([ep(1, no: 1, watched: true)], settings(fetched: [1]), saved: saved)
        #expect(watched.watchedSeen == [1: t0])
        // unmarked meanwhile: the grace is gone
        let unmarked = plan([ep(1, no: 1)], settings(fetched: [1], seen: watched.watchedSeen), saved: saved,
                            at: t0.addingTimeInterval(SmartSeries.grace / 2))
        #expect(unmarked.watchedSeen.isEmpty)
        // marked again: a whole new grace from then
        let again = t0.addingTimeInterval(SmartSeries.grace)
        let remarked = plan([ep(1, no: 1, watched: true)], settings(fetched: [1], seen: unmarked.watchedSeen), saved: saved, at: again)
        #expect(remarked.delete.isEmpty)
        #expect(remarked.watchedSeen == [1: again])
    }

    @Test func aClockGoingBackRestartsTheGrace() {
        let future = t0.addingTimeInterval(30 * SmartSeries.grace)
        let p = plan([ep(1, no: 1, watched: true)], settings(fetched: [1], seen: [1: future]), saved: [1: entry(1, .done)])
        #expect(p.delete.isEmpty)
        #expect(p.watchedSeen == [1: t0])
    }

    @Test func offDoesNothing() {
        var off = settings(fetched: [1], seen: [1: t0.addingTimeInterval(-5 * SmartSeries.grace)])
        off.enabled = false
        let p = plan([ep(1, no: 1, watched: true), ep(2, no: 2)], off, saved: [1: entry(1, .done)])
        #expect(p.fetch.isEmpty && p.delete.isEmpty)
        #expect(!SmartDownloadPolicy.mayDelete(1, settings: off, kept: []))
    }
}

@Suite struct SeasonEstimateTests {
    private func item(size: Int64, ms: Int64?) -> ItemDetail {
        ItemDetail(card: Card(id: 1, kind: "episode", title: "E", subtitle: "", poster: "", backdrop: "", logo: "", progress: 0),
                   files: [MediaFile(id: 10, name: "e.mkv", size: size, durationMs: ms)])
    }

    @Test func originalIsTheFileAndCapsShrinkIt() {
        let hour: Int64 = 3_600_000
        let big = item(size: 10_000_000_000, ms: hour)
        #expect(SeasonEstimate.bytes(big, quality: "original") == 10_000_000_000)
        #expect(SeasonEstimate.bytes(big, quality: "auto") == 10_000_000_000)
        #expect(SeasonEstimate.bytes(big, quality: "720") == (4_000_000 + 192_000) * hour / 8000)
        // a small file stays its own size
        #expect(SeasonEstimate.bytes(item(size: 1000, ms: hour), quality: "480") == 1000)
    }

    @Test func checkKeepsAMargin() {
        let gb: Int64 = 1 << 30
        let items = [item(size: gb, ms: nil), item(size: gb, ms: nil)]
        let need = 2 * gb + 2 * gb / 10 + DownloadEngine.reserveBytes
        #expect(SeasonEstimate.check(items, quality: "original", free: need) == .fits(bytes: 2 * gb))
        #expect(SeasonEstimate.check(items, quality: "original", free: need - 1) == .tooBig(need: need, free: need - 1))
        #expect(SeasonEstimate.check(items, quality: "original", free: need, pending: gb) == .tooBig(need: SeasonEstimate.required(3 * gb), free: need))
        #expect(SeasonEstimate.check(items, quality: "original", free: nil) == .fits(bytes: 2 * gb))
    }

    @Test func smartDownloadsTakeWhatFits() {
        let gb: Int64 = 1 << 30
        let free = SeasonEstimate.required(2 * gb)
        #expect(SeasonEstimate.admit([gb, gb, gb], free: free) == 2)
        #expect(SeasonEstimate.admit([gb, gb, gb], free: free, pending: gb) == 1)
        #expect(SeasonEstimate.admit([gb], free: 0) == 0)
        #expect(SeasonEstimate.admit([gb, gb], free: nil) == 2)
    }
}

@Suite struct EpisodeGroupTests {
    @Test func manifestsWithoutAGroupStillLoad() throws {
        let e = entry(1, .done)
        let json = try JSONEncoder().encode(e)
        var object = try #require(try JSONSerialization.jsonObject(with: json) as? [String: Any])
        #expect(object["group"] != nil)
        object["group"] = nil
        let old = try JSONDecoder().decode(OfflineEntry.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(old.group == nil)
        #expect(old.key == e.key)
        let r = try JSONDecoder().decode(DownloadRequest.self, from: JSONEncoder().encode(request(3)))
        #expect(r.group == EpisodeGroup(seriesId: 100, seriesTitle: "Show", season: 1, episode: 3))
    }

    @Test func queueFilesDecodeTolerantly() throws {
        // the first build's file: no estimates, no fetched, no kept; a «keep» field it no longer reads
        let item = try JSONSerialization.jsonObject(with: JSONEncoder().encode(request(1)))
        let old: [String: Any] = [
            "items": [["request": item, "origin": "season", "attempts": 1, "started": true, "addedAt": 0],
                      ["request": ["broken": true]]],
            "smart": [["seriesId": 100, "seriesTitle": "Show", "enabled": true, "count": 2, "quality": "auto", "keep": [1],
                       "watchedSeen": [:] as [String: Any]]],
        ]
        let state = try JSONDecoder().decode(DownloadQueueState.self, from: JSONSerialization.data(withJSONObject: old))
        #expect(state.items.map(\.id) == [key(1)]) // the unreadable one is skipped
        #expect(state.items.first?.estimatedBytes == nil)
        #expect(state.smart.first?.fetched == [])
        #expect(state.kept == [])
    }
}

/// The engine as the queue sees it: saves become downloading entries the test finishes.
private actor FakeSaver: QueueSaving {
    var entries: [DownloadKey: OfflineEntry] = [:]
    var saved: [DownloadKey] = []
    var retried: [DownloadKey] = []
    var removed: [DownloadKey] = []

    func save(_ request: DownloadRequest, account: ServerAccount) async {
        saved.append(request.key)
        entries[request.key] = OfflineEntry(key: request.key, title: request.title, subtitle: "", poster: nil, savedAt: t0, bytes: 0,
                                            state: .downloading, assets: [], error: nil, localProgress: nil, group: request.group)
    }

    func retry(_ key: DownloadKey, account: ServerAccount) async {
        retried.append(key)
        entries[key]?.state = .downloading
    }

    func remove(_ key: DownloadKey, account: ServerAccount) async {
        removed.append(key)
        entries[key] = nil
    }

    /// The manifest could not be read: the engine knows nothing for sure.
    var unreadable = false

    func queueEntries(account: ServerAccount) async -> [OfflineEntry]? { unreadable ? nil : Array(entries.values) }

    func setUnreadable(_ on: Bool) { unreadable = on }

    func set(_ key: DownloadKey, _ state: OfflineEntry.State, error: DownloadFailure? = nil) {
        entries[key]?.state = state
        entries[key]?.error = error
    }

    func put(_ e: OfflineEntry) { entries[e.key] = e }
}

/// A saver whose save waits at a gate and then, whatever happened meanwhile,
/// writes its entry as failed: a late completion, the race a cancelled
/// season must not lose to.
private actor GatedSaver: QueueSaving {
    var entries: [DownloadKey: OfflineEntry] = [:]
    var started: [DownloadKey] = []
    var sawCancel = false
    var finished = false
    var removed: [DownloadKey] = []
    private var gate: CheckedContinuation<Void, Never>?
    private var open = false

    func save(_ request: DownloadRequest, account: ServerAccount) async {
        started.append(request.key)
        await withTaskCancellationHandler {
            await withCheckedContinuation { c in if open { c.resume() } else { gate = c } }
        } onCancel: {
            Task { await self.noteCancel() }
        }
        entries[request.key] = OfflineEntry(key: request.key, title: request.title, subtitle: "", poster: nil, savedAt: t0, bytes: 0,
                                            state: .failed, assets: [], error: .other, localProgress: nil, group: request.group)
        finished = true
    }

    private func noteCancel() { sawCancel = true }

    func release() {
        open = true
        gate?.resume()
        gate = nil
    }

    func retry(_ key: DownloadKey, account: ServerAccount) async {}

    func remove(_ key: DownloadKey, account: ServerAccount) async {
        removed.append(key)
        entries[key] = nil
    }

    func queueEntries(account: ServerAccount) async -> [OfflineEntry]? { Array(entries.values) }
}

@Suite struct DownloadQueueTests {
    private let dir = FileManager.default.temporaryDirectory.appending(path: "vault-queue-\(UUID().uuidString)", directoryHint: .isDirectory)

    /// Waits for the queue's launches to come back.
    private func settle(_ saver: FakeSaver, saves: Int) async throws {
        await eventually { await saver.saved.count >= saves }
        try await Task.sleep(for: .milliseconds(20))
    }

    @Test func runsTheSeasonInOrderAndSurvivesARelaunch() async throws {
        let saver = FakeSaver()
        let queue = DownloadQueue(account: account, directory: dir, saver: saver, now: { t0 })
        await queue.enqueue([request(1), request(2), request(3)], origin: .season)
        try await settle(saver, saves: 2)
        #expect(await saver.saved == [key(1), key(2)])
        // enqueuing again changes nothing
        await queue.enqueue([request(1)], origin: .season)
        #expect(await queue.items().count == 3)

        // a relaunch reads the same queue
        let again = DownloadQueue(account: account, directory: dir, saver: saver, now: { t0 })
        #expect(await again.items().map(\.id) == [key(1), key(2), key(3)])
        #expect(await again.items().map(\.started) == [true, true, false])

        await saver.set(key(1), .done)
        await again.tick()
        try await settle(saver, saves: 3)
        #expect(await saver.saved == [key(1), key(2), key(3)])
        #expect(await again.items().map(\.id) == [key(2), key(3)])
    }

    @Test func aFailureWaitsItsBackoff() async throws {
        let saver = FakeSaver()
        let clock = Mutex(t0)
        let queue = DownloadQueue(account: account, directory: dir, saver: saver, now: { clock.withLock { $0 } })
        await queue.enqueue([request(1)], origin: .season)
        try await settle(saver, saves: 1)
        await saver.set(key(1), .failed, error: .http(503))
        await queue.tick()
        #expect(await queue.wakeAt() == t0.addingTimeInterval(30))
        #expect(await saver.retried.isEmpty)
        clock.withLock { $0 = t0.addingTimeInterval(31) }
        await queue.tick()
        try await Task.sleep(for: .milliseconds(30))
        #expect(await saver.retried == [key(1)])
    }

    /// The order that brought cancelled episodes back as failed rows: a save
    /// already launched completes after «Отменить загрузку сезона». The
    /// cancel must stop that save and wait for it before removing, so the
    /// late write is removed too. Event-driven: no sleeps decide the order.
    @Test func cancelSeasonOutlastsALateSave() async throws {
        let saver = GatedSaver()
        let queue = DownloadQueue(account: account, directory: dir, saver: saver, now: { t0 })
        await queue.enqueue([request(1)], origin: .season)
        while await saver.started.isEmpty { await Task.yield() }
        let returned = Mutex(false)
        let cancel = Task {
            await queue.cancelSeason(seriesId: 100, season: 1)
            returned.withLock { $0 = true }
        }
        // the launched save is told it is cancelled (an unfixed queue returns
        // from cancelSeason without telling it: the expectations below fail)
        while await !saver.sawCancel, !returned.withLock({ $0 }) { await Task.yield() }
        await saver.release()
        await cancel.value
        while await !saver.finished { await Task.yield() }
        #expect(await saver.sawCancel)
        #expect(await saver.entries.isEmpty)
        #expect(await saver.removed == [key(1)])
        #expect(await queue.items().isEmpty)
    }

    @Test func cancelSeasonDropsItsEpisodesButKeepsSavedOnes() async throws {
        let saver = FakeSaver()
        let queue = DownloadQueue(account: account, directory: dir, saver: saver, now: { t0 })
        await saver.put(entry(9, .done))
        await queue.enqueue([request(1), request(2), request(3), request(50, season: 2, no: 1)], origin: .season)
        try await settle(saver, saves: 2)
        await queue.cancelSeason(seriesId: 100, season: 1)
        try await Task.sleep(for: .milliseconds(30))
        #expect(Set(await saver.removed) == [key(1), key(2)])
        #expect(await saver.entries[key(9)] != nil) // saved before: stays
        let left = await queue.items().map(\.id)
        #expect(left == [key(50)])
    }

    @Test func smartDownloadsFetchTheNextAndDeleteOnlyTheirOwn() async throws {
        let saver = FakeSaver()
        let device = Mutex(t0)
        let server = Mutex(t0)
        let wifi = Mutex(false)
        let queue = DownloadQueue(account: account, directory: dir, saver: saver, now: { device.withLock { $0 } },
                                  serverNow: { server.withLock { $0 } }, onWiFi: { wifi.withLock { $0 } })
        var season = Season(id: 1, number: 1, title: "", episodes: [ep(1, no: 1, watched: true), ep(2, no: 2), ep(3, no: 3), ep(4, no: 4)])
        // episode 1 was saved by hand before
        await saver.put(entry(1, .done))
        await queue.setSmart(seriesId: 100, title: "Show", enabled: true, quality: "720")
        let plan = await queue.applySmart(seriesId: 100, seasons: [season])
        #expect(plan?.fetch.map(\.id) == [2, 3])
        #expect(await queue.items().map(\.origin) == [.smart, .smart])
        #expect(await queue.smart(seriesId: 100)?.fetched == [2, 3])
        // not on Wi-Fi: nothing starts
        try await Task.sleep(for: .milliseconds(30))
        #expect(await saver.saved.isEmpty)
        wifi.withLock { $0 = true }
        await queue.tick()
        try await settle(saver, saves: 2)
        #expect(await saver.saved == [key(2), key(3)])
        await saver.set(key(2), .done)
        await saver.set(key(3), .done)

        // episode 2 watched on the server; days later only it goes, never the hand-saved episode 1
        season.episodes[1].watched = true
        await queue.applySmart(seriesId: 100, seasons: [season])
        server.withLock { $0 = t0.addingTimeInterval(SmartSeries.grace + 1) }
        await queue.applySmart(seriesId: 100, seasons: [season])
        #expect(await saver.removed == [key(2)])
        // a device clock far ahead changes nothing: the grace is on the server's clock
        device.withLock { $0 = t0.addingTimeInterval(100 * SmartSeries.grace) }
        season.episodes[2].watched = true
        await queue.applySmart(seriesId: 100, seasons: [season])
        #expect(await saver.removed == [key(2)])
    }

    @Test func turningOnStartsAFreshGrace() async throws {
        let saver = FakeSaver()
        let server = Mutex(t0)
        let queue = DownloadQueue(account: account, directory: dir, saver: saver, serverNow: { server.withLock { $0 } })
        let season = Season(id: 1, number: 1, title: "", episodes: [ep(2, no: 2), ep(3, no: 3)])
        await queue.setSmart(seriesId: 100, title: "Show", enabled: true)
        await queue.applySmart(seriesId: 100, seasons: [season])
        try await settle(saver, saves: 2)
        await saver.set(key(2), .done)
        let watched = Season(id: 1, number: 1, title: "", episodes: [ep(2, no: 2, watched: true), ep(3, no: 3)])
        await queue.applySmart(seriesId: 100, seasons: [watched])
        #expect(await queue.smart(seriesId: 100)?.watchedSeen == [2: t0])
        // off forgets when it saw it watched
        await queue.setSmart(seriesId: 100, title: "Show", enabled: false)
        #expect(await queue.smart(seriesId: 100)?.watchedSeen == [:])
        // on again two days later: nothing goes at once
        server.withLock { $0 = t0.addingTimeInterval(2 * SmartSeries.grace) }
        await queue.setSmart(seriesId: 100, title: "Show", enabled: true)
        await queue.applySmart(seriesId: 100, seasons: [watched])
        #expect(await saver.removed.isEmpty)
        #expect(await queue.smart(seriesId: 100)?.watchedSeen == [2: t0.addingTimeInterval(2 * SmartSeries.grace)])
        server.withLock { $0 = t0.addingTimeInterval(3 * SmartSeries.grace) }
        await queue.applySmart(seriesId: 100, seasons: [watched])
        #expect(await saver.removed == [key(2)])
    }

    @Test func savingByHandTakesAnEpisodeAwayFromSmart() async throws {
        let saver = FakeSaver()
        let server = Mutex(t0)
        let queue = DownloadQueue(account: account, directory: dir, saver: saver, serverNow: { server.withLock { $0 } })
        await queue.setSmart(seriesId: 100, title: "Show", enabled: true)
        await queue.applySmart(seriesId: 100, seasons: [Season(id: 1, number: 1, title: "", episodes: [ep(2, no: 2), ep(3, no: 3)])])
        try await settle(saver, saves: 2)
        await saver.set(key(2), .done)
        await saver.set(key(3), .done)
        // «Скачать сезон» over episode 2, a single save of episode 3
        await queue.enqueue([request(2)], origin: .season)
        await queue.markManual(key(3))
        #expect(await queue.smart(seriesId: 100)?.fetched == [])
        let watched = [Season(id: 1, number: 1, title: "", episodes: [ep(2, no: 2, watched: true), ep(3, no: 3, watched: true)])]
        await queue.applySmart(seriesId: 100, seasons: watched)
        server.withLock { $0 = t0.addingTimeInterval(5 * SmartSeries.grace) }
        await queue.applySmart(seriesId: 100, seasons: watched)
        #expect(await saver.removed.isEmpty)
    }

    @Test func keepWorksForAnySavedEpisode() async throws {
        let saver = FakeSaver()
        let server = Mutex(t0)
        let queue = DownloadQueue(account: account, directory: dir, saver: saver, serverNow: { server.withLock { $0 } })
        await queue.setSmart(seriesId: 100, title: "Show", enabled: true)
        let season = [Season(id: 1, number: 1, title: "", episodes: [ep(2, no: 2)])]
        await queue.applySmart(seriesId: 100, seasons: season)
        try await settle(saver, saves: 1)
        await saver.set(key(2), .done)
        // an episode saved before season downloads (no group) can be kept too
        var plain = entry(7, .done)
        plain.group = nil
        await saver.put(plain)
        await queue.setKeep(7, keep: true)
        await queue.setKeep(2, keep: true)
        let watched = [Season(id: 1, number: 1, title: "", episodes: [ep(2, no: 2, watched: true)])]
        await queue.applySmart(seriesId: 100, seasons: watched)
        server.withLock { $0 = t0.addingTimeInterval(3 * SmartSeries.grace) }
        await queue.applySmart(seriesId: 100, seasons: watched)
        #expect(await saver.removed.isEmpty)
        #expect(await queue.kept() == [2, 7])
        await queue.setKeep(2, keep: false)
        #expect(!SmartDownloadPolicy.mayDelete(7, settings: await queue.smart(seriesId: 100), kept: await queue.kept()))
        #expect(SmartDownloadPolicy.mayDelete(2, settings: await queue.smart(seriesId: 100), kept: await queue.kept()))
    }

    @Test func smartFetchesOnlyWhatFits() async throws {
        let saver = FakeSaver()
        let queue = DownloadQueue(account: account, directory: dir, saver: saver)
        await queue.setSmart(seriesId: 100, title: "Show", enabled: true)
        let season = [Season(id: 1, number: 1, title: "", episodes: [ep(2, no: 2), ep(3, no: 3)])]
        await queue.applySmart(seriesId: 100, seasons: season) { requests in [(requests[0], Int64(1000))] }
        #expect(await queue.items().map(\.id) == [key(2)])
        #expect(await queue.items().first?.estimatedBytes == 1000)
        #expect(await queue.smart(seriesId: 100)?.fetched == [2])
    }

    @Test func aFullDeviceIsReported() async throws {
        let saver = FakeSaver()
        let queue = DownloadQueue(account: account, directory: dir, saver: saver)
        await queue.enqueue([request(1), request(2), request(3), request(50, season: 2, no: 1)], origin: .season)
        try await settle(saver, saves: 2)
        await saver.set(key(1), .failed, error: .noSpace)
        await queue.tick()
        #expect(await queue.noSpace() == [key(1)])
        #expect(await queue.items().map(\.id).contains(key(50)))
        #expect(!(await queue.items().map(\.id).contains(key(3))))
    }

    @Test func anUnreadableQueueIsKeptAside() async throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("{not json".utf8).write(to: dir.appending(path: "queue.json"))
        let queue = DownloadQueue(account: account, directory: dir, saver: FakeSaver())
        #expect(await queue.items().isEmpty)
        let bak = dir.appending(path: "queue.json.bak")
        #expect(try String(contentsOf: bak, encoding: .utf8) == "{not json")
    }

    /// A queue file that is there but cannot be read for now (protected data
    /// before the first unlock, no file descriptor left) stays where it is:
    /// nothing is written over it, and when it can be read the season is
    /// back, with what was asked for meanwhile after it.
    @Test func aQueueThatCannotBeReadStaysAndComesBack() async throws {
        for (n, error) in FlakyReader.passing.enumerated() {
            let dir = dir.appending(path: "\(n)", directoryHint: .isDirectory)
            let file = dir.appending(path: "queue.json")
            let saver = FakeSaver()
            await saver.setUnreadable(true) // nothing is launched: the queue only keeps
            let before = DownloadQueue(account: account, directory: dir, saver: saver, now: { t0 })
            await before.enqueue([request(1), request(2)], origin: .season)
            let bytes = try Data(contentsOf: file)
            let reader = FlakyReader(error)
            let queue = DownloadQueue(account: account, directory: dir, saver: saver, now: { t0 }, read: reader.read)
            #expect(await queue.items().isEmpty)
            await queue.enqueue([request(3)], origin: .season)
            #expect(await queue.items().map(\.id) == [key(3)])
            #expect(try Data(contentsOf: file) == bytes)
            #expect(!FileManager.default.fileExists(atPath: dir.appending(path: "queue.json.bak").path(percentEncoded: false)))
            reader.heal()
            #expect(await queue.items().map(\.id) == [key(1), key(2), key(3)])
            #expect(await queue.manual() == [1, 2, 3])
            // the next write holds all three
            await queue.markManual(key(3))
            let reopened = DownloadQueue(account: account, directory: dir, saver: saver, now: { t0 })
            #expect(await reopened.items().map(\.id) == [key(1), key(2), key(3)])
        }
    }

    @Test func savingTheSeasonClaimsEveryEpisodeOfIt() async throws {
        let saver = FakeSaver()
        let server = Mutex(t0)
        let queue = DownloadQueue(account: account, directory: dir, saver: saver, serverNow: { server.withLock { $0 } })
        await queue.setSmart(seriesId: 100, title: "Show", enabled: true)
        await queue.applySmart(seriesId: 100, seasons: [Season(id: 1, number: 1, title: "", episodes: [ep(2, no: 2), ep(3, no: 3)])])
        try await settle(saver, saves: 2)
        await saver.set(key(2), .done) // saved
        await saver.set(key(3), .failed, error: .other) // to be retried
        // «Скачать сезон 1»: nothing new to fetch, but every episode is the person's now
        await queue.markManual([key(2), key(3)])
        #expect(await queue.smart(seriesId: 100)?.fetched == [])
        #expect(await queue.items().allSatisfy { $0.origin == .season })
        #expect(await queue.manual() == [2, 3])
        await saver.set(key(3), .done)
        let watched = [Season(id: 1, number: 1, title: "", episodes: [ep(2, no: 2, watched: true), ep(3, no: 3, watched: true)])]
        await queue.applySmart(seriesId: 100, seasons: watched)
        server.withLock { $0 = t0.addingTimeInterval(9 * SmartSeries.grace) }
        await queue.applySmart(seriesId: 100, seasons: watched)
        #expect(await saver.removed.isEmpty)
    }

    @Test func aHandSaveDuringTheSmartCheckWins() async throws {
        let saver = FakeSaver()
        let queue = DownloadQueue(account: account, directory: dir, saver: saver)
        await queue.setSmart(seriesId: 100, title: "Show", enabled: true)
        let season = [Season(id: 1, number: 1, title: "", episodes: [ep(2, no: 2), ep(3, no: 3)])]
        // while the sizes are read, the person saves episode 2 by hand
        await queue.applySmart(seriesId: 100, seasons: season) { requests in
            await queue.markManual(key(2))
            return requests.map { ($0, Int64(10)) }
        }
        #expect(await queue.smart(seriesId: 100)?.fetched == [3])
        #expect(await queue.items().map(\.id) == [key(3)])
    }

    @Test func aHandClaimWinsOverALaterSmartFetch() async throws {
        let saver = FakeSaver()
        let queue = DownloadQueue(account: account, directory: dir, saver: saver)
        await queue.markManual(key(2)) // its save is on the way, no entry yet
        await queue.setSmart(seriesId: 100, title: "Show", enabled: true)
        await queue.applySmart(seriesId: 100, seasons: [Season(id: 1, number: 1, title: "", episodes: [ep(2, no: 2), ep(3, no: 3)])])
        #expect(await queue.smart(seriesId: 100)?.fetched == [3])
        #expect(await queue.items().map(\.id) == [key(3)])
    }

    @Test func oneQueuePerProfile() async throws {
        let queues = DownloadQueues()
        let other = ServerAccount(serverId: "srv-1", addresses: account.addresses, userId: 2, userName: "B", avatar: "grad-2")
        let made = Mutex(0)
        let a = queues.queue(for: account) {
            made.withLock { $0 += 1 }
            return DownloadQueue(account: account, directory: dir, saver: FakeSaver())
        }
        let again = queues.queue(for: account) {
            made.withLock { $0 += 1 }
            return DownloadQueue(account: account, directory: dir, saver: FakeSaver())
        }
        #expect(a === again)
        #expect(made.withLock { $0 } == 1)
        let otherDir = dir.appending(path: "other", directoryHint: .isDirectory)
        let b = queues.queue(for: other) { DownloadQueue(account: other, directory: otherDir, saver: FakeSaver()) }
        // «Удалить» other profiles: theirs stops and never writes into the deleted directory
        await queues.evict(keeping: account)
        await b.setKeep(1, keep: true)
        #expect(!FileManager.default.fileExists(atPath: otherDir.appending(path: "queue.json").path(percentEncoded: false)))
        let fresh = queues.queue(for: other) { DownloadQueue(account: other, directory: otherDir, saver: FakeSaver()) }
        #expect(fresh !== b)
    }

    @Test func anotherWritersHandClaimsAreKept() async throws {
        let saver = FakeSaver()
        let old = DownloadQueue(account: account, directory: dir, saver: saver)
        await old.setSmart(seriesId: 100, title: "Show", enabled: true)
        await old.applySmart(seriesId: 100, seasons: [Season(id: 1, number: 1, title: "", episodes: [ep(2, no: 2)])])
        #expect(await old.smart(seriesId: 100)?.fetched == [2])
        // a second writer claims episode 2 by hand
        let other = DownloadQueue(account: account, directory: dir, saver: saver)
        await other.markManual(key(2))
        // the first one writes again: the claim survives and ownership goes
        await old.setKeep(9, keep: true)
        #expect(await old.manual() == [2])
        #expect(await old.smart(seriesId: 100)?.fetched == [])
        let reread = DownloadQueue(account: account, directory: dir, saver: saver)
        #expect(await reread.manual() == [2])
        #expect(await reread.smart(seriesId: 100)?.fetched == [])
    }

    @Test func noDeletionsBeforeTheServerClockSynced() async throws {
        let saver = FakeSaver()
        let synced = Mutex<Date?>(nil)
        let queue = DownloadQueue(account: account, directory: dir, saver: saver, serverNow: { synced.withLock { $0 } })
        await queue.setSmart(seriesId: 100, title: "Show", enabled: true)
        await queue.applySmart(seriesId: 100, seasons: [Season(id: 1, number: 1, title: "", episodes: [ep(2, no: 2)])])
        try await settle(saver, saves: 1)
        await saver.set(key(2), .done)
        let watched = [Season(id: 1, number: 1, title: "", episodes: [ep(2, no: 2, watched: true)])]
        for _ in 0..<3 { await queue.applySmart(seriesId: 100, seasons: watched) }
        #expect(await queue.smart(seriesId: 100)?.watchedSeen == [:]) // no grace starts unsynced
        #expect(await saver.removed.isEmpty)
        synced.withLock { $0 = t0 }
        await queue.applySmart(seriesId: 100, seasons: watched)
        #expect(await queue.smart(seriesId: 100)?.watchedSeen == [2: t0])
        #expect(await saver.removed.isEmpty)
    }

    @Test func smartNeverTakesAnExistingCopy() async throws {
        let saver = FakeSaver()
        let queue = DownloadQueue(account: account, directory: dir, saver: saver)
        await queue.setSmart(seriesId: 100, title: "Show", enabled: true)
        // a copy saved before (no claim on it), and one still saving
        await saver.put(entry(2, .done))
        await saver.put(entry(3, .downloading))
        await queue.enqueue([request(2), request(3), request(4)], origin: .smart)
        #expect(await queue.items().map(\.id) == [key(4)])
        #expect(await queue.smart(seriesId: 100)?.fetched == [4])
    }

    @Test func claimsStayWhileTheManifestIsUnread() async throws {
        let saver = FakeSaver()
        let device = Mutex(t0)
        let queue = DownloadQueue(account: account, directory: dir, saver: saver, now: { device.withLock { $0 } })
        await queue.markManual(key(2))
        await queue.setSmart(seriesId: 100, title: "Show", enabled: true)
        await saver.setUnreadable(true)
        device.withLock { $0 = t0.addingTimeInterval(10 * DownloadQueue.claimHold) }
        let season = [Season(id: 1, number: 1, title: "", episodes: [ep(2, no: 2), ep(3, no: 3)])]
        #expect(await queue.applySmart(seriesId: 100, seasons: season) == nil)
        #expect(await queue.manual() == [2])
        #expect(await queue.items().isEmpty) // nothing fetched blind
        // read cleanly and the copy really is gone: now it lets go
        await saver.setUnreadable(false)
        await queue.applySmart(seriesId: 100, seasons: season)
        #expect(await queue.manual() == [])
    }

    @Test func anUnreadManifestDropsNothingFromTheQueue() async throws {
        let saver = FakeSaver()
        let queue = DownloadQueue(account: account, directory: dir, saver: saver)
        await queue.enqueue([request(1), request(2), request(3)], origin: .season)
        try await settle(saver, saves: 2)
        await saver.setUnreadable(true)
        await queue.tick()
        #expect(await queue.items().count == 3)
    }

}

@Suite struct ServerClockSyncTests {
    @Test func monotonicServerTimeNeedsASync() async {
        let up = Mutex<TimeInterval>(1000)
        let clock = ServerClock(defaults: UserDefaults(suiteName: UUID().uuidString)!, serverId: "s", uptime: { up.withLock { $0 } })
        #expect(await !clock.synced)
        #expect(await clock.monotonicServerNow() == nil)
        await clock.update(serverDate: t0, at: Date())
        #expect(await clock.synced)
        #expect(await clock.monotonicServerNow() == t0)
        // counted on uptime: the device's wall clock plays no part
        up.withLock { $0 = 1000 + 3600 }
        #expect(await clock.monotonicServerNow() == t0.addingTimeInterval(3600))
    }
}
