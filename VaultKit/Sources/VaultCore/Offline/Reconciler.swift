import Foundation
import os

/// What happens when the server answers again after a time offline:
/// 1. `GET /api/health`, and the server clock is updated from its `Date`.
/// 2. The queued progress, then the queued plays, are sent (each write
///    carries its source time corrected by the clock, so the server keeps
///    whichever write is newer, wherever it was made).
/// 3. Each saved item's detail JSON is fetched again. The server's «not found» (hidden from
///    the profile, or gone: the server does not say which) holds the copy at
///    once (`OfflineEntry.missing`: not listed, not playable); the files are
///    deleted only after `missingAnswers` of them in a row, on separate
///    runs, with `missingSpan` between the first and the last. An answer with
///    the page lets the copy go and replaces the stored JSON when it differs.
/// 3a. Each saved video's skip segments and next episode are fetched
///    again (`SavedPlaybackRefresh`: the server finds them after a while),
///    unless read in full in the last `reconcileInterval`.
/// 4. Each local resume point is compared with `GET /api/progress/{id}` in
///    server time: a newer server write (another device) replaces it. A
///    newer local one was already sent by step 2.
/// Steps 3 and 4 ask about `atOnce` entries at a time.
public struct Reconciler: Sendable {
    public let library: OfflineLibrary
    public let progress: ProgressSync
    public let plays: PlaySync
    static let atOnce = 4
    static let missingAnswers = 3
    /// A week: a server put back from an old backup, or a folder not mounted for some days, costs no saved copy.
    /// A held one takes only space.
    static let missingSpan: TimeInterval = 7 * 24 * 60 * 60
    private let log = Logger(subsystem: AppIdentifiers.logSubsystem, category: "reconcile")

    private let now: @Sendable () -> Date

    public init(library: OfflineLibrary, progress: ProgressSync, plays: PlaySync, now: @escaping @Sendable () -> Date = { Date() }) {
        self.library = library
        self.progress = progress
        self.plays = plays
        self.now = now
    }

    /// Returns false when the server still does not answer (nothing else is tried).
    @discardableResult
    public func backOnline(_ api: APIClient, _ account: ServerAccount) async -> Bool {
        // 1. health and the clock
        let address = await api.resolver.active()
        guard let (health, serverDate) = try? await APIClient.health(at: address, session: api.plainSession, timeout: 10) else { return false }
        // another server at the same address (another network): its answers say nothing about the saved items
        if let own = await api.resolver.serverId, own != health.serverId { return false }
        if let serverDate, let clock = api.clock { await clock.update(serverDate: serverDate, at: Date()) }

        // 2. the queues
        _ = await progress.flush(api, userId: account.userId)
        _ = await plays.flush(api)

        // 3. the details
        guard await each(library.entries().filter({ $0.state == .done }), { entry in
            let path = DownloadPlan.detailPath(entry.key)
            do {
                var req = URLRequest(url: await api.url(path))
                req.cachePolicy = .reloadIgnoringLocalCacheData
                req.setValue("application/json", forHTTPHeaderField: "Accept")
                let (data, _) = try await api.perform(req)
                await library.clearMissing(entry.key)
                guard let i = entry.assets.firstIndex(where: { $0.asset.localBase == "detail" }) else { return true }
                let transfer = TransferID(account: account.storageKey, key: entry.key, asset: i, path: "detail")
                try await library.write(data, for: transfer, contentType: "application/json")
            } catch APIError.notFound(.some) {
                // the server's own words; a bare 404 is a proxy's, or an older server's without this call
                let at = now()
                guard let missing = await library.noteMissing(entry.key, at: at) else { return true }
                if missing.count >= Self.missingAnswers, at.timeIntervalSince(missing.since) >= Self.missingSpan {
                    log.info("saved item \(entry.key.description, privacy: .public) is gone: removed")
                    await library.remove(entry.key)
                } else {
                    log.info("saved item \(entry.key.description, privacy: .public) not found (\(missing.count)): held")
                }
            } catch APIError.offline {
                return false
            } catch {
                log.error("detail of \(entry.key.description, privacy: .public) not refreshed: \(String(describing: error), privacy: .public)")
            }
            return true
        }) else { return false }

        // 3a. the skip segments and next episodes of the saved videos
        do {
            try await SavedPlaybackRefresh(library: library).refresh(api, olderThan: SavedPlaybackRefresh.reconcileInterval)
        } catch {
            return false
        }

        // 4. the resume points (a comic series: each volume's)
        return await each(library.entries()) { entry in
            do {
                if let local = entry.localProgress, let newer = try await newerOnServer(api, itemId: entry.key.id, than: local) {
                    await library.setLocalProgress(newer, for: entry.key)
                }
                for (volume, local) in (entry.volumeProgress ?? [:]).sorted(by: { $0.key < $1.key }) {
                    if let newer = try await newerOnServer(api, itemId: volume, than: local) {
                        await library.setVolumeProgress(newer, volumeId: volume, for: entry.key)
                    }
                }
            } catch APIError.offline {
                return false
            } catch {
                log.error("progress of \(entry.key.description, privacy: .public) not compared: \(String(describing: error), privacy: .public)")
            }
            return true
        }
    }

    /// Runs `body` for every entry, `atOnce` at a time. After one that returns false (the server is gone) no more
    /// are started, and the answer is false.
    private func each(_ entries: [OfflineEntry], _ body: @escaping @Sendable (OfflineEntry) async -> Bool) async -> Bool {
        await withTaskGroup(of: Bool.self) { group in
            var left = entries.makeIterator()
            for _ in 0..<Self.atOnce { if let entry = left.next() { group.addTask { await body(entry) } } }
            var all = true
            for await ok in group {
                all = all && ok
                if all, let entry = left.next() { group.addTask { await body(entry) } }
            }
            return all
        }
    }

    /// The server's position of `itemId` when it is newer than `local`
    /// (compared in server time), as a local resume point.
    private func newerOnServer(_ api: APIClient, itemId: Int64, than local: LocalProgress) async throws -> LocalProgress? {
        let server = try await api.progress(itemId: itemId)
        guard let updatedAt = server.updatedAt else { return nil }
        let localServerTime = await api.clock?.serverTime(for: local.at) ?? local.at
        guard updatedAt > localServerTime else { return nil }
        // «Непрочитанное» marked elsewhere (no place, the mark's time): a
        // saved book or volume keeps its place here (a video or audiobook
        // starts over, as the mark means). The server already ignores the
        // older place if it is still queued.
        if local.locator != nil, server.locator == nil, server.positionMs == 0, !server.finished { return nil }
        let at = await api.clock?.deviceTime(for: updatedAt) ?? updatedAt
        return LocalProgress(positionMs: server.positionMs, durationMs: server.durationMs,
                             locator: server.locator, fraction: server.fraction, at: at)
    }
}
