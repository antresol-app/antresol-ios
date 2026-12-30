import Foundation
import os

/// The outcome of one flush, for one profile.
public struct FlushResult: Sendable, Hashable {
    /// Accepted by the server (204; a stale write is accepted and ignored).
    public var sent: Int
    /// Settled without effect: the item is gone (404/410) or the write is
    /// older than 30 days.
    public var dropped: Int
    /// Still queued for this profile.
    public var kept: Int
    /// The flush stopped early: the server was unreachable or refused the
    /// session (offline, 401/403, 429, 5xx).
    public var stopped: Bool
    /// It stopped because the request never reached the server (no route, no
    /// answer in time). The caller that thought the server was there knows
    /// better now (`AppModel.consume`), so the probe and its retry start.
    public var unreachable: Bool

    public init(sent: Int, dropped: Int, kept: Int, stopped: Bool = false, unreachable: Bool = false) {
        self.sent = sent
        self.dropped = dropped
        self.kept = kept
        self.stopped = stopped
        self.unreachable = unreachable
    }
}

/// The offline-safe progress queue of one account (server + profile file).
/// Every position goes here first and is flushed right after, so online and
/// offline use one path. A queued write carries the device time it
/// describes; at send time it is turned into server time with
/// `ServerClock`, so the server's only-newer-wins rule orders it correctly
/// against writes made elsewhere while this device was away.
///
/// Played time. A player's write also carries what was played, per
/// sitting (`PlayedSpan`): the sitting goes on while the player's events
/// follow each other within `sittingGap`, and its span grows with each.
/// The queued write of an item keeps every span not yet sent, so an hour
/// watched offline reaches the server's statistics as an hour, on the days
/// it was watched; a span already sent is sent again with what it has grown
/// by, and the server credits only that.
public actor ProgressSync: FlushingQueue {
    public static let maxEntries = 200
    public static let maxAge: TimeInterval = 30 * 86400
    /// A pause longer than this starts a new sitting.
    public static let sittingGap: TimeInterval = 30
    /// The most spans one queued write keeps (the oldest go).
    public static let maxSpans = 100

    private struct ItemKey: Hashable {
        var itemId: Int64
        var userId: Int64
    }
    /// The sitting going on of each item (in memory: after a relaunch the
    /// next event starts a new one).
    private var sittings: [ItemKey: PlayedSpan] = [:]

    private let store: SyncQueueFile<PendingProgress>
    private let clock: ServerClock
    private var entries: [PendingProgress]
    /// The running flush of each profile (`FlushingQueue`).
    var gate = FlushGate<Int64>()
    /// Sees every write `record` keeps (the app keeps a saved item's local
    /// resume point next to the queue).
    private let observer: (@Sendable (PendingProgress) -> Void)?
    /// Passes over the queue so far (tests: no backlog of flushes).
    private(set) var passes = 0
    /// Tests: runs while a send waits for the corrected clock (the actor is
    /// free then, so a `discard` can land).
    private var clockWait: (@Sendable () async -> Void)?

    func setClockWait(_ wait: (@Sendable () async -> Void)?) {
        clockWait = wait
    }
    private let log = Logger(subsystem: AppIdentifiers.logSubsystem, category: "progress-sync")

    /// `observer` sees every write `record` keeps, as it keeps it.
    public init(file: URL, clock: ServerClock, observer: (@Sendable (PendingProgress) -> Void)? = nil,
                read: @escaping AtomicFile.Reader = { try AtomicFile.contents(of: $0) }) {
        store = SyncQueueFile(file: file, cap: Self.maxEntries, read: read)
        self.clock = clock
        self.observer = observer
        entries = store.load()
    }

    /// `Application Support/Vault/Sync/<account.storageKey>/progress.json`.
    public static func file(for account: ServerAccount, in applicationSupport: URL) -> URL {
        applicationSupport.appending(path: "Vault/Sync/\(account.storageKey)/progress.json")
    }

    /// The default location for `account`.
    public static func defaultFile(for account: ServerAccount) -> URL {
        file(for: account, in: AppIdentifiers.applicationSupport)
    }

    public func pending() -> [PendingProgress] {
        restore()
        return entries
    }

    /// The file could not be read when the queue opened (before the first
    /// unlock after a restart, an I/O error that passed): once it can, its
    /// writes go back in, before the ones queued since; a newer write of the
    /// same item replaces the file's.
    private func restore() {
        guard let saved = store.reload() else { return }
        entries = saved.filter { old in !entries.contains { $0.itemId == old.itemId && $0.userId == old.userId } } + entries
    }

    /// The one "where does it open" rule of every player and reader: this
    /// device's queued write of the item, when it is newer than the server's
    /// position (`serverAt`, its `updatedAt`; nil when the server has none or
    /// could not be asked), compared in server time. A position not sent yet
    /// is never replaced by an older one from the server. `match` picks the
    /// writes that carry what the caller needs (a timeline position, a locator).
    public func queuedNewer(itemId: Int64, userId: Int64, than serverAt: Date?,
                            where match: @Sendable (PendingProgress) -> Bool = { _ in true }) async -> PendingProgress? {
        guard let q = entries.first(where: { $0.itemId == itemId && $0.userId == userId && $0.holdsPosition && match($0) })
        else { return nil }
        guard let serverAt else { return q }
        return await clock.serverTime(for: q.at) > serverAt ? q : nil
    }

    /// Queues a write. One entry per (item, profile): the newest `at` wins.
    /// At most 200 entries; the oldest are dropped.
    /// The spans of the replaced write that the new one does not carry go
    /// on in it (not sent yet).
    public func record(_ entry: PendingProgress) {
        var entry = entry
        if let i = entries.firstIndex(where: { $0.itemId == entry.itemId && $0.userId == entry.userId }) {
            guard entry.at >= entries[i].at else { return }
            if let old = entries[i].played {
                let new = entry.played ?? []
                entry.played = Array((old.filter { o in !new.contains { $0.id == o.id } } + new).suffix(Self.maxSpans))
            }
            entries[i] = entry
        } else {
            entries.append(entry)
        }
        if entries.count > Self.maxEntries {
            entries.sort { $0.at < $1.at }
            entries.removeFirst(entries.count - Self.maxEntries)
        }
        save()
        observer?(entry)
    }

    /// The event's played time added to the item's sitting: the sitting as
    /// it stands now (empty: nothing played yet, measured all the same).
    private func sitting(_ event: ProgressEvent, itemId: Int64, userId: Int64) -> [PlayedSpan] {
        let key = ItemKey(itemId: itemId, userId: userId)
        var current = sittings[key]
        if event.playedMs > 0 {
            let from = event.playedFrom ?? event.at.addingTimeInterval(-Double(event.playedMs) / 1000)
            if var s = current, from.timeIntervalSince(s.to) <= Self.sittingGap, from >= s.from {
                s.to = max(s.to, event.at)
                s.ms += event.playedMs
                current = s
            } else {
                current = PlayedSpan(from: from, to: max(from, event.at), ms: event.playedMs)
            }
            sittings[key] = current
        }
        return current.map { [$0] } ?? []
    }

    /// Removes the item's queued writes: of one profile (`userId`; nil:
    /// every profile), made no later than `madeBy` (nil: all). After
    /// «Отметить как просмотренное»/«непросмотренное» succeeded the
    /// profile's writes from before the mark go (the server ignores them
    /// now, but they would still decide where the item opens here); a
    /// position recorded while the mark was on the wire stays. The played
    /// time such a write carries is not dropped: the write stays as a
    /// played-only one (`PendingProgress.playedOnly`), sent with the rest.
    public func discard(itemId: Int64, userId: Int64? = nil, madeBy: Date? = nil) {
        var changed = false
        entries = entries.compactMap { e in
            guard e.itemId == itemId, userId == nil || e.userId == userId, madeBy == nil || e.at <= madeBy! else { return e }
            changed = true
            guard e.played?.contains(where: { $0.ms > 0 }) == true else { return nil }
            var kept = e
            kept.playedOnly = true
            return kept
        }
        if changed { save() }
    }

    /// A player's event into the queue (and its file), nothing sent.
    public func record(_ event: ProgressEvent, itemId: Int64, userId: Int64) {
        record(PendingProgress(event: event, itemId: itemId, userId: userId, played: sitting(event, itemId: itemId, userId: userId)))
    }

    /// A player's event: record it, then flush. `offline`: the app knows the
    /// server is unreachable, so the write is only queued (the back-online
    /// flush sends it).
    @discardableResult
    public func report(_ event: ProgressEvent, itemId: Int64, userId: Int64, api: APIClient, offline: Bool = false) async -> FlushResult {
        record(event, itemId: itemId, userId: userId)
        guard !offline else { return FlushResult(sent: 0, dropped: 0, kept: entries.count { $0.userId == userId }, stopped: true) }
        return await flush(api, userId: userId)
    }

    /// Sends the profile's queued writes, oldest first.
    /// - 204: settled. 404/410: dropped. Older than 30 days: dropped unsent.
    /// - 400: kept (logged), the next one is tried.
    /// - 401/403, offline, 408/429/5xx: stop, keep the rest.
    ///
    /// While a flush of the profile runs, a new call joins it: when the
    /// running pass ends it makes one more pass (which picks up whatever was
    /// recorded meanwhile, e.g. the player's final position), unless the
    /// pass stopped (offline, timeout, 401…). A server that hangs therefore
    /// costs one request timeout, never a growing line of flushes.
    public func flush(_ api: APIClient, userId: Int64) async -> FlushResult {
        await flush(api, key: userId)
    }

    func pass(_ api: APIClient, _ userId: Int64) async -> FlushResult {
        passes += 1
        restore()
        var sent = 0
        var dropped = 0
        var stopped = false
        var unreachable = false
        let now = Date()
        let batch = entries.filter { $0.userId == userId }.sorted { $0.at < $1.at }
        loop: for entry in batch {
            // discarded or replaced while an earlier entry was on the wire:
            // the newer one goes on the next pass
            guard entries.contains(entry) else { continue }
            if now.timeIntervalSince(entry.at) > Self.maxAge {
                settle(entry)
                dropped += 1
                continue
            }
            if let clockWait { await clockWait() }
            let updatedAt = await clock.serverTime(for: entry.at)
            // discarded while the clock was asked: not sent at all
            guard entries.contains(entry) else { continue }
            let (status, failure) = await SyncStatus.of {
                try await api.saveProgress(itemId: entry.itemId, entry.body(updatedAt: updatedAt))
            }
            switch status {
            case .settled:
                settle(entry)
                sent += 1
            case .dropped:
                settle(entry)
                dropped += 1
            case .kept:
                log.error("progress for item \(entry.itemId, privacy: .public): server rejected (\(String(describing: failure), privacy: .public))")
            case .stop:
                log.info("progress flush stopped: \(String(describing: failure), privacy: .public)")
                stopped = true
                unreachable = SyncStatus.isUnreachable(failure)
                break loop
            }
        }
        return FlushResult(sent: sent, dropped: dropped, kept: entries.count { $0.userId == userId }, stopped: stopped,
                           unreachable: unreachable)
    }

    /// Removes `entry` unless a newer write for the item arrived while it
    /// was on the wire.
    private func settle(_ entry: PendingProgress) {
        guard let i = entries.firstIndex(where: { $0.itemId == entry.itemId && $0.userId == entry.userId }),
              entries[i] == entry
        else { return }
        entries.remove(at: i)
        save()
    }

    // MARK: file

    private func save() {
        restore()
        do {
            try store.save(entries)
        } catch {
            log.error("progress queue not saved: \(String(describing: error), privacy: .public)")
        }
    }
}
