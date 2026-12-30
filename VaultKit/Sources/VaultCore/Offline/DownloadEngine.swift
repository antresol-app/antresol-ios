import Foundation
import os

/// Saves items for offline use: plans the files, runs them through the
/// background transport and keeps every profile's `OfflineLibrary` up to
/// date. The transport's events are consumed in order by one task.
///
/// - Requests carry `Authorization: Bearer` (the transfer's account token)
///   only for that account's active address; any other host gets none.
/// - A transfer from a plain-http address of the server starts only after that
///   address answered as this server: until then the entry stays `.downloading`
///   and starts when the server is found again (`addressChanged`, `resumeHeld`).
/// - At most 2 transfers per host; transcoded assets one at a time.
/// - 2xx: the file is adopted (named by `Content-Type`). Other statuses never
///   become media: 503/429 wait for `Retry-After` (2 s by default, 10 tries),
///   a 401 restarts once without resume data with the current token, a
///   device copy that is gone (404/409) is prepared again, anything else
///   fails the entry with `.http(status)`.
/// - A failed transfer keeps its resume data when the asset is resumable (the
///   retry asks for the rest with a Range); a transcode restarts from zero; a
///   force quit marks the entry interrupted. Failures are retried after 2 s,
///   4 s, 8 s… (`retryDelay`, at most `maxRetryDelay`), 10 tries.
/// - Every wait before a retry (a failure, 503/429) is the background
///   session's own (`earliestBeginDate`), not a timer in the process: iOS
///   suspends the app right after a background wake, and a timer of its own
///   would not fire until the person opened the app again.
/// - `reattach()` maps a relaunched session's tasks back to the entries
///   from their descriptions alone.
/// - A task's address and its «only on Wi-Fi» rule are fixed when it is made.
///   When the server's active address has changed (and held for
///   `addressSettleDelay`) or the rule has, the running transfers made for the
///   other one are stopped and go on from the bytes they have (`reissue`).
public actor DownloadEngine {
    /// `UserDefaults` key: «Загружать только по Wi-Fi» (default on).
    public static let wifiOnlyKey = "vault.downloads.wifiOnly"
    /// Room kept free on the device beyond a download's expected size.
    public static let reserveBytes: Int64 = 512 << 20
    public static let maxTries = 10
    /// The longest wait before a failed transfer is tried again.
    public static let maxRetryDelay: TimeInterval = 300
    public static let maxPerHost = 2
    /// A sidecar without its file is left alone this long (the move may be under way).
    static let sidecarGrace: TimeInterval = 60

    public nonisolated let libraries: OfflineLibraries
    /// The season queues, one per profile.
    public nonisolated let queues = DownloadQueues()
    private let transport: BackgroundTransport
    private let tokens: TokenStore
    private let accounts: @Sendable () -> [ServerAccount]
    private let defaults: UserDefaults
    private let session: URLSession
    private let plainSession: URLSession
    private let makePreparer: @Sendable (APIClient) -> CopyPreparing
    private let capacity: @Sendable (URL) -> Int64?
    private let failureRetryDelay: Duration
    private let reattachDelay: Duration
    private let addressSettleDelay: Duration

    private struct Running {
        var transfer: TransferID
        var host: String
        var transcodes: Bool
        /// The server's address the task was made for (nil: a file of another host, or not known)
        /// and its network rule (nil: not known).
        var base: URL?
        var allowsCellular: Bool?
        /// The asset's byte count when the task started: a failure past it made progress.
        var startBytes: Int64 = 0
    }

    private struct EntryRef: Hashable {
        var account: String
        var key: DownloadKey
    }

    private var resolvers: [String: AddressResolver] = [:]
    private var running: [Int: Running] = [:]
    /// `running` holds the session's tasks: nothing starts before (`reattach`), it might be running already.
    private var mapped: Bool
    /// Accounts whose manifest could not be read when their `.incoming` was looked at: the files there wait for it.
    private var unadopted: Set<String> = []
    /// Accounts with transfers not started because no address answered as their server.
    private var unproved: Set<String> = []
    /// Running tasks being stopped to go on at another address or by another network rule (`reissue`).
    private var moving: Set<Int> = []
    /// The look at the running transfers after an address change.
    private var settling: Task<Void, Never>?
    /// Assets that must not start now: waiting for a new device copy, or for a failure to be written down.
    private var waiting: Set<TransferID> = []
    /// Assets to retry, with the time before which their next transfer must not begin
    /// (handed to the background session as the task's `earliestBeginDate`).
    private var notBefore: [TransferID: Date] = [:]
    /// Saves started over by `retry` that have not returned yet (a second retry meanwhile does nothing).
    private var restarting: Set<EntryRef> = []
    /// Bumped by `remove`: a save still fetching its detail (no task to cancel yet) sees it
    /// and stops before it writes the entry back or asks the server for a copy.
    private var removals: [EntryRef: Int] = [:]
    /// Tasks this engine cancelled (a failed entry, remove): their failure is expected.
    private var cancelled: Set<Int> = []
    /// Assets that already restarted once after a 401.
    private var authRetried: Set<TransferID> = []
    private var preparing: [EntryRef: Task<Void, Never>] = [:]
    /// Device copies being prepared again (a `/file` 404/409), off the event consumer.
    private var repreparing: [TransferID: Task<Void, Never>] = [:]
    /// Told of each save's device-copy preparation (the system's background-task UI).
    private var preparationObserver: PreparationObserver?
    /// The system's completion handler of an iOS background launch, with
    /// the token of its timeout.
    private var eventsCompletion: (handler: @Sendable () -> Void, token: UUID)?
    /// A handler that no delivery claims is called after this long anyway.
    private let completionTimeout: TimeInterval
    /// `.allEventsDelivered` was handled before the handler arrived.
    /// When, if it is still the latest batch: a transfer event after it starts
    /// a new batch (the flag is then stale), and so does `deliveryGrace`.
    private var deliveredAt: Date?
    private let deliveryGrace: TimeInterval
    #if DEBUG
    /// Tests: a delivered launch is waiting for its handler.
    var eventsDeliveredPending: Bool { deliveredAt != nil }
    #endif
    private var consumer: Task<Void, Never>?
    /// Called (each in a task of its own) when an entry finished or stopped.
    private var observers: [@Sendable () async -> Void] = []
    private var pumping = false
    private var pumpAgain = false
    private let log = Logger(subsystem: AppIdentifiers.logSubsystem, category: "downloads")

    /// `reattaches`: the owner calls `reattach()`; nothing is started before it has seen the session's tasks.
    public init(transport: BackgroundTransport, libraries: OfflineLibraries, tokens: TokenStore,
                accounts: @escaping @Sendable () -> [ServerAccount], defaults: UserDefaults,
                session: URLSession = .vault, plainSession: URLSession = .ephemeralNoCredentials,
                makePreparer: (@Sendable (APIClient) -> CopyPreparing)? = nil,
                capacity: @escaping @Sendable (URL) -> Int64? = DownloadEngine.availableCapacity,
                failureRetryDelay: Duration = .seconds(2), reattachDelay: Duration = .seconds(1),
                addressSettleDelay: Duration = .seconds(3), reattaches: Bool = false,
                deliveryGrace: TimeInterval = 30, completionTimeout: TimeInterval = 30) {
        self.transport = transport
        self.libraries = libraries
        self.tokens = tokens
        self.accounts = accounts
        self.defaults = defaults
        self.session = session
        self.plainSession = plainSession
        self.makePreparer = makePreparer ?? { DeviceCopyPreparer(api: $0) }
        self.capacity = capacity
        self.failureRetryDelay = failureRetryDelay
        self.reattachDelay = reattachDelay
        self.addressSettleDelay = addressSettleDelay
        mapped = !reattaches
        self.deliveryGrace = deliveryGrace
        self.completionTimeout = completionTimeout
    }

    /// The app's engine: the background session `AppIdentifiers.downloadsSession`,
    /// the accounts of `AccountStore`, files under `Application Support/Vault/Offline`.
    /// It starts nothing before `reattach()`.
    public static func makeDefault(defaults: UserDefaults, tokens: TokenStore = TokenStores.platformDefault()) -> DownloadEngine {
        let libraries = OfflineLibraries()
        let transport = URLSessionTransport(configuration: URLSessionTransport.backgroundConfiguration(), incomingRoot: libraries.root)
        let store = AccountStore(defaults: defaults)
        return DownloadEngine(transport: transport, libraries: libraries, tokens: tokens, accounts: { store.accounts }, defaults: defaults,
                              reattaches: true)
    }

    /// `volumeAvailableCapacityForImportantUsage` of the volume holding `url`.
    public static let availableCapacity: @Sendable (URL) -> Int64? = { url in
        var probe = url
        while !FileManager.default.fileExists(atPath: probe.path(percentEncoded: false)), probe.pathComponents.count > 1 {
            probe = probe.deletingLastPathComponent()
        }
        return (try? probe.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage
    }

    // MARK: lifecycle

    /// Starts consuming the transport's events (idempotent).
    public func start() {
        guard consumer == nil else { return }
        let events = transport.events
        consumer = Task {
            for await event in events { await self.handle(event) }
        }
    }

    /// On launch: maps the session's live tasks back to their entries (from
    /// the task descriptions only), cancels tasks nobody owns any more, then
    /// starts what is left to do. The start waits `reattachDelay`, so the
    /// failures a relaunch delivers first (a force quit) are seen before.
    public func reattach() async {
        mapped = false
        // before the consumer starts: files whose `.finished` was never handled (the
        // app was suspended or killed) are adopted, not downloaded again
        await adoptOrphans()
        // before the consumer starts too: what a relaunch delivered already makes the engine start what
        // is left to do, and the live tasks must be known by then
        for task in await transport.allTasks() {
            let transfer = TransferID(description: task.description), owner = transfer.flatMap { account($0.account) }
            if let transfer, let owner, await libraries.library(for: owner).isUnread() {
                // what is saved is not known yet: the task goes on, and `finished` matches it to its entry
                running[task.id] = Running(transfer: transfer, host: task.url?.host() ?? "", transcodes: false, allowsCellular: task.allowsCellular)
                continue
            }
            guard let transfer, let account = owner,
                  let entry = await libraries.library(for: account).entry(transfer.key),
                  entry.assets.indices.contains(transfer.asset), !entry.assets[transfer.asset].finished
            else {
                // its failure is expected: it must not start a new batch (see `deliveredAt`)
                cancelled.insert(task.id)
                _ = await transport.cancel(task.id, produceResumeData: false)
                continue
            }
            let asset = entry.assets[transfer.asset].asset
            let made: URL
            if let url = task.url { made = url } else { made = await Self.url(for: asset, base: resolver(for: account).active()) }
            running[task.id] = Running(transfer: transfer, host: made.host() ?? "", transcodes: asset.transcodes,
                                       base: Self.isAbsolute(asset.remotePath) ? nil : task.url, allowsCellular: task.allowsCellular,
                                       startBytes: entry.assets[transfer.asset].doneBytes)
        }
        mapped = true
        start()
        // a save that was still fetching its detail or waiting for a device copy died with
        // the process (iOS ends a suspended app whenever it needs the memory): it is shown as
        // interrupted and started over on its own (the server gives the same copy again), so a
        // copy made while the app was gone is still downloaded
        var restart: [(ServerAccount, DownloadKey)] = []
        for account in accounts() {
            let library = libraries.library(for: account)
            for var entry in await library.entries() where entry.state == .queued || entry.state == .preparing {
                guard preparing[EntryRef(account: account.storageKey, key: entry.key)] == nil else { continue }
                entry.state = .interrupted
                await library.upsert(entry)
                restart.append((account, entry.key))
            }
        }
        let delay = reattachDelay
        Task {
            try? await Task.sleep(for: delay)
            // tasks of an earlier run: for the address and the network rule of then
            self.addressChanged()
            await self.pump()
            for (account, key) in restart { await self.retry(key, account: account) }
        }
    }

    /// The completion handler of an iOS background launch. It is called on
    /// the main queue once the engine has handled `.allEventsDelivered`, i.e.
    /// after every file of the launch is adopted, or at once when that has
    /// already happened (the session may finish before the app delegate
    /// hands the handler over).
    ///
    /// A handler is never dropped: one still waiting from an earlier wake is
    /// called before it is replaced, and one that no delivery claims within
    /// `completionTimeout` (its delivery was consumed before it arrived) is
    /// called then.
    public func setEventsCompletion(_ handler: @escaping @Sendable () -> Void) {
        if let old = eventsCompletion {
            eventsCompletion = nil
            DispatchQueue.main.async { old.handler() }
        }
        if let at = deliveredAt, Date().timeIntervalSince(at) < deliveryGrace {
            // this wake's events are all handled already
            deliveredAt = nil
            DispatchQueue.main.async { handler() }
        } else {
            // the wake's `.allEventsDelivered` is still to come
            deliveredAt = nil
            let token = UUID()
            eventsCompletion = (handler, token)
            let timeout = completionTimeout
            Task {
                try? await Task.sleep(for: .seconds(timeout))
                await self.completionTimedOut(token)
            }
        }
    }

    private func completionTimedOut(_ token: UUID) {
        guard let waiting = eventsCompletion, waiting.token == token else { return }
        eventsCompletion = nil
        log.info("background completion handler called without its delivery")
        DispatchQueue.main.async { waiting.handler() }
    }

    /// Adopts the downloaded files left in each account's `.incoming` (with
    /// the transport's sidecar telling which asset and status they are) and
    /// deletes everything else there. While the account's manifest, or a
    /// sidecar, is there but cannot be read (a locked device), the files stay
    /// (`pump` and `resumeHeld` come back to them once the manifest can be read).
    func adoptOrphans() async {
        for account in accounts() { await adoptOrphans(of: account) }
    }

    /// The files that waited for the account's manifest, once it can be read. One caller takes them, so no file is
    /// removed while another one still unpacks it.
    private func adoptHeld(of account: ServerAccount) async {
        guard unadopted.contains(account.storageKey), await !libraries.library(for: account).isUnread(),
              unadopted.remove(account.storageKey) != nil else { return }
        await adoptOrphans(of: account)
    }

    private func adoptOrphans(of account: ServerAccount) async {
        let fm = FileManager.default
        let library = libraries.library(for: account)
        guard await !library.isUnread() else {
            unadopted.insert(account.storageKey)
            return
        }
        unadopted.remove(account.storageKey)
        let dir = libraries.root.appending(path: account.storageKey, directoryHint: .isDirectory)
            .appending(path: ".incoming", directoryHint: .isDirectory)
        guard let names = try? fm.contentsOfDirectory(atPath: dir.path(percentEncoded: false)) else { return }
        for name in names.sorted() where !name.hasSuffix(".json") {
            let file = dir.appending(path: name)
            let sidecarURL = IncomingSidecar.url(for: file)
            let kept = try? Data(contentsOf: sidecarURL)
            if kept == nil, fm.fileExists(atPath: sidecarURL.path(percentEncoded: false)) { continue }
            defer {
                try? fm.removeItem(at: file)
                try? fm.removeItem(at: sidecarURL)
            }
            guard let data = kept,
                  let sidecar = try? JSONDecoder().decode(IncomingSidecar.self, from: data),
                  (200..<300).contains(sidecar.status),
                  let transfer = TransferID(description: sidecar.description), transfer.account == account.storageKey,
                  let entry = await library.entry(transfer.key), entry.assets.indices.contains(transfer.asset),
                  entry.assets[transfer.asset].asset.localBase == transfer.path, !entry.assets[transfer.asset].finished
            else { continue }
            do {
                try await library.adoptIncoming(file, for: transfer, contentType: sidecar.contentType)
                log.info("adopted a file left in .incoming for \(transfer.key.description, privacy: .public)")
                if await library.entry(transfer.key)?.state == .done { notify() }
            } catch {
                log.error("orphan not adopted: \(String(describing: error), privacy: .public)")
            }
        }
        // sidecars without a file, unless fresh: the transport writes the sidecar just before
        // it moves the file in, and that may be happening right now
        for name in (try? fm.contentsOfDirectory(atPath: dir.path(percentEncoded: false))) ?? [] where name.hasSuffix(".json") {
            let url = dir.appending(path: name)
            // its file waits for a sidecar that cannot be read now
            if fm.fileExists(atPath: url.deletingPathExtension().path(percentEncoded: false)) { continue }
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            if Date().timeIntervalSince(modified) > Self.sidecarGrace { try? fm.removeItem(at: url) }
        }
    }

    /// Shares the app's resolver of a server, so downloads use the address
    /// the app picked (home first).
    public func useResolver(_ resolver: AddressResolver, for serverId: String) {
        guard resolvers[serverId] !== resolver else { return }
        resolvers[serverId] = resolver
        Task {
            await self.follow(resolver)
            // the transfers may be at an address the resolver before it had picked
            self.addressChanged()
        }
    }

    private func follow(_ resolver: AddressResolver) async {
        await resolver.observe { [weak self] in await self?.addressChanged() }
    }

    /// Looks at the transfers once the address has held for `addressSettleDelay`: away and back in
    /// a moment (a flapping network, the home address answering late) restarts nothing. The ones that
    /// waited for the server start.
    private func addressChanged() {
        settling?.cancel()
        let delay = addressSettleDelay
        settling = Task {
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self.settling = nil // from here on a newer change does not cut it short
            await self.reissue()
            if !self.unproved.isEmpty { await self.pump() }
        }
    }

    /// The app came to the screen: the files that waited for a manifest that could not be read (a launch on a
    /// locked device) are adopted by the return, and what else was held back is looked at again.
    public func resumeHeld() async {
        guard !unadopted.isEmpty || !unproved.isEmpty else { return }
        for account in accounts() { await adoptHeld(of: account) }
        // not awaited: it may ask the server's addresses first, which takes seconds
        Task { await self.pump() }
    }

    /// «Загружать только по Wi-Fi» was switched: the running transfers follow it.
    public func networkRuleChanged() async {
        await reissue()
    }

    /// Stops the running transfers made for another address of their server, or by another network rule,
    /// than the ones of now. The end of each arrives as an event like any other (`failed`, or `finished`
    /// when it was faster), and the asset goes on from there: no file that is done, no byte that can be kept
    /// is asked for again.
    private func reissue() async {
        guard mapped else { return }
        var bases: [String: URL] = [:]
        for key in Set(running.values.map(\.transfer.account)) {
            guard let account = account(key) else { continue }
            bases[key] = await resolver(for: account).confirmed()
        }
        let cellular = allowsCellular
        let stale = running.filter { id, r in
            if moving.contains(id) { return false }
            if let rule = r.allowsCellular, rule != cellular { return true }
            guard let made = r.base, let now = bases[r.transfer.account] else { return false }
            return !APIClient.sameOrigin(made, now)
        }.keys
        guard !stale.isEmpty else { return }
        log.info("\(stale.count) transfer(s) move to the address and network rule of now")
        moving.formUnion(stale)
        for id in stale { _ = await transport.cancel(id, produceResumeData: true) }
    }

    /// Cellular too: «Загружать только по Wi-Fi» (on by default) is off.
    private var allowsCellular: Bool {
        !(defaults.object(forKey: Self.wifiOnlyKey) as? Bool ?? true)
    }

    /// `f` runs whenever an entry is finished, failed or interrupted (the
    /// season queue starts the next episode then, in a background launch too).
    public func observe(_ f: @escaping @Sendable () async -> Void) {
        observers.append(f)
    }

    private func notify() {
        for f in observers { Task { await f() } }
    }

    /// Device copies are being prepared (or prepared again): the app keeps the
    /// process up a little longer when it goes to the background meanwhile.
    public var hasPreparations: Bool { !preparing.isEmpty || !repreparing.isEmpty }

    /// Who is told of the saves' device-copy preparations (one at a time).
    public func setPreparationObserver(_ observer: PreparationObserver?) {
        preparationObserver = observer
    }

    /// Cancels a save from outside the app's screens (the system's
    /// background-task UI): as «Отменить» in the ↓ list, its season-queue
    /// item is forgotten too.
    public func cancelSave(_ key: DownloadKey, accountKey: String) async {
        guard let account = account(accountKey) else { return }
        await queues.existing(for: accountKey)?.forget(key)
        await remove(key, account: account)
    }

    #if DEBUG
    /// Tests: waits for the look at the running transfers that an address change asked for.
    func addressSettled() async {
        await settling?.value
    }

    /// The live transfers by task id.
    public func runningTransfers() -> [Int: TransferID] {
        running.mapValues(\.transfer)
    }
    #endif

    // MARK: actions

    /// «На это устройство»: fetches the detail, prepares device copies for a
    /// video, plans the files and starts them.
    /// A save whose task is cancelled (its season was cancelled) stops
    /// before its next write: it never brings back an entry that was removed
    /// meanwhile, nor marks one failed.
    public func save(_ request: DownloadRequest, account: ServerAccount) async {
        let library = libraries.library(for: account)
        let ref = EntryRef(account: account.storageKey, key: request.key)
        let removal = removals[ref, default: 0]
        if let e = await library.entry(request.key), e.state != .failed, e.state != .interrupted {
            // asked for while the copy is held (`Reconciler`): the server answering with the page brings it back
            if e.missing != nil {
                let api = client(for: account)
                var req = URLRequest(url: await api.url(DownloadPlan.detailPath(request.key)))
                req.cachePolicy = .reloadIgnoringLocalCacheData
                if (try? await api.perform(req)) != nil {
                    await library.clearMissing(request.key)
                    notify()
                }
            }
            return
        }
        var entry = newEntry(request)
        entry.localProgress = await library.entry(request.key)?.localProgress
        guard !Task.isCancelled, removals[ref, default: 0] == removal else { return }
        await library.upsert(entry)
        let api = client(for: account)
        do {
            var req = URLRequest(url: await api.url(DownloadPlan.detailPath(request.key)))
            req.cachePolicy = .reloadIgnoringLocalCacheData
            let (data, _) = try await api.perform(req)
            let detail: DownloadDetail
            switch request.key.kind {
            case .movie, .episode: detail = .video(try APIClient.decoder.decode(ItemDetail.self, from: data), copies: [:])
            case .album: detail = .album(try APIClient.decoder.decode(AlbumDetail.self, from: data))
            case .track: detail = .track(try APIClient.decoder.decode(TrackDTO.self, from: data))
            case .book, .audiobook, .comic: detail = .book(try APIClient.decoder.decode(BookDetail.self, from: data))
            }
            guard !Task.isCancelled, removals[ref, default: 0] == removal else { return }
            await save(request, detail: detail, detailJSON: data, account: account, removal: removal)
        } catch {
            // cancelled or removed meanwhile («Отменить» in the ↓ list): no failed entry comes back
            guard !Task.isCancelled, removals[ref, default: 0] == removal else { return }
            entry.state = .failed
            entry.error = Self.failure(error)
            await library.upsert(entry)
            notify()
        }
    }

    /// Saves from a detail already at hand (`detailJSON` becomes `detail.json`).
    /// `removal`: the entry's `removals` count when the save began (a `remove` since stops it).
    func save(_ request: DownloadRequest, detail: DownloadDetail, detailJSON: Data?, account: ServerAccount, removal: Int? = nil) async {
        let library = libraries.library(for: account)
        if case let .video(item, copies) = detail {
            let parts = DownloadPlan.videoParts(item)
            if parts.contains(where: { copies[$0.id]?.state != .ready }) {
                var entry = await library.entry(request.key) ?? newEntry(request)
                guard !Task.isCancelled, !removed(request.key, account: account, since: removal) else { return }
                entry.state = .preparing
                entry.quality = request.quality
                entry.audioPicks = request.audio
                entry.error = nil
                entry.prepareProgress = 0
                await library.upsert(entry)
                let ref = EntryRef(account: account.storageKey, key: request.key)
                let preparer = makePreparer(client(for: account))
                let quality = request.quality ?? "auto"
                let preparation = Preparation(account: account.storageKey, key: request.key, title: request.title)
                let observer = preparationObserver
                // an episode saved on its own carries no group: its card names the series
                let scope = request.group == nil && item.card.seriesId != nil
                    ? DownloadAudio.seriesScope(item.card.seriesId ?? 0) : DownloadAudio.scope(of: request.key, group: request.group)
                let picks = request.audio ?? DownloadAudio.titleChoice(scope, defaults)
                let mode = DownloadAudio.mode(defaults)
                let task = Task {
                    // told inside the task, so a removal meanwhile cancels it (no wait on the observer before
                    // the task is in `preparing`)
                    await observer?.preparationStarted(preparation)
                    var ready = copies
                    var end = PreparationEnd.ready
                    do {
                        for (n, file) in parts.enumerated() where ready[file.id]?.state != .ready {
                            let audio = try await Self.audio(fileId: file.id, quality: quality, picks: picks, mode: mode, preparer: preparer)
                            await self.chose(audio, fileId: file.id, first: n == 0, key: request.key, account: account)
                            for try await status in preparer.prepare(fileId: file.id, quality: quality, audio: audio.refs) {
                                try Task.checkCancellation()
                                await self.prepared(status, part: n, of: parts.count, key: request.key, account: account,
                                                    preparation: preparation, observer: observer)
                                if status.state == .ready { ready[file.id] = status }
                            }
                        }
                        try Task.checkCancellation()
                        guard parts.allSatisfy({ ready[$0.id]?.state == .ready }) else { throw DownloadFailure.other }
                        await self.begin(request, assets: DownloadPlan.make(for: request, detail: .video(item, copies: ready)),
                                         detailJSON: detailJSON, account: account)
                    } catch is CancellationError {
                        end = .cancelled
                    } catch {
                        end = Task.isCancelled ? .cancelled : .failed
                        await self.failEntry(request.key, account: account, Self.failure(error))
                    }
                    self.preparationEnded(ref)
                    await observer?.preparationEnded(preparation, end)
                }
                preparing[ref] = task
                // a cancelled save (a cancelled season waits for it) stops the preparation too
                await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
                return
            }
        }
        if case let .book(book) = detail, request.key.kind == .book, book.readFileId == 0 {
            await failEntry(request.key, account: account, .other)
            return
        }
        await begin(request, assets: DownloadPlan.make(for: request, detail: detail), detailJSON: detailJSON, account: account,
                    removal: removal)
    }

    /// `remove` ran for the entry since its save read `removal`.
    private func removed(_ key: DownloadKey, account: ServerAccount, since removal: Int?) -> Bool {
        guard let removal else { return false }
        return removals[EntryRef(account: account.storageKey, key: key), default: 0] != removal
    }

    /// Saves a prepared plan.
    public func save(_ request: DownloadRequest, assets: [Asset], account: ServerAccount) async {
        await begin(request, assets: assets, detailJSON: nil, account: account)
    }

    /// «Повторить» (interrupted, failed).
    public func retry(_ key: DownloadKey, account: ServerAccount) async {
        let library = libraries.library(for: account)
        let ref = EntryRef(account: account.storageKey, key: key)
        // already being started over (the launch's restart and the season queue's retry may meet)
        guard !restarting.contains(ref), preparing[ref] == nil else { return }
        guard var entry = await library.entry(key), [.interrupted, .failed].contains(entry.state) else { return }
        let video = entry.key.kind == .movie || entry.key.kind == .episode
        if entry.assets.isEmpty || (video && !entry.assets.contains { $0.asset.localBase.hasPrefix("video-") }) {
            // it stopped before the plan was made: start over
            let request = DownloadRequest(key: key, title: entry.title, subtitle: entry.subtitle, poster: entry.poster, quality: entry.quality,
                                          group: entry.group, audio: entry.audioPicks)
            restarting.insert(ref)
            defer { restarting.remove(ref) }
            entry.state = .failed
            await library.upsert(entry)
            await save(request, account: account)
            return
        }
        for i in entry.assets.indices where !entry.assets[i].finished {
            entry.assets[i].tries = 0
            let t = transfer(account, key, i, entry.assets[i].asset)
            authRetried.remove(t)
            notBefore[t] = nil // a retry by hand starts now
        }
        entry.state = .downloading
        entry.error = nil
        await library.upsert(entry)
        await pump()
    }

    /// «Отменить сохранение» / «Удалить с устройства».
    public func remove(_ key: DownloadKey, account: ServerAccount) async {
        let ref = EntryRef(account: account.storageKey, key: key)
        removals[ref, default: 0] += 1
        preparing.removeValue(forKey: ref)?.cancel()
        for (t, task) in repreparing where t.account == account.storageKey && t.key == key {
            task.cancel()
            repreparing[t] = nil
        }
        await stopTransfers(key, account: account, keepResumeData: false)
        waiting = waiting.filter { !($0.account == account.storageKey && $0.key == key) }
        notBefore = notBefore.filter { !($0.key.account == account.storageKey && $0.key.key == key) }
        await libraries.library(for: account).remove(key)
        await pump()
    }

    /// «Удалить» next to «Другие профили»: cancels the other profiles'
    /// transfers and preparations, then removes their downloads
    /// (`OfflineLibraries.removeOtherProfiles`).
    public func removeOtherProfiles(keeping account: ServerAccount) async {
        let keep = account.storageKey
        for (ref, task) in preparing where ref.account != keep {
            task.cancel()
            preparing[ref] = nil
        }
        for (t, task) in repreparing where t.account != keep {
            task.cancel()
            repreparing[t] = nil
        }
        waiting = waiting.filter { $0.account == keep }
        notBefore = notBefore.filter { $0.key.account == keep }
        let others = running.filter { $0.value.transfer.account != keep }
        for id in others.keys {
            running[id] = nil
            cancelled.insert(id)
        }
        for id in others.keys { _ = await transport.cancel(id, produceResumeData: false) }
        await queues.evict(keeping: account)
        await libraries.removeOtherProfiles(keeping: account)
        await pump()
    }

    // MARK: events

    func handle(_ event: TransportEvent) async {
        switch event {
        case let .progress(id, written, _):
            guard let r = running[id], let account = account(r.transfer.account) else { return }
            await libraries.library(for: account).setDoneBytes(written, for: r.transfer)
        case let .finished(id, description, status, type, retryAfter, movedTo):
            deliveredAt = nil // a new batch: an earlier unclaimed delivery is not this one's
            await finished(id, description: description, status: status, contentType: type, retryAfter: retryAfter, file: movedTo)
        case let .failed(id, description, code, resumeData, forceQuit):
            // the failure of a task the engine cancelled itself (reattach, remove)
            // is not a new batch: it may arrive after this wake's delivery
            if !cancelled.contains(id) { deliveredAt = nil }
            await failed(id, description: description, code: code, resumeData: resumeData, forceQuit: forceQuit)
        case .allEventsDelivered:
            // the events before this one are handled (one consumer, in order): the files are adopted
            if let waiting = eventsCompletion {
                eventsCompletion = nil
                DispatchQueue.main.async { waiting.handler() }
            } else {
                deliveredAt = Date()
            }
        }
    }

    private func finished(_ id: Int, description: String, status: Int, contentType: String?, retryAfter: TimeInterval?, file: URL) async {
        let r = running.removeValue(forKey: id)
        moving.remove(id)
        if !cancelled.contains(id), let key = (r?.transfer ?? TransferID(description: description))?.account, let account = account(key),
           await libraries.library(for: account).isUnread() {
            // nothing to match it to yet: it stays in `.incoming`, with its sidecar
            unadopted.insert(key)
            return
        }
        defer { // adopted files are already moved away
            try? FileManager.default.removeItem(at: file)
            try? FileManager.default.removeItem(at: IncomingSidecar.url(for: file))
        }
        guard cancelled.remove(id) == nil, let transfer = r?.transfer ?? TransferID(description: description),
              let account = account(transfer.account) else { return }
        let library = libraries.library(for: account)
        guard var entry = await library.entry(transfer.key), entry.assets.indices.contains(transfer.asset),
              entry.assets[transfer.asset].asset.localBase == transfer.path, !entry.assets[transfer.asset].finished else { return }
        var state = entry.assets[transfer.asset]
        switch status {
        case 200..<300:
            do {
                try await library.adoptIncoming(file, for: transfer, contentType: contentType)
                authRetried.remove(transfer)
                if await library.entry(transfer.key)?.state == .done {
                    notify()
                    savedPlayback(transfer.key, account: account, library: library)
                }
            } catch {
                // adopted meanwhile from .incoming at launch: nothing is wrong
                if await library.entry(transfer.key)?.assets[safe: transfer.asset]?.finished == true { return }
                log.error("download not adopted: \(String(describing: error), privacy: .public)")
                await failEntry(transfer.key, account: account, Self.isOutOfSpace(error) ? .noSpace : .other)
            }
        case 429, 503:
            state.tries += 1
            if state.tries > Self.maxTries {
                await failEntry(transfer.key, account: account, .http(status))
                return
            }
            entry.assets[transfer.asset] = state
            await library.upsert(entry)
            schedule(transfer, after: retryAfter ?? 2)
            return
        case 401 where !authRetried.contains(transfer):
            // the task has the token of when it was made
            authRetried.insert(transfer)
            if let name = state.resumeData { await library.deleteResumeData(named: name) }
            state.resumeData = nil
            state.doneBytes = 0
            entry.assets[transfer.asset] = state
            await library.upsert(entry)
        case 404, 409:
            if state.asset.remotePath.hasPrefix("/api/device-copies/") {
                startReprepare(transfer, account: account)
            } else {
                await failEntry(transfer.key, account: account, .http(status))
            }
            return
        default:
            await failEntry(transfer.key, account: account, .http(status))
            return
        }
        await pump()
    }

    private func failed(_ id: Int, description: String, code: URLError.Code? = nil, resumeData: Data?, forceQuit: Bool) async {
        let r = running.removeValue(forKey: id)
        let moved = moving.remove(id) != nil
        guard cancelled.remove(id) == nil, let transfer = r?.transfer ?? TransferID(description: description),
              let account = account(transfer.account) else { return }
        // a stale task of an asset that already runs again (seen after a relaunch)
        if r == nil, isRunning(transfer) { return }
        // a pump under way must not start it over before its resume data is in the entry
        let held = waiting.insert(transfer).inserted
        defer { if held { waiting.remove(transfer) } }
        let library = libraries.library(for: account)
        guard var entry = await library.entry(transfer.key), entry.assets.indices.contains(transfer.asset),
              !entry.assets[transfer.asset].finished else { return }
        var state = entry.assets[transfer.asset]
        if state.asset.resumable, let resumeData {
            state.resumeData = await library.saveResumeData(resumeData, for: transfer)
        } else {
            if let name = state.resumeData { await library.deleteResumeData(named: name) }
            state.resumeData = nil
            state.doneBytes = 0
        }
        if forceQuit {
            entry.assets[transfer.asset] = state
            if entry.state != .failed { entry.state = .interrupted }
            await library.upsert(entry)
            notify()
            return
        }
        if let code, Self.outOfSpaceCodes.contains(code) {
            // the device filled up mid-transfer: retrying cannot help («На устройстве не хватает места»)
            entry.assets[transfer.asset] = state
            await library.upsert(entry)
            await failEntry(transfer.key, account: account, .noSpace)
            return
        }
        if moved {
            // the engine stopped it itself (`reissue`): not a failure, and no try is counted
            entry.assets[transfer.asset] = state
            await library.upsert(entry)
            schedule(transfer, after: 0)
            return
        }
        // a cut that came after bytes arrived is a flaky link, not a dead one: the count starts
        // over, so a long file over a link that drops now and then is not failed after 10 cuts
        if state.resumeData != nil, let r, state.doneBytes > r.startBytes { state.tries = 0 }
        state.tries += 1
        entry.assets[transfer.asset] = state
        await library.upsert(entry)
        if state.tries > Self.maxTries {
            await failEntry(transfer.key, account: account, .other)
            return
        }
        schedule(transfer, after: retryDelay(tries: state.tries))
    }

    /// The wait before try `tries + 1` of a failed transfer: `failureRetryDelay`
    /// doubled for each try before, at most `maxRetryDelay`.
    func retryDelay(tries: Int) -> TimeInterval {
        let c = failureRetryDelay.components
        let base = TimeInterval(c.seconds) + TimeInterval(c.attoseconds) / 1e18
        return min(base * pow(2, Double(max(tries, 1) - 1)), Self.maxRetryDelay)
    }

    // MARK: scheduling

    /// Starts what can start: entries that are downloading, assets that are
    /// neither finished, running nor waiting, within the per-host and
    /// transcode limits. One pump at a time; a call meanwhile makes it run again.
    /// Nothing before `reattach` knows the live tasks (it pumps itself afterwards).
    func pump() async {
        guard mapped else { return }
        if pumping {
            pumpAgain = true
            return
        }
        pumping = true
        defer { pumping = false }
        repeat {
            pumpAgain = false
            for account in accounts() {
                let library = libraries.library(for: account)
                await adoptHeld(of: account)
                unproved.remove(account.storageKey)
                guard await library.entries().contains(where: { $0.state == .downloading }) else { continue }
                // first of all: while a round is choosing the address this takes seconds, and the entries may change
                let resolver = resolver(for: account)
                let base = await resolver.readyToSign()
                for entry in await library.entries() where entry.state == .downloading {
                    for (i, state) in entry.assets.enumerated() where !state.finished {
                        let t = transfer(account, entry.key, i, state.asset)
                        if isRunning(t) || waiting.contains(t) { continue }
                        let url = Self.url(for: state.asset, base: base)
                        // the request carries the token: not to whoever has the home address on another network
                        if APIClient.sameOrigin(url, base), await !resolver.mayCarryToken(base, asked: true) {
                            unproved.insert(account.storageKey)
                            continue
                        }
                        let host = url.host() ?? ""
                        if running.values.count(where: { $0.host == host }) >= Self.maxPerHost { continue }
                        if state.asset.transcodes, running.values.contains(where: \.transcodes) { continue }
                        await startTransfer(t, base: base, account: account, library: library)
                    }
                }
            }
        } while pumpAgain
    }

    /// `base`: the server's address of now.
    private func startTransfer(_ t: TransferID, base: URL, account: ServerAccount, library: OfflineLibrary) async {
        // as it is now: since the pump read the entries it may have been removed, or got its resume data
        guard let entry = await library.entry(t.key), entry.state == .downloading, let state = entry.assets[safe: t.asset],
              state.asset.localBase == t.path, !state.finished else { return }
        let url = Self.url(for: state.asset, base: base)
        var request = URLRequest(url: url)
        request.httpShouldHandleCookies = false
        if APIClient.sameOrigin(url, base), let token = try? tokens.token(for: account) {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        var resume: Data?
        if state.asset.resumable, let name = state.resumeData { resume = await library.resumeData(named: name) }
        let cellular = allowsCellular
        // a retry's wait is the session's: it holds while the app is suspended
        let begin = notBefore.removeValue(forKey: t).flatMap { $0 > Date() ? $0 : nil }
        let id = transport.start(request, description: t.description, resumeData: resume, allowsCellular: cellular, notBefore: begin)
        running[id] = Running(transfer: t, host: url.host() ?? "", transcodes: state.asset.transcodes,
                              base: Self.isAbsolute(state.asset.remotePath) ? nil : base, allowsCellular: cellular, startBytes: state.doneBytes)
    }

    /// The asset starts again at once, as a task that the background session
    /// begins `seconds` from now (no timer of the app's own: it would not run
    /// while iOS keeps the app suspended).
    private func schedule(_ t: TransferID, after seconds: TimeInterval) {
        if seconds > 0 { notBefore[t] = Date().addingTimeInterval(seconds) } else { notBefore[t] = nil }
        Task { await self.pump() }
    }

    // MARK: device copies

    private func prepared(_ status: CopyStatus, part: Int, of parts: Int, key: DownloadKey, account: ServerAccount,
                          preparation: Preparation, observer: PreparationObserver?) async {
        let library = libraries.library(for: account)
        guard let old = await library.entry(key), old.state == .preparing else { return }
        var entry = old
        let fraction = Self.prepareFraction(status, part: part, of: parts)
        entry.prepareProgress = fraction
        if let applied = status.quality { entry.appliedQuality = applied }
        // a poll that brought nothing new (the server's queue, every 5 s) rewrites no manifest
        guard entry != old else { return }
        await library.upsert(entry)
        if old.prepareProgress != fraction { await observer?.preparationProgressed(preparation, fraction: fraction) }
    }

    /// A save's preparation progress over all its copies: `part` copies done,
    /// the current one at the server's `progress` (0…1, clamped).
    static func prepareFraction(_ status: CopyStatus, part: Int, of parts: Int) -> Double {
        let current = status.state == .ready ? 1 : min(max(status.progress, 0), 1)
        return min((Double(part) + current) / Double(max(parts, 1)), 1)
    }

    /// The tracks a file's copy carries: `refs` for the request (empty: the
    /// server's own choice: a server without the list of tracks, a file with
    /// one track, or the profile's usual track alone, so the copy is the one
    /// it always made), `tracks` their names in order.
    struct ChosenAudio: Sendable {
        var refs: [CopyAudioRef] = []
        var tracks: [SavedAudioTrack] = []
    }

    /// Asks the server for the file's tracks and picks them: a choice made by
    /// hand (`picks`, matched by language and name), else the mode's rule.
    /// A list that cannot be read (no connection, a 5xx) fails the save as the
    /// copy's own request would: a copy made with the server's choice instead
    /// would quietly carry other voice-overs than the ones picked.
    static func audio(fileId: Int64, quality: String, picks: [AudioPick]?, mode: DownloadAudioMode,
                      preparer: CopyPreparing) async throws -> ChosenAudio {
        // an older server (no list) or a file with one track: no choice, as before
        guard let options = try await preparer.options(fileId: fileId, quality: quality), options.audio.count > 1 else {
            return ChosenAudio()
        }
        let chosen = DownloadAudio.tracks(for: picks, mode: mode, in: options.audio)
        let tracks = chosen.map(SavedAudioTrack.init)
        if chosen.count == 1, chosen[0].preferred { return ChosenAudio(refs: [], tracks: tracks) }
        return ChosenAudio(refs: chosen.map(\.ref), tracks: tracks)
    }

    /// Keeps a file's tracks in the entry (for a re-prepare) and, for the first file, their names.
    private func chose(_ audio: ChosenAudio, fileId: Int64, first: Bool, key: DownloadKey, account: ServerAccount) async {
        let library = libraries.library(for: account)
        guard var entry = await library.entry(key), entry.state == .preparing else { return }
        var files = (entry.fileAudio ?? []).filter { $0.fileId != fileId }
        if !audio.refs.isEmpty { files.append(FileAudio(fileId: fileId, audio: audio.refs)) }
        entry.fileAudio = files.isEmpty ? nil : files
        if first { entry.audioTracks = audio.tracks.isEmpty ? nil : audio.tracks }
        await library.upsert(entry)
    }

    private func preparationEnded(_ ref: EntryRef) {
        preparing[ref] = nil
    }

    /// Re-prepares a copy in its own task: the preparer polls (in the
    /// background too), and the event consumer must keep handling every other
    /// transfer meanwhile.
    private func startReprepare(_ t: TransferID, account: ServerAccount) {
        waiting.insert(t)
        repreparing[t]?.cancel()
        repreparing[t] = Task {
            await self.reprepare(t, account: account)
            self.repreparationEnded(t)
        }
    }

    private func repreparationEnded(_ t: TransferID) {
        repreparing[t] = nil
    }

    /// The copy behind a video asset is gone: ask for it again and restart
    /// the asset from zero at the new path.
    func reprepare(_ t: TransferID, account: ServerAccount) async {
        let library = libraries.library(for: account)
        // removed (and maybe saved again, with other assets) before this task ran: not ours any more
        guard var entry = await library.entry(t.key), let state = entry.assets[safe: t.asset],
              state.asset.localBase == t.path else {
            waiting.remove(t)
            return
        }
        guard let fileId = state.asset.fileId else {
            waiting.remove(t)
            await failEntry(t.key, account: account, .http(404))
            return
        }
        waiting.insert(t)
        if let name = entry.assets[t.asset].resumeData { await library.deleteResumeData(named: name) }
        entry.assets[t.asset].resumeData = nil
        entry.assets[t.asset].doneBytes = 0
        await library.upsert(entry)
        let preparer = makePreparer(client(for: account))
        do {
            var ready: CopyStatus?
            // the same tracks as the copy that is gone (none kept: the server's choice, as before)
            let audio = entry.fileAudio?.first { $0.fileId == fileId }?.audio ?? []
            for try await status in preparer.prepare(fileId: fileId, quality: entry.quality ?? "auto", audio: audio) where status.state == .ready {
                ready = status
            }
            guard let ready, var current = await library.entry(t.key), current.assets.indices.contains(t.asset) else {
                throw DownloadFailure.other
            }
            current.assets[t.asset].asset.remotePath = APIClient.deviceCopyFilePath(id: ready.id)
            current.assets[t.asset].asset.expectedBytes = ready.size > 0 ? ready.size : nil
            current.assets[t.asset].doneBytes = 0
            try Task.checkCancellation()
            await library.upsert(current)
            waiting.remove(t)
            await pump()
        } catch {
            waiting.remove(t)
            if Task.isCancelled { return } // removed meanwhile
            await failEntry(t.key, account: account, Self.failure(error))
        }
    }

    // MARK: helpers

    private func begin(_ request: DownloadRequest, assets: [Asset], detailJSON: Data?, account: ServerAccount, removal: Int? = nil) async {
        let library = libraries.library(for: account)
        var entry = await library.entry(request.key) ?? newEntry(request)
        guard !removed(request.key, account: account, since: removal) else { return }
        entry.title = request.title
        entry.subtitle = request.subtitle
        entry.poster = request.poster ?? entry.poster
        entry.quality = request.quality ?? entry.quality
        entry.group = request.group ?? entry.group
        entry.assets = assets.map { AssetState(asset: $0) }
        entry.error = nil
        entry.prepareProgress = nil
        let expected = assets.reduce(Int64(0)) { $0 + ($1.expectedBytes ?? 0) }
        // a cancelled save (its season was cancelled) starts nothing
        guard !Task.isCancelled else { return }
        if let free = capacity(library.root), free < expected + Self.reserveBytes {
            entry.state = .failed
            entry.error = .noSpace
            await library.upsert(entry)
            notify()
            return
        }
        entry.state = .downloading
        await library.upsert(entry)
        if let detailJSON, let first = assets.first, first.remotePath == DownloadPlan.detailPath(request.key) {
            do {
                try await library.write(detailJSON, for: transfer(account, request.key, 0, first), contentType: "application/json")
            } catch {
                log.error("detail not written: \(String(describing: error), privacy: .public)")
            }
        }
        await pump()
    }

    private func failEntry(_ key: DownloadKey, account: ServerAccount, _ failure: DownloadFailure) async {
        await stopTransfers(key, account: account, keepResumeData: true)
        let library = libraries.library(for: account)
        guard var entry = await library.entry(key) else { return }
        entry.state = .failed
        entry.error = failure
        await library.upsert(entry)
        notify()
    }

    /// Cancels the entry's running transfers (their failure events are ignored).
    private func stopTransfers(_ key: DownloadKey, account: ServerAccount, keepResumeData: Bool) async {
        let mine = running.filter { $0.value.transfer.account == account.storageKey && $0.value.transfer.key == key }
        for id in mine.keys {
            running[id] = nil
            cancelled.insert(id)
        }
        let library = libraries.library(for: account)
        for (id, r) in mine {
            let data = await transport.cancel(id, produceResumeData: keepResumeData)
            guard keepResumeData, let data, var entry = await library.entry(key), entry.assets.indices.contains(r.transfer.asset),
                  entry.assets[r.transfer.asset].asset.resumable else { continue }
            entry.assets[r.transfer.asset].resumeData = await library.saveResumeData(data, for: r.transfer)
            await library.upsert(entry)
        }
    }

    private func newEntry(_ request: DownloadRequest) -> OfflineEntry {
        var entry = OfflineEntry(key: request.key, title: request.title, subtitle: request.subtitle, poster: request.poster, savedAt: Date(),
                                 bytes: 0, state: .queued, assets: [], error: nil, localProgress: nil, quality: request.quality,
                                 group: request.group)
        entry.audioPicks = request.audio
        return entry
    }

    private func transfer(_ account: ServerAccount, _ key: DownloadKey, _ index: Int, _ asset: Asset) -> TransferID {
        TransferID(account: account.storageKey, key: key, asset: index, path: asset.localBase)
    }

    private func isRunning(_ t: TransferID) -> Bool {
        running.values.contains { $0.transfer == t }
    }

    /// A finished movie or episode: its skip segments and next episode, for
    /// playing offline (`SavedPlaybackRefresh`; a failure leaves them for
    /// the next refresh).
    private func savedPlayback(_ key: DownloadKey, account: ServerAccount, library: OfflineLibrary) {
        guard key.kind == .movie || key.kind == .episode else { return }
        let api = client(for: account)
        Task { try? await SavedPlaybackRefresh(library: library).refresh(api, keys: [key]) }
    }

    private func account(_ storageKey: String) -> ServerAccount? {
        accounts().first { $0.storageKey == storageKey }
    }

    private func resolver(for account: ServerAccount) -> AddressResolver {
        if let r = resolvers[account.serverId] { return r }
        // a background launch has no AppModel to pick the address: the engine asks which one answers itself
        // (a single one too: it may be another device's on this network)
        let r = AddressResolver(addresses: account.addresses, serverId: account.serverId, expectsRefresh: true,
                                probe: AddressResolver.healthProbe(session: plainSession))
        resolvers[account.serverId] = r
        Task {
            await self.follow(r)
            await r.refresh()
        }
        return r
    }

    private func client(for account: ServerAccount) -> APIClient {
        APIClient(resolver: resolver(for: account), token: try? tokens.token(for: account), session: session, plainSession: plainSession)
    }

    /// The asset is a file of its own address, not of the server's.
    private static func isAbsolute(_ remotePath: String) -> Bool {
        let lower = remotePath.lowercased()
        return lower.hasPrefix("http://") || lower.hasPrefix("https://")
    }

    private static func url(for asset: Asset, base: URL) -> URL {
        if isAbsolute(asset.remotePath), var c = URLComponents(string: asset.remotePath) {
            if !asset.query.isEmpty { c.queryItems = (c.queryItems ?? []) + asset.query }
            if let url = c.url { return url }
        }
        return APIClient.url(base: base, path: asset.remotePath, query: asset.query)
    }

    /// What a transfer that could not write its file fails with.
    /// Only a failure known to be ENOSPC: `.cannotWriteToFile` alone may be
    /// a permission or a vanished directory, and is retried.
    static let outOfSpaceCodes: Set<URLError.Code> = [TransportEvent.outOfSpace]

    /// The device is out of space (ENOSPC, `fileWriteOutOfSpace`), here or underneath.
    public static func isOutOfSpace(_ error: Error) -> Bool {
        let ns = error as NSError
        if ns.domain == NSCocoaErrorDomain && ns.code == CocoaError.fileWriteOutOfSpace.rawValue { return true }
        if ns.domain == NSPOSIXErrorDomain && ns.code == Int(ENOSPC) { return true }
        if let code = (error as? URLError)?.code, outOfSpaceCodes.contains(code) { return true }
        if let under = ns.userInfo[NSUnderlyingErrorKey] as? Error { return isOutOfSpace(under) }
        return false
    }

    static func failure(_ error: Error) -> DownloadFailure {
        switch error {
        case let f as DownloadFailure: return f
        case _ where isOutOfSpace(error): return .noSpace
        case APIError.notFound: return .http(404)
        case APIError.unauthorized: return .http(401)
        case APIError.forbidden: return .http(403)
        case APIError.tooMany: return .http(429)
        case APIError.server(let status, _): return status == 507 ? .serverNoSpace : .http(status)
        default: return .other
        }
    }
}

extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
