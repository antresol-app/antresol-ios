import Foundation
import Network
import os
import Synchronization

/// What the season queue drives (the download engine; a fake in tests).
public protocol QueueSaving: Sendable {
    func save(_ request: DownloadRequest, account: ServerAccount) async
    func retry(_ key: DownloadKey, account: ServerAccount) async
    func remove(_ key: DownloadKey, account: ServerAccount) async
    /// The profile's entries; nil while its manifest could not be read (nothing is known for sure).
    func queueEntries(account: ServerAccount) async -> [OfflineEntry]?
}

extension DownloadEngine: QueueSaving {
    public func queueEntries(account: ServerAccount) async -> [OfflineEntry]? {
        let library = libraries.library(for: account)
        // reads a manifest that could not be read before again
        let entries = await library.entries()
        guard await library.manifestReadable else { return nil }
        return entries
    }
}

/// The season queue and smart downloads of one profile, kept in
/// `queue.json` next to its manifest so they survive a relaunch. Each
/// `tick()` applies `DownloadQueuePolicy.step` and hands the saves it
/// picks to the engine; the engine's own transfers (background session,
/// resume data, retries) do the rest.
public actor DownloadQueue {
    public nonisolated let account: ServerAccount
    private let saver: QueueSaving
    private let url: URL
    private let read: AtomicFile.Reader
    /// The file is there but could not be read: nothing is written over it.
    private var unread = false
    private let now: @Sendable () -> Date
    private let serverNow: @Sendable () async -> Date?
    private let onWiFi: @Sendable () -> Bool
    private var state: DownloadQueueState
    private var launching: Set<DownloadKey> = []
    /// The save or retry each launch runs, so a cancelled season can stop
    /// them and wait for them before it removes their entries.
    private var launches: [DownloadKey: Task<Void, Never>] = [:]
    private var wake: (at: Date, task: Task<Void, Never>)?
    private var ticking = false
    private var tickAgain = false
    /// Episodes given up because the device is full, since the last enqueue.
    private var full: Set<DownloadKey> = []
    /// Manual claims this queue let go of (a merge with the file must not bring them back).
    private var released: [Int64: Date] = [:]
    /// Evicted (its profile's files are deleted): it never writes again.
    private var invalidated = false
    private let log = Logger(subsystem: AppIdentifiers.logSubsystem, category: "download-queue")

    /// `directory`: the profile's offline directory (`OfflineLibrary.directory`).
    /// `now`: the device clock (backoffs); `serverNow`: this account's
    /// server clock, nil until it has synced (no smart deletions before),
    /// (`ServerClock`), which times the smart downloads' grace.
    public init(account: ServerAccount, directory: URL, saver: QueueSaving, now: @escaping @Sendable () -> Date = { Date() },
                serverNow: (@Sendable () async -> Date?)? = nil, onWiFi: @escaping @Sendable () -> Bool = { true },
                read: @escaping AtomicFile.Reader = { try AtomicFile.contents(of: $0) }) {
        self.account = account
        self.saver = saver
        self.now = now
        self.serverNow = serverNow ?? { now() }
        self.onWiFi = onWiFi
        self.read = read
        url = directory.appending(path: "queue.json")
        switch Self.load(url, read) {
        case .absent:
            state = DownloadQueueState()
        case .value(let saved):
            state = saved
        case .unread(let error):
            state = DownloadQueueState()
            unread = true
            log.error("download queue cannot be read now, left in place, nothing is written over it: \(String(describing: error), privacy: .public)")
        case .damaged(let error):
            state = DownloadQueueState()
            log.error("download queue does not decode, kept as queue.json.bak: \(String(describing: error), privacy: .public)")
        }
    }

    /// How long a hand claim outlives its episode's copy (a save just asked for
    /// may not have its entry yet).
    public static let claimHold: TimeInterval = 3600

    /// The smart downloads' check before fetching: of the requests asked, the
    /// ones that fit on the device (in order), with their expected size.
    public typealias Admit = @Sendable ([DownloadRequest]) async -> [(DownloadRequest, Int64?)]

    // MARK: reading

    public func items() -> [QueuedDownload] {
        restore()
        return state.items
    }

    public func smart() -> [SmartSeries] { state.smart }

    public func smart(seriesId: Int64) -> SmartSeries? {
        state.smart.first { $0.seriesId == seriesId }
    }

    /// «Оставить»: the kept episode ids.
    public func kept() -> Set<Int64> { state.kept }

    /// Episodes given up since the last enqueue because the device is full.
    public func noSpace() -> Set<DownloadKey> { full }

    /// Tests: when the queue looks again for a backoff.
    public func wakeAt() -> Date? { wake?.at }

    // MARK: actions

    /// Queues episodes, then starts what fits. An episode already queued
    /// stays where it is; asked for by hand (`.season`), it is no longer the
    /// smart downloads' (they never delete it).
    public func enqueue(_ requests: [DownloadRequest], origin: QueueOrigin, estimates: [DownloadKey: Int64] = [:]) async {
        // smart downloads never take an episode that already has a copy (or a save under way)
        var existing: Set<DownloadKey> = []
        if origin == .smart {
            guard let entries = await saver.queueEntries(account: account) else { return }
            existing = Set(entries.map(\.key))
        }
        let at = now()
        full = []
        for r in requests {
            if origin == .season { claimManual(r.key) }
            if let i = state.items.firstIndex(where: { $0.request.key == r.key }) {
                if origin == .season { state.items[i].origin = .season }
                continue
            }
            // asked for by hand (maybe while the smart check was running): never the smart downloads'
            if origin == .smart, state.manual[r.key.id] != nil || existing.contains(r.key) { continue }
            state.items.append(QueuedDownload(request: r, origin: origin, addedAt: at, estimatedBytes: estimates[r.key]))
            if origin == .smart, let series = r.group?.seriesId, let i = state.smart.firstIndex(where: { $0.seriesId == series }) {
                state.smart[i].fetched.insert(r.key.id)
            }
        }
        save()
        await tick()
    }

    /// Saved by hand (one episode, or any episode of a season the person
    /// saves, already saved, queued or retried): the smart downloads never
    /// delete it, and a smart fetch running meanwhile does not take it back.
    public func markManual(_ keys: [DownloadKey]) {
        for key in keys {
            claimManual(key)
            if let i = state.items.firstIndex(where: { $0.request.key == key }) { state.items[i].origin = .season }
        }
        save()
    }

    public func markManual(_ key: DownloadKey) { markManual([key]) }

    /// Episodes claimed by hand.
    public func manual() -> Set<Int64> { Set(state.manual.keys) }

    /// Stops for good (`DownloadQueues.evict`): no more ticks or writes.
    public func invalidate() {
        invalidated = true
        wake?.task.cancel()
        wake = nil
    }

    private func claimManual(_ key: DownloadKey) {
        guard key.kind == .episode else { return }
        state.manual[key.id] = now()
        released[key.id] = nil
        for i in state.smart.indices {
            state.smart[i].fetched.remove(key.id)
            state.smart[i].watchedSeen[key.id] = nil
        }
    }

    /// Forgets a queued episode (its save is cancelled by the caller).
    public func forget(_ key: DownloadKey) {
        state.items.removeAll { $0.request.key == key }
        save()
    }

    /// «Отменить загрузку сезона»: drops the season's queued episodes and
    /// removes the ones not saved yet (saved episodes stay).
    public func cancelSeason(seriesId: Int64, season: Int) async {
        func inSeason(_ g: EpisodeGroup?) -> Bool { g?.seriesId == seriesId && g?.season == season }
        let dropped = Set(state.items.filter { inSeason($0.request.group) }.map(\.id))
        state.items.removeAll { inSeason($0.request.group) }
        save()
        // a save or retry already launched for the season is cancelled and
        // waited for first: one that finished after the removal below would
        // bring its episode back (as a failed row once its transfer fails)
        let running = launches.filter { dropped.contains($0.key) }.map(\.value)
        for task in running { task.cancel() }
        for task in running { await task.value }
        for entry in await saver.queueEntries(account: account) ?? [] where inSeason(entry.group) && entry.state != .done {
            await saver.remove(entry.key, account: account)
        }
        await tick()
    }

    /// «Следующие серии автоматически» on or off. Off forgets its queued
    /// episodes and when it saw episodes watched; on starts every grace
    /// afresh, so nothing is deleted the moment it is turned on.
    public func setSmart(seriesId: Int64, title: String, enabled: Bool, quality: String? = nil) async {
        if let i = state.smart.firstIndex(where: { $0.seriesId == seriesId }) {
            state.smart[i].enabled = enabled
            state.smart[i].seriesTitle = title
            state.smart[i].watchedSeen = [:]
            if let quality { state.smart[i].quality = quality }
        } else if enabled {
            state.smart.append(SmartSeries(seriesId: seriesId, seriesTitle: title, quality: quality ?? "auto"))
        }
        if !enabled {
            state.items.removeAll { $0.origin == .smart && $0.request.group?.seriesId == seriesId && !$0.started }
        }
        save()
        await tick()
    }

    /// «Оставить» / «Не оставлять» on any saved episode.
    public func setKeep(_ episodeId: Int64, keep: Bool) {
        if keep { state.kept.insert(episodeId) } else { state.kept.remove(episodeId) }
        save()
    }

    /// Applies the smart policy to a series' current episodes: deletes its own
    /// copies past their grace, queues the next ones that `admit` lets in
    /// (they start on Wi-Fi).
    @discardableResult
    public func applySmart(seriesId: Int64, seasons: [Season], admit: Admit? = nil) async -> SmartDownloadPolicy.Plan? {
        guard let i = state.smart.firstIndex(where: { $0.seriesId == seriesId }), state.smart[i].enabled else { return nil }
        let at = await serverNow()
        // an unread manifest says nothing: no claim lets go, nothing is fetched or deleted blind
        guard let entries = await saver.queueEntries(account: account) else { return nil }
        let saved = Dictionary(entries.filter { $0.key.kind == .episode }.map { ($0.key.id, $0) }, uniquingKeysWith: { a, _ in a })
        let queued = Set(state.items.filter { $0.request.key.kind == .episode }.map(\.request.key.id))
        guard let j = state.smart.firstIndex(where: { $0.seriesId == seriesId }), state.smart[j].enabled else { return nil }
        // its own copies that were removed (by hand, or never finished) are no longer its
        state.smart[j].fetched = state.smart[j].fetched.filter { saved[$0] != nil || queued.contains($0) }
        state.kept = state.kept.filter { saved[$0] != nil }
        // a hand claim whose episode is gone (removed) lets go after a while
        let device = now()
        for (id, claimed) in state.manual where saved[id] == nil && !queued.contains(id)
            && device.timeIntervalSince(claimed) > DownloadQueue.claimHold {
            state.manual[id] = nil
            released[id] = claimed
        }
        let settings = state.smart[j]
        var plan = SmartDownloadPolicy.plan(episodes: SmartDownloadPolicy.order(seasons), settings: settings, kept: state.kept,
                                            saved: saved, queued: queued, now: at ?? device)
        if at == nil {
            // the server's clock has not synced: no grace starts or ends
            plan.delete = []
            plan.watchedSeen = settings.watchedSeen
        }
        state.smart[j].watchedSeen = plan.watchedSeen
        save()
        for key in plan.delete {
            // the person may have kept it, or the switch gone off, since the plan was made
            guard SmartDownloadPolicy.mayDelete(key.id, settings: smart(seriesId: seriesId), kept: state.kept) else { continue }
            log.info("smart download: removing watched \(key.description, privacy: .public)")
            await saver.remove(key, account: account)
        }
        var requests = plan.fetch.map {
            DownloadRequest.episode($0, seriesId: seriesId, seriesTitle: settings.seriesTitle, quality: settings.quality)
        }
        var estimates: [DownloadKey: Int64] = [:]
        if let admit, !requests.isEmpty {
            let admitted = await admit(requests)
            requests = admitted.map(\.0)
            for (r, size) in admitted { if let size { estimates[r.key] = size } }
        }
        if requests.isEmpty {
            await tick()
        } else {
            await enqueue(requests, origin: .smart, estimates: estimates)
        }
        return plan
    }

    // MARK: running

    /// One pass of the policy; a pass asked for meanwhile runs after it.
    public func tick() async {
        if ticking {
            tickAgain = true
            return
        }
        ticking = true
        defer { ticking = false }
        restore()
        repeat {
            tickAgain = false
            // an unread manifest: nothing is dropped as removed
            guard let entries = await saver.queueEntries(account: account) else { return }
            let map = Dictionary(entries.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
            guard !invalidated else { return }
            let step = DownloadQueuePolicy.step(state.items, entries: map, launching: launching, now: now(), onWiFi: onWiFi())
            if !step.noSpace.isEmpty {
                full.formUnion(step.noSpace)
                log.error("download queue: no room on the device for \(step.noSpace.count) episode(s)")
            }
            if step.items != state.items {
                state.items = step.items
                save()
            }
            for action in step.actions { launch(action) }
            schedule(step.wakeAt)
        } while tickAgain
    }

    private func launch(_ action: DownloadQueuePolicy.Action) {
        let saver = saver
        let account = account
        let key: DownloadKey
        switch action {
        case .save(let r): key = r.key
        case .retry(let k): key = k
        }
        launching.insert(key)
        launches[key] = Task {
            switch action {
            case .save(let request): await saver.save(request, account: account)
            case .retry(let key): await saver.retry(key, account: account)
            }
            await self.launched(key)
        }
    }

    private func launched(_ key: DownloadKey) async {
        launching.remove(key)
        launches[key] = nil
        await tick()
    }

    private func schedule(_ at: Date?) {
        guard let at else {
            wake?.task.cancel()
            wake = nil
            return
        }
        if let wake, wake.at <= at { return }
        wake?.task.cancel()
        let delay = max(0, at.timeIntervalSince(now()))
        wake = (at, Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            await self?.woke()
        })
    }

    private func woke() async {
        wake = nil
        await tick()
    }

    // MARK: file

    /// The saved queue (`AtomicFile.Stored`): a file that does not decode is
    /// kept aside as `queue.json.bak`; one that cannot be read stays where
    /// it is, and the queue starts empty and writes nothing until it can.
    private static func load(_ url: URL, _ read: AtomicFile.Reader) -> AtomicFile.Stored<DownloadQueueState> {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        return AtomicFile.load(url, aside: "bak", read: read) { try decoder.decode(DownloadQueueState.self, from: $0) }
    }

    /// The file could not be read when the queue opened: once it can, the
    /// saved queue comes back, with what was asked for since on top (a new
    /// episode after the saved ones, a series' newer smart setting, the
    /// claims and «Оставить» of both).
    private func restore() {
        guard unread else { return }
        switch Self.load(url, read) {
        case .unread:
            return
        case .absent, .damaged:
            unread = false
        case .value(var saved):
            unread = false
            for item in state.items where !saved.items.contains(where: { $0.request.key == item.request.key }) { saved.items.append(item) }
            for series in state.smart {
                if let i = saved.smart.firstIndex(where: { $0.seriesId == series.seriesId }) { saved.smart[i] = series } else { saved.smart.append(series) }
            }
            saved.kept.formUnion(state.kept)
            saved.manual.merge(state.manual) { max($0, $1) }
            state = saved
        }
    }

    /// Writes the queue. Hand claims in the file that this queue does not
    /// know (another writer) are merged in first: a manual claim always wins.
    private func save() {
        guard !invalidated else { return }
        restore()
        guard !unread else {
            log.error("download queue not saved: the file cannot be read yet")
            return
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        if let data = try? Data(contentsOf: url), let disk = try? decoder.decode(DownloadQueueState.self, from: data) {
            for (id, claimed) in disk.manual where state.manual[id] == nil {
                if let gone = released[id], gone >= claimed { continue }
                state.manual[id] = claimed
            }
        }
        for i in state.smart.indices {
            state.smart[i].fetched.subtract(state.manual.keys)
            for id in state.manual.keys { state.smart[i].watchedSeen[id] = nil }
        }
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            encoder.dateEncodingStrategy = .millisecondsSince1970
            try AtomicFile.write(try encoder.encode(state), to: url, permissions: 0o600)
            try AtomicFile.excludeFromBackup(url)
        } catch {
            log.error("download queue not saved: \(String(describing: error), privacy: .public)")
        }
    }
}

/// Whether the device is on Wi-Fi (or wired): a satisfied path that is not
/// expensive. Smart downloads start only then.
public final class WiFiMonitor: Sendable {
    private let state = Mutex(false)
    private let monitor = NWPathMonitor()
    private let changed = Mutex<(@Sendable (Bool) -> Void)?>(nil)

    public init() {
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            let on = path.status == .satisfied && !path.isExpensive
            let was = self.state.withLock { s in
                defer { s = on }
                return s
            }
            if was != on { self.changed.withLock { $0 }?(on) }
        }
        monitor.start(queue: DispatchQueue(label: "vault.wifi"))
    }

    deinit { monitor.cancel() }

    public var isOnWiFi: Bool { state.withLock { $0 } }

    /// Called on each change (from the monitor's queue).
    public func onChange(_ f: @escaping @Sendable (Bool) -> Void) {
        changed.withLock { $0 = f }
    }
}

/// One `DownloadQueue` per profile for the whole process (two actors on one
/// `queue.json` would overwrite each other's ownership). The download
/// engine holds it.
public final class DownloadQueues: Sendable {
    private let queues = Mutex<[String: DownloadQueue]>([:])

    public init() {}

    /// The profile's queue; `make` runs only for the first ask.
    public func queue(for account: ServerAccount, make: () -> DownloadQueue) -> DownloadQueue {
        queues.withLock { all in
            if let q = all[account.storageKey] { return q }
            let q = make()
            all[account.storageKey] = q
            return q
        }
    }

    /// The profile's queue if one was made (by its `storageKey`).
    public func existing(for storageKey: String) -> DownloadQueue? {
        queues.withLock { $0[storageKey] }
    }

    /// The other profiles' queues stop and are forgotten (their files are being deleted).
    public func evict(keeping account: ServerAccount) async {
        let gone = queues.withLock { all in
            let others = all.filter { $0.key != account.storageKey }
            for key in others.keys { all[key] = nil }
            return Array(others.values)
        }
        for q in gone { await q.invalidate() }
    }
}
