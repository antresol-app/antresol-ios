import Foundation
import os

/// A listen waiting in the local queue: the track and the device time it
/// was counted at.
public struct PendingPlay: Codable, Sendable, Hashable {
    public var trackId: Int64
    public var at: Date

    public init(trackId: Int64, at: Date) {
        self.trackId = trackId
        self.at = at
    }
}

/// The offline-safe queue of music plays of one account (server + profile
/// file). Every play is queued first and flushed right after, like the
/// progress queue; plays are never merged (two listens are two plays). At
/// send time `at` is turned into server time with `ServerClock`.
public actor PlaySync: FlushingQueue {
    public static let maxEntries = 500
    /// The server ignores older plays anyway.
    public static let maxAge: TimeInterval = 30 * 86400

    private let store: SyncQueueFile<PendingPlay>
    private let clock: ServerClock
    private var entries: [PendingPlay]
    /// The running flush (`FlushingQueue`).
    var gate = FlushGate<WholeQueue>()
    private let log = Logger(subsystem: AppIdentifiers.logSubsystem, category: "play-sync")

    public init(file: URL, clock: ServerClock, read: @escaping AtomicFile.Reader = { try AtomicFile.contents(of: $0) }) {
        store = SyncQueueFile(file: file, cap: Self.maxEntries, read: read)
        self.clock = clock
        entries = store.load()
    }

    /// `Application Support/Vault/Sync/<account.storageKey>/plays.json`.
    public static func file(for account: ServerAccount, in applicationSupport: URL) -> URL {
        applicationSupport.appending(path: "Vault/Sync/\(account.storageKey)/plays.json")
    }

    public static func defaultFile(for account: ServerAccount) -> URL {
        file(for: account, in: AppIdentifiers.applicationSupport)
    }

    public func pending() -> [PendingPlay] {
        restore()
        return entries
    }

    /// The file could not be read when the queue opened: once it can, its
    /// plays go back in, before the ones queued since (`ProgressSync.restore`).
    private func restore() {
        guard let saved = store.reload() else { return }
        entries = saved + entries
        if entries.count > Self.maxEntries { entries.removeFirst(entries.count - Self.maxEntries) }
    }

    /// Queues a play (oldest dropped beyond 500).
    public func record(trackId: Int64, at: Date) {
        entries.append(PendingPlay(trackId: trackId, at: at))
        if entries.count > Self.maxEntries { entries.removeFirst(entries.count - Self.maxEntries) }
        save()
    }

    /// The player counted a play: queue it, then flush (only queue it when
    /// the app knows the server is unreachable).
    @discardableResult
    public func report(trackId: Int64, at: Date, api: APIClient, offline: Bool = false) async -> FlushResult {
        record(trackId: trackId, at: at)
        guard !offline else { return FlushResult(sent: 0, dropped: 0, kept: entries.count, stopped: true) }
        return await flush(api)
    }

    /// Sends the queued plays, oldest first, classified by `SyncStatus`.
    public func flush(_ api: APIClient) async -> FlushResult {
        await flush(api, key: WholeQueue())
    }

    func pass(_ api: APIClient, _: WholeQueue) async -> FlushResult {
        restore()
        var sent = 0
        var dropped = 0
        var stopped = false
        var unreachable = false
        let now = Date()
        loop: for entry in entries.sorted(by: { $0.at < $1.at }) {
            guard entries.contains(entry) else { continue }
            if now.timeIntervalSince(entry.at) > Self.maxAge {
                settle(entry)
                dropped += 1
                continue
            }
            let at = await clock.serverTime(for: entry.at)
            let (status, failure) = await SyncStatus.of { try await api.recordPlay(trackId: entry.trackId, at: at) }
            switch status {
            case .settled:
                settle(entry)
                sent += 1
            case .dropped:
                settle(entry)
                dropped += 1
            case .kept:
                log.error("play of track \(entry.trackId, privacy: .public): server rejected (\(String(describing: failure), privacy: .public))")
            case .stop:
                log.info("play flush stopped: \(String(describing: failure), privacy: .public)")
                stopped = true
                unreachable = SyncStatus.isUnreachable(failure)
                break loop
            }
        }
        return FlushResult(sent: sent, dropped: dropped, kept: entries.count, stopped: stopped, unreachable: unreachable)
    }

    private func settle(_ entry: PendingPlay) {
        guard let i = entries.firstIndex(of: entry) else { return }
        entries.remove(at: i)
        save()
    }

    private func save() {
        restore()
        do {
            try store.save(entries)
        } catch {
            log.error("play queue not saved: \(String(describing: error), privacy: .public)")
        }
    }
}
