import Foundation
import Observation
import Synchronization
import Testing
@testable import VaultCore
@testable import VaultUI

/// A transport that never runs anything (the offline screens only read the library).
final class NullTransport: BackgroundTransport {
    let events: AsyncStream<TransportEvent>
    private let continuation: AsyncStream<TransportEvent>.Continuation
    private let next = Mutex(0)
    let cancelled = Mutex<[Int]>([])

    init() { (events, continuation) = AsyncStream.makeStream() }

    func start(_ request: URLRequest, description: String, resumeData: Data?, allowsCellular: Bool, notBefore: Date?) -> Int {
        next.withLock { $0 += 1; return $0 }
    }

    func cancel(_ id: Int, produceResumeData: Bool) async -> Data? {
        cancelled.withLock { $0.append(id) }
        return nil
    }
    func allTasks() async -> [TransportTask] { [] }
}

@MainActor
@Suite(.serialized) struct OfflineFlowTests {
    private let defaults = UserDefaults(suiteName: UUID().uuidString)!
    private let tokens = MemoryTokenStore()
    private let root = FileManager.default.temporaryDirectory.appending(path: "vault-offline-ui-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let support = FileManager.default.temporaryDirectory.appending(path: "vault-tests-\(UUID().uuidString)")

    private func model() -> AppModel {
        AppModel(defaults: defaults, tokens: tokens, session: FakeServer.session(), plainSession: FakeServer.session(),
                 supportDirectory: support)
    }

    private func engine() -> DownloadEngine {
        let store = AccountStore(defaults: defaults)
        return DownloadEngine(transport: NullTransport(), libraries: OfflineLibraries(root: root), tokens: tokens,
                              accounts: { store.accounts }, defaults: defaults)
    }

    /// The account a previous run signed in (with its token unless `token` is false).
    private func storedAccount(_ server: FakeServer, token: Bool = true) throws -> ServerAccount {
        let account = ServerAccount(serverId: "srv-1", addresses: [URL(string: server.base)!], userId: 1, userName: "A", avatar: "grad-1")
        AccountStore(defaults: defaults).save(account)
        if token { try tokens.save("tok", for: account) }
        return account
    }

    /// A finished entry without files (an entry with no assets counts as complete).
    private func done(_ key: DownloadKey, title: String = "Saved") -> OfflineEntry {
        OfflineEntry(key: key, title: title, subtitle: "", poster: nil, savedAt: Date(), bytes: 0, state: .done, assets: [],
                     error: nil, localProgress: nil)
    }

    /// A saved movie as the engine leaves it: `detail.json` (the captured item) and one video file.
    private func saveMovie(_ library: OfflineLibrary, account: ServerAccount) async throws -> ItemDetail {
        let json = FakeServer.capture("item-movie")
        let item = try APIClient.decoder.decode(ItemDetail.self, from: json)
        let key = DownloadKey(kind: .movie, id: item.id)
        let assets = [Asset(remotePath: "/api/items/\(item.id)", localBase: "detail"), Asset(remotePath: "/api/device-copies/a/file", localBase: "video-1")]
        await library.upsert(OfflineEntry(key: key, title: item.title, subtitle: "", poster: nil, savedAt: Date(), bytes: 0,
                                          state: .downloading, assets: assets.map { AssetState(asset: $0) }, error: nil, localProgress: nil))
        for (i, (data, type)) in [(json, "application/json"), (Data("mp4".utf8), "video/mp4")].enumerated() {
            let temp = root.appending(path: "seed-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try data.write(to: temp)
            try await library.adoptIncoming(temp, for: TransferID(account: account.storageKey, key: key, asset: i, path: assets[i].localBase),
                                            contentType: type)
        }
        #expect(await library.entry(key)?.state == .done)
        return item
    }

    // MARK: phases

    @Test func offlinePhaseWithDownloads() async throws {
        let server = FakeServer()
        let account = try storedAccount(server)
        let e = engine()
        let library = e.libraries.library(for: account)
        await library.upsert(done(DownloadKey(kind: .album, id: 9)))
        await library.upsert(done(DownloadKey(kind: .book, id: 13)))
        server.offline.withLock { $0 = true }
        let m = model()
        m.attach(e)
        await m.launch()
        #expect(m.phase == .offline)
        await m.downloadCenter.refresh()
        #expect(m.downloadCenter.saved.count == 2)
        #expect(m.downloadCenter.sections.map(\.title) == [L10n.tabMusic, L10n.tabBooks])
    }

    @Test func blockedShowsDownloads() async throws {
        let server = FakeServer()
        let account = try storedAccount(server)
        server.error("GET /api/me", status: 403, message: L10n.remotePasswordless, headers: ["X-Vault-Error": "remote-passwordless"])
        let e = engine()
        let library = e.libraries.library(for: account)
        await library.upsert(done(DownloadKey(kind: .movie, id: 1)))
        await library.upsert(done(DownloadKey(kind: .audiobook, id: 16)))
        let m = model()
        m.attach(e)
        await m.launch()
        #expect(m.phase == .blocked(L10n.remotePasswordless))
        #expect(try tokens.token(for: account) == "tok")
        await m.downloadCenter.refresh()
        #expect(m.downloadCenter.saved.count == 2)
        #expect(m.downloadCenter.sections.map(\.title) == [L10n.tabMovies, L10n.sectionAudiobooks])
    }

    @Test func signedOutOfflineShowsDisabledPicker() async throws {
        let server = FakeServer()
        let account = try storedAccount(server, token: false)
        let e = engine()
        await e.libraries.library(for: account).upsert(done(DownloadKey(kind: .album, id: 9)))
        server.offline.withLock { $0 = true }
        let m = model()
        m.attach(e)
        await m.launch()
        #expect(m.phase == .profiles)
        #expect(m.profilesOffline)
        #expect(m.knownProfiles.map(\.name) == ["A"])
        // signed out, its downloads stay locked
        await m.downloadCenter.refresh()
        #expect(m.downloadCenter.saved.isEmpty)
        // the server answers again: the real picker
        server.offline.withLock { $0 = false }
        await m.refreshAddress()
        #expect(!m.profilesOffline)
        #expect(m.profiles.count == 2)
    }

    /// The offline picker waits for the server: every return to the app (a glance
    /// too) asks the address again, so it moves on at once when it is back.
    @Test func offlinePickerAsksTheAddressAtEveryReturn() async throws {
        let server = FakeServer()
        _ = try storedAccount(server, token: false)
        server.offline.withLock { $0 = true }
        let m = model()
        await m.launch()
        #expect(m.profilesOffline)
        server.offline.withLock { $0 = false }
        // no background in between, no minute passed: still asks
        await m.sceneBecameActive()
        #expect(!m.profilesOffline)
        #expect(m.profiles.count == 2)
    }

    @Test func backOnlineReconciles() async throws {
        let server = FakeServer()
        let account = try storedAccount(server)
        let e = engine()
        let item = try await saveMovie(e.libraries.library(for: account), account: account)
        server.route("GET /api/items/\(item.id)", body: FakeServer.capture("item-movie"))
        server.offline.withLock { $0 = true }
        let m = model()
        m.attach(e)
        await m.launch()
        #expect(m.phase == .offline)
        server.offline.withLock { $0 = false }
        await m.refreshAddress()
        #expect(m.phase == .main)
        await m.reconcileTask?.value
        // the reconciler refreshed the saved item's detail
        #expect(server.requests.contains { $0.method == "GET" && $0.path == "/api/items/\(item.id)" })
    }

    /// The reconcile asks about every download: coming back to the app refreshes Главная without waiting for it.
    @Test func foregroundRefreshDoesNotWaitForTheReconcile() async throws {
        let server = FakeServer()
        let account = try storedAccount(server)
        let e = engine()
        let item = try await saveMovie(e.libraries.library(for: account), account: account)
        server.route("GET /api/home", body: FakeServer.capture("home"))
        let m = model()
        m.attach(e)
        await m.launch()
        #expect(m.phase == .main)
        #expect(!m.consume(APIError.offline))
        // the detail of the saved item takes its time
        let detail = FakeServer.capture("item-movie"), path = "/api/items/\(item.id)"
        server.respond { $0.path == path ? ((200, [:], detail), 60) : nil }
        let started = ContinuousClock.now
        await m.sceneBecameActive()
        #expect(ContinuousClock.now - started < .seconds(30))
        #expect(m.home != nil)
        #expect(m.reconcileTask != nil)
        m.reconcileTask?.cancel()
    }

    // MARK: offline opening

    @Test(.mediaCenter) func savedVideoOpensWithoutTheServer() async throws {
        let server = FakeServer()
        let account = try storedAccount(server)
        server.error("GET /api/me", status: 403, message: L10n.remotePasswordless, headers: ["X-Vault-Error": "remote-passwordless"])
        let e = engine()
        let item = try await saveMovie(e.libraries.library(for: account), account: account)
        let m = model()
        m.attach(e)
        await m.launch()
        #expect(m.phase == .blocked(L10n.remotePasswordless))
        let player = FakeEngine()
        m.makePlayerEngine = { player }
        let before = server.requests.count
        m.perform(.playVideo(itemId: item.id, fileId: nil, fromStart: false))
        await m.videoTask?.value
        let video = try #require(m.video)
        #expect(video.item?.id == item.id)
        #expect(video.isLocal)
        #expect(video.error == nil)
        // neither the item nor its progress was asked for
        #expect(server.requests.count == before)
        video.close()
    }

    @Test func savedBookOpensWithoutTheServer() async throws {
        let server = FakeServer()
        let account = try storedAccount(server)
        server.error("GET /api/me", status: 403, message: L10n.remotePasswordless, headers: ["X-Vault-Error": "remote-passwordless"])
        let e = engine()
        let library = e.libraries.library(for: account)
        let json = FakeServer.capture("book")
        let book = try APIClient.decoder.decode(BookDetail.self, from: json)
        let key = DownloadKey(kind: .book, id: book.card.id)
        let assets = [Asset(remotePath: "/api/books/\(book.card.id)", localBase: "detail"),
                      Asset(remotePath: "/api/stream/\(book.readFileId)", localBase: "book", fileId: book.readFileId)]
        await library.upsert(OfflineEntry(key: key, title: book.card.title, subtitle: "", poster: nil, savedAt: Date(), bytes: 0,
                                          state: .downloading, assets: assets.map { AssetState(asset: $0) }, error: nil,
                                          localProgress: LocalProgress(positionMs: nil, durationMs: nil, locator: "page:3", fraction: 0.5, at: Date())))
        for (i, (data, type)) in [(json, "application/json"), (Data("%PDF".utf8), "application/pdf")].enumerated() {
            let temp = root.appending(path: "seed-\(UUID().uuidString)")
            try data.write(to: temp)
            try await library.adoptIncoming(temp, for: TransferID(account: account.storageKey, key: key, asset: i, path: assets[i].localBase),
                                            contentType: type)
        }
        let m = model()
        m.attach(e)
        await m.launch()
        #expect(m.phase == .blocked(L10n.remotePasswordless))
        let before = server.requests.count
        let services = try #require(m.makeReaderServices(bookId: book.card.id))
        let opened = try await services.loadBook()
        // the saved page with this device's resume point
        #expect(opened.card.id == book.card.id)
        #expect(opened.progress?.locator == "page:3")
        let file = try await services.source.file(fileId: book.readFileId) { _ in }
        #expect(!file.temporary)
        #expect(server.requests.count == before)
    }

    @Test func savedBookPageOpensWithoutTheServer() async throws {
        let server = FakeServer()
        let account = try storedAccount(server)
        let e = engine()
        let library = e.libraries.library(for: account)
        let json = FakeServer.capture("book")
        let book = try APIClient.decoder.decode(BookDetail.self, from: json)
        let key = DownloadKey(kind: .book, id: book.card.id)
        let asset = Asset(remotePath: "/api/books/\(book.card.id)", localBase: "detail")
        await library.upsert(OfflineEntry(key: key, title: book.card.title, subtitle: "", poster: nil, savedAt: Date(), bytes: 0,
                                          state: .downloading, assets: [AssetState(asset: asset)], error: nil,
                                          localProgress: LocalProgress(positionMs: nil, durationMs: nil, locator: "page:3", fraction: 0.5, at: Date())))
        let temp = root.appending(path: "seed-\(UUID().uuidString)")
        try json.write(to: temp)
        try await library.adoptIncoming(temp, for: TransferID(account: account.storageKey, key: key, asset: 0, path: asset.localBase),
                                        contentType: "application/json")
        let m = model()
        m.attach(e)
        await m.launch()
        #expect(m.phase == .main)
        // the server goes away: the page of the saved book still opens, with this device's resume point
        server.offline.withLock { $0 = true }
        let page = PageLoader<BookDetail>()
        await page.load(bookId: book.card.id, model: m, notFound: L10n.bookNotFound, fallback: L10n.bookLoadFailed)
        #expect(page.value?.card.id == book.card.id)
        #expect(page.value?.progress?.locator == "page:3")
        #expect(page.error == nil)
        // a saved copy is not an answer from the server
        #expect(m.isOffline)
        // a book that is not saved shows the failure, as before
        let other = PageLoader<BookDetail>()
        await other.load(bookId: 999, model: m, notFound: L10n.bookNotFound, fallback: L10n.bookLoadFailed)
        #expect(other.value == nil)
        #expect(other.error != nil)
    }

    @Test func localProgressWrittenForSavedItem() async throws {
        let server = FakeServer()
        let account = try storedAccount(server)
        let e = engine()
        let library = e.libraries.library(for: account)
        let item = try await saveMovie(library, account: account)
        server.offline.withLock { $0 = true }
        let m = model()
        m.attach(e)
        await m.launch()
        let sync = try #require(m.progressSync())
        await sync.record(PendingProgress(itemId: item.id, userId: account.userId, at: Date(), positionMs: 42_000, durationMs: 90_000))
        var stored: LocalProgress?
        await eventually {
            stored = await library.entry(DownloadKey(kind: .movie, id: item.id))?.localProgress
            return stored != nil
        }
        #expect(stored?.positionMs == 42_000)
        #expect(stored?.durationMs == 90_000)
    }

    // MARK: actions

    @Test func removeGoesToTheEngine() async throws {
        let server = FakeServer()
        let account = try storedAccount(server)
        let e = engine()
        let key = DownloadKey(kind: .album, id: 9)
        await e.libraries.library(for: account).upsert(done(key))
        let m = model()
        m.attach(e)
        await m.launch()
        #expect(m.phase == .main)
        await m.downloadCenter.refresh()
        #expect(m.downloadCenter.state(for: key) == .done)
        m.perform(.removeDownload(key))
        await m.downloadCenter.lastAction?.value
        #expect(await e.libraries.library(for: account).entry(key) == nil)
        #expect(m.downloadCenter.state(for: key) == .none)
    }

    // MARK: states and words

    @Test func entryStateMapping() {
        func entry(_ state: OfflineEntry.State, done: Int64 = 0, error: DownloadFailure? = nil, prepare: Double? = nil) -> OfflineEntry {
            let asset = AssetState(asset: Asset(remotePath: "/x", localBase: "video-1", expectedBytes: 1000), doneBytes: done)
            return OfflineEntry(key: DownloadKey(kind: .movie, id: 1), title: "", subtitle: "", poster: nil, savedAt: Date(), bytes: 0,
                                state: state, assets: [asset], error: error, localProgress: nil, prepareProgress: prepare)
        }
        #expect(DownloadCenter.state(of: nil) == .none)
        #expect(DownloadCenter.state(of: entry(.queued)) == .preparing(0))
        #expect(DownloadCenter.state(of: entry(.preparing, prepare: 0.3)) == .preparing(0.3))
        #expect(DownloadCenter.state(of: entry(.downloading, done: 250)) == .downloading(0.25))
        #expect(DownloadCenter.state(of: entry(.interrupted)) == .interrupted)
        #expect(DownloadCenter.state(of: entry(.failed, error: .noSpace)) == .failed(.noSpace))
        #expect(DownloadCenter.state(of: entry(.failed)) == .failed(.other))
        #expect(DownloadCenter.state(of: entry(.done)) == .done)
    }

    @Test func saveButtonStates() {
        #expect(SaveText.status(.none) == "Сохранить на устройство")
        #expect(SaveText.status(.preparing(0.427)) == "Подготовка копии · 42\u{00A0}%")
        #expect(SaveText.status(.downloading(0.42)) == "Сохраняется… 42\u{00A0}%")
        #expect(SaveText.status(.done) == "На этом устройстве")
        #expect(SaveText.status(.interrupted) == "Сохранение прервано")
        #expect(SaveText.status(.failed(.noSpace)) == "На устройстве не хватает места")
        #expect(SaveText.actions(.none).map(\.title) == ["Сохранить на устройство"])
        #expect(SaveText.actions(.preparing(0)).map(\.title) == ["Отменить сохранение"])
        #expect(SaveText.actions(.downloading(0.5)).map(\.title) == ["Отменить сохранение"])
        #expect(SaveText.actions(.done).map(\.title) == ["Удалить с устройства"])
        #expect(SaveText.actions(.interrupted).map(\.title) == ["Повторить", "Отменить сохранение"])
        #expect(SaveText.actions(.failed(.other)).map(\.title) == ["Повторить", "Отменить сохранение"])
        #expect(SaveText.menuLabel == "Сохранить на устройство")
    }

    @Test func firstTapSavesWithoutAMenu() {
        // not saved: the tap itself is «Сохранить на устройство» (no menu that only repeats it)
        #expect(SaveText.directAction(.none) == .save)
        for state: SaveState in [.preparing(0.1), .downloading(0.5), .done, .interrupted, .failed(.other)] {
            #expect(SaveText.directAction(state) == nil, "\(state) opens the menu")
        }
    }

    /// A menu says what can be done, not how far a save got: its words and the
    /// phases it reads stay put while the bytes arrive (a menu is rebuilt by every change).
    @Test func menuWordsLeaveOutTheProgress() {
        #expect(SaveText.phase(.preparing(0.4)) == "Подготовка копии")
        #expect(SaveText.phaseLine(.preparing(0.4), applied: QualityInfo(selected: "480", applied: "480", remote: false)) == "Подготовка копии")
        #expect(SaveText.phase(.downloading(0.42)) == "Сохраняется…")
        #expect(SaveText.phase(.done) == SaveText.status(.done))
        #expect(SaveText.phase(.preparing(0.1)) == SaveText.phase(.preparing(0.9)))
        #expect(SaveText.phaseLine(.none, applied: nil) == "Сохранить на устройство")
        #expect(SaveState.downloading(0.7).withoutProgress == .downloading(0))
        #expect(SaveState.failed(.noSpace).withoutProgress == .failed(.noSpace))
    }

    @Test func phasesChangeWithThePhaseNotWithTheProgress() {
        func entry(_ state: OfflineEntry.State, done: Int64) -> OfflineEntry {
            let asset = AssetState(asset: Asset(remotePath: "/x", localBase: "video-1", expectedBytes: 1000), doneBytes: done)
            return OfflineEntry(key: DownloadKey(kind: .movie, id: 1), title: "", subtitle: "", poster: nil, savedAt: Date(timeIntervalSince1970: 1),
                                bytes: 0, state: state, assets: [asset], error: nil, localProgress: nil)
        }
        let key = DownloadKey(kind: .movie, id: 1)
        let center = DownloadCenter(defaults: defaults, tokens: tokens)
        center.showDemo([entry(.downloading, done: 100)], free: 0, others: 0)
        #expect(center.phase(for: key) == .downloading(0))
        #expect(center.state(for: key) == .downloading(0.1))

        let fired = Mutex(false)
        withObservationTracking {
            _ = center.phase(for: key)
            _ = center.appliedQuality(for: key)
            _ = center.keep(key)
        } onChange: { fired.withLock { $0 = true } }
        // a second later: further along
        center.showDemo([entry(.downloading, done: 600)], free: 0, others: 0)
        #expect(center.state(for: key) == .downloading(0.6))
        #expect(!fired.withLock { $0 }, "a tick of the download changed what a menu reads")
        // the phase changes: now it does
        center.showDemo([entry(.done, done: 1000)], free: 0, others: 0)
        #expect(center.phase(for: key) == .done)
        #expect(fired.withLock { $0 })
    }

    @Test func failureMessages() {
        #expect(SaveText.failure(.noSpace) == "На устройстве не хватает места")
        #expect(SaveText.failure(.serverNoSpace) == "На сервере не хватает места для копии")
        #expect(SaveText.failure(.tooMany) == "Слишком много копий в очереди. Дождитесь готовых.")
        #expect(SaveText.failure(.http(500)) == "Не удалось сохранить на устройство")
        #expect(SaveText.failure(.other) == "Не удалось сохранить на устройство")
    }

    @Test func wifiToggleDefaultsOn() {
        let center = DownloadCenter(defaults: defaults, tokens: tokens)
        #expect(center.wifiOnly)
        center.wifiOnly = false
        #expect(defaults.object(forKey: DownloadEngine.wifiOnlyKey) as? Bool == false)
        #expect(!DownloadCenter(defaults: defaults, tokens: tokens).wifiOnly)
    }

    /// A held copy is in no list, but its files are on the phone: they are counted, and go with their season.
    @Test func aHeldEpisodeIsCountedAndGoesWithItsSeason() async throws {
        let account = ServerAccount(serverId: "srv-1", addresses: [URL(string: "http://vault.test:8420")!], userId: 1, userName: "A", avatar: "grad-1")
        try tokens.save("tok", for: account)
        AccountStore(defaults: defaults).save(account)
        let e = engine()
        let library = e.libraries.library(for: account)
        let key = DownloadKey(kind: .episode, id: 7)
        await library.upsert(OfflineEntry(key: key, title: "E", subtitle: "", poster: nil, savedAt: Date(), bytes: 0, state: .downloading,
                                          assets: [AssetState(asset: Asset(remotePath: "/api/device-copies/a/file", localBase: "video-1"), doneBytes: 500, finished: true)],
                                          error: nil, localProgress: nil, group: EpisodeGroup(seriesId: 4, seriesTitle: "S", season: 1, episode: 2)))
        _ = await library.noteMissing(key, at: Date())
        let center = DownloadCenter(defaults: defaults, tokens: tokens)
        center.use(e)
        center.show(account)
        await center.refresh()
        #expect(center.entries.isEmpty)
        #expect(center.usedBytes == 500)
        center.removeSeason(seriesId: 4, season: 1, episodes: [])
        _ = await eventually { await library.entry(key) == nil }
        #expect(await library.entry(key) == nil)
    }

    /// The switch reaches the transfers under way, not only the next ones.
    @Test func wifiTogglePassesToTheEngine() async throws {
        let account = ServerAccount(serverId: "srv-1", addresses: [URL(string: "http://vault.test:8420")!], userId: 1, userName: "A", avatar: "grad-1")
        let transport = NullTransport()
        let engine = DownloadEngine(transport: transport, libraries: OfflineLibraries(root: root), tokens: tokens,
                                    accounts: { [account] }, defaults: defaults)
        await engine.useResolver(AddressResolver(addresses: account.addresses, serverId: "srv-1", probe: { _ in "srv-1" }), for: "srv-1")
        let center = DownloadCenter(defaults: defaults, tokens: tokens)
        center.use(engine)
        let key = DownloadKey(kind: .book, id: 15)
        await engine.save(DownloadRequest(key: key, title: "B", subtitle: ""), assets: [Asset(remotePath: "/api/stream/11", localBase: "book")],
                          account: account)
        #expect(await engine.runningTransfers().count == 1)
        center.wifiOnly = true // as it was
        center.wifiOnly = false
        await eventually { !transport.cancelled.withLock { $0.isEmpty } }
        #expect(transport.cancelled.withLock { $0 } == [1])
    }

    @Test func demoOfflineEntriesDecode() throws {
        let saved = try DemoData.decode(DemoData.Offline.self, "offline-entries")
        let center = DownloadCenter(defaults: defaults, tokens: tokens)
        center.showDemo(saved.entries, free: saved.free, others: saved.others)
        #expect(center.sections.map(\.title) == [L10n.tabMovies, L10n.tabSeries, L10n.tabMusic, L10n.tabBooks, L10n.sectionAudiobooks, L10n.kindManga])
        #expect(SaveText.status(center.state(for: DownloadKey(kind: .movie, id: 1))) == "Сохраняется… 42\u{00A0}%")
        #expect(center.state(for: DownloadKey(kind: .album, id: 9)) == .done)
        // a song saved alone sits in «Музыка» with the albums
        #expect(center.sections[2].entries.map(\.key.description) == ["track:21", "album:9"])
        #expect(center.activeCount == 1)
        for route in ["downloads", "offline-home", "detail-saving", "video-quality", "album-saved", "home-saving"] {
            #expect(DemoMode.routes.contains(route))
        }
    }

    @Test func videoQualityChoices() {
        #expect(VideoQualityText.choices.map(\.id) == ["auto", "original", "1080", "720", "480"])
        #expect(VideoQualityText.choices.first?.title == "Авто")
        #expect(VideoQualityText.applied(QualityInfo(selected: "auto", applied: "720", remote: true)) == "Авто · 720p")
        #expect(VideoQualityText.applied(QualityInfo(selected: "480", applied: "480", remote: true)) == "480p")
    }

    // «Экономия трафика»: the save sheet reads 480p as the default («Экономия трафика · по умолчанию»), with the download
    // arrow like every row (nothing is ticked: a tap saves at any of them); off, no row is the default.
    @Test func videoQualitySheetMarksFourEightyAsTheDefaultUnderTheDataSaver() {
        #expect(VideoQualityText.preselected(dataSaver: true) == "480")
        #expect(VideoQualityText.preselected(dataSaver: false) == nil)
        #expect(VideoQualityText.choices.map(\.id).contains("480") && VideoQualityText.choices.map(\.id).contains("1080"))
        let choices = VideoQualityText.choices
        func detail(_ id: String, _ saver: Bool) -> String? { VideoQualityText.detail(choices.first { $0.id == id }!, dataSaver: saver) }
        #expect(detail("480", true) == "По умолчанию")
        #expect(detail("480", false) == nil)
        #expect(detail("1080", true) == nil)
        #expect(detail("original", true) == nil && detail("original", false) == nil)
    }

    // MARK: fix round 1

    /// The series fixture's first episode as its own page (the movie capture with the episode's card).
    private func episodeDetail(_ ep: Episode) throws -> Data {
        var item = try APIClient.decoder.decode(ItemDetail.self, from: FakeServer.capture("item-movie"))
        item.card = ep.card
        return try APIClient.encoder.encode(item)
    }

    @Test func episodeSavedFromSeriesPage() async throws {
        let server = FakeServer()
        let account = try storedAccount(server)
        let series = try APIClient.decoder.decode(ItemDetail.self, from: FakeServer.capture("item-series"))
        let ep = try #require(series.seasons.flatMap(\.episodes).first)
        server.route("GET /api/items/\(ep.id)", body: try episodeDetail(ep))
        let e = engine()
        let m = model()
        m.attach(e)
        await m.launch()
        #expect(m.phase == .main)
        let key = DownloadKey(kind: .episode, id: ep.id)
        #expect(m.downloadCenter.state(for: key) == .none)
        // the episode tile's menu → the quality sheet → «Сохранить на устройство»
        m.askQuality(page: series.id, item: ep.id, title: ep.title)
        #expect(m.qualitySheet?.itemId == ep.id)
        await m.saveVideo(itemId: ep.id, quality: "480")
        #expect(m.qualitySheet == nil)
        #expect(server.requests.contains { $0.path == "/api/items/\(ep.id)" })
        var entry: OfflineEntry?
        await eventually {
            entry = await e.libraries.library(for: account).entry(key)
            return entry != nil
        }
        #expect(entry?.key == key)
        #expect(entry?.quality == "480")
        #expect(EpisodeSave.key(ep) == key)
    }

    @Test func screenRequestFirstStillReconciles() async throws {
        let server = FakeServer()
        let account = try storedAccount(server)
        let e = engine()
        let library = e.libraries.library(for: account)
        let item = try await saveMovie(library, account: account)
        let key = DownloadKey(kind: .movie, id: item.id)
        // watched offline long ago on this device; the server has a newer point from another device
        await library.setLocalProgress(LocalProgress(positionMs: 1000, durationMs: 6000, locator: nil, fraction: nil,
                                                     at: Date(timeIntervalSince1970: 1000)), for: key)
        server.route("GET /api/items/\(item.id)", body: FakeServer.capture("item-movie"))
        server.route("GET /api/progress/\(item.id)", body: FakeServer.capture("progress"))
        server.route("GET /api/home", body: FakeServer.capture("home"))
        let m = model()
        m.attach(e)
        await m.launch()
        #expect(m.phase == .main)
        // a request finds the server gone (MainView stays, the banner shows)
        #expect(!m.consume(APIError.offline))
        #expect(m.isOffline)
        // the screen's own «Повторить» reaches the server first
        await m.loadHome()
        #expect(!m.isOffline)
        await m.reconcileTask?.value
        #expect(await library.entry(key)?.localProgress?.positionMs == 2500)
        // the probe that follows does not reconcile again
        await m.refreshAddress()
        await m.reconcileTask?.value
        #expect(server.requests.filter { $0.path == "/api/progress/\(item.id)" }.count == 1)
    }

    @Test func failedReconcileIsRetried() async throws {
        let server = FakeServer()
        let account = try storedAccount(server)
        let e = engine()
        _ = try await saveMovie(e.libraries.library(for: account), account: account)
        let m = model()
        m.attach(e)
        await m.launch()
        #expect(m.phase == .main)
        #expect(!m.consume(APIError.offline))
        #expect(m.needsReconcile)
        // the reconciler's health check fails: the period is not settled
        server.offline.withLock { $0 = true }
        await m.reconcileIfNeeded()?.value
        #expect(m.needsReconcile)
        // the server answers again: it runs (and is settled)
        server.offline.withLock { $0 = false }
        await m.refreshAddress()
        await m.reconcileTask?.value
        #expect(!m.needsReconcile)
        // remembered across launches while unsettled
        #expect(!model().needsReconcile)
    }

    /// A copy held on a «not found» answer is asked about again without another loss of the server: otherwise it
    /// would stay hidden (or never be confirmed gone) on a device that stays online.
    @Test func aHeldCopyIsAskedAboutAgainLater() async throws {
        let server = FakeServer()
        let account = try storedAccount(server)
        let e = engine()
        let library = e.libraries.library(for: account)
        let item = try await saveMovie(library, account: account)
        let key = DownloadKey(kind: .movie, id: item.id)
        server.error("GET /api/items/\(item.id)", status: 404, message: "Не найдено")
        let m = model()
        m.attach(e)
        await m.launch()
        #expect(m.phase == .main)
        #expect(!m.consume(APIError.offline))
        await m.reconcileIfNeeded()?.value
        #expect(await library.entry(key)?.missing?.count == 1)
        #expect(!m.needsReconcile)
        // not at once
        #expect(m.reconcileIfNeeded() == nil)
        // the time has come, with no loss of the server between
        defaults.set(Date().addingTimeInterval(-1), forKey: AppModel.recheckKey(account))
        server.route("GET /api/items/\(item.id)", body: FakeServer.capture("item-movie"))
        await m.reconcileIfNeeded()?.value
        #expect(await library.entry(key)?.missing == nil)
        #expect(defaults.object(forKey: AppModel.recheckKey(account)) == nil)
        #expect(m.reconcileIfNeeded() == nil)
    }

    @Test func offlineDuringReconcileIsNotSwallowed() async throws {
        let server = FakeServer()
        let account = try storedAccount(server)
        let e = engine()
        _ = try await saveMovie(e.libraries.library(for: account), account: account)
        let m = model()
        m.attach(e)
        await m.launch()
        #expect(m.phase == .main)
        #expect(!m.consume(APIError.offline))
        // the reconcile starts; a new failure lands before it ends
        let running = try #require(m.reconcileIfNeeded())
        #expect(!m.consume(APIError.offline))
        await running.value
        // that later period is still owed its own reconcile
        #expect(m.needsReconcile)
        m.noteOnline()
        await m.reconcileTask?.value
        #expect(!m.needsReconcile)
    }

    @Test func reconcileFlagIsPerAccount() async throws {
        let server = FakeServer()
        let account = try storedAccount(server)
        let m = model()
        await m.launch()
        #expect(m.phase == .main)
        #expect(!m.consume(APIError.offline))
        #expect(m.needsReconcile)
        // another profile on this server owes nothing: its reconcile cannot settle the first one's period
        let other = ServerAccount(serverId: "srv-1", addresses: account.addresses, userId: 7, userName: "B", avatar: "grad-2")
        m.account = other
        #expect(!m.needsReconcile)
        m.account = account
        #expect(m.needsReconcile)
    }

    @Test func noEngineReconcileSettlesWithARejectedWrite() async throws {
        let server = FakeServer()
        _ = try storedAccount(server)
        server.error("PUT /api/progress/5", status: 400, message: "bad")
        let m = model()
        await m.launch()
        #expect(m.phase == .main)
        let sync = try #require(m.progressSync())
        await sync.record(PendingProgress(itemId: 5, userId: 1, at: Date(), positionMs: 1000, durationMs: 9000))
        #expect(!m.consume(APIError.offline))
        // no saved library here: the queue is sent; the 400 stays queued, but the server answered
        await m.reconcileIfNeeded()?.value
        #expect(server.requests.contains { $0.method == "PUT" && $0.path == "/api/progress/5" })
        #expect(!m.needsReconcile)
        #expect(m.reconcileIfNeeded() == nil)
    }

    @Test func appliedQualityShownWhileSaving() {
        var entry = OfflineEntry(key: DownloadKey(kind: .movie, id: 1), title: "Fixture One", subtitle: "", poster: nil, savedAt: Date(),
                                 bytes: 0, state: .downloading,
                                 assets: [AssetState(asset: Asset(remotePath: "/x", localBase: "video-1", expectedBytes: 1000), doneBytes: 420)],
                                 error: nil, localProgress: nil)
        #expect(DownloadRow.detail(entry, state: .downloading(0.42)) == "Сохраняется… 42\u{00A0}%")
        entry.appliedQuality = QualityInfo(selected: "auto", applied: "720", remote: true)
        #expect(DownloadRow.detail(entry, state: .downloading(0.42)) == "Сохраняется… 42\u{00A0}% · Авто · 720p")
        // the copy being made: short, the quality joins once the file comes
        #expect(DownloadRow.detail(entry, state: .preparing(0.1)) == "Подготовка копии · 10\u{00A0}%")
        #expect(SaveText.statusLine(.preparing(0.1), applied: entry.appliedQuality) == "Подготовка копии · 10\u{00A0}%")
        #expect(SaveText.statusLine(.preparing(0), applied: entry.appliedQuality) == "Подготовка копии")
        #expect(SaveText.statusLine(.none, applied: nil) == "Сохранить на устройство")
    }

    @Test func kidCannotRemoveOtherProfiles() async throws {
        let server = FakeServer()
        server.route("GET /api/me", body: FakeServer.capture("me-kid"))
        let account = try storedAccount(server)
        let other = ServerAccount(serverId: "srv-1", addresses: account.addresses, userId: 7, userName: "B", avatar: "grad-2")
        let e = engine()
        let key = DownloadKey(kind: .album, id: 9)
        await e.libraries.library(for: other).upsert(done(key))
        let m = model()
        m.attach(e)
        await m.launch()
        #expect(m.me?.isKid == true)
        #expect(!m.canRemoveOtherProfiles)
        m.removeOtherProfiles()
        await m.downloadCenter.lastAction?.value
        #expect(FileManager.default.fileExists(atPath: e.libraries.root.appending(path: other.storageKey).appending(path: "manifest.json").path(percentEncoded: false)))
        // an adult may
        m.me = try APIClient.decoder.decode(Me.self, from: FakeServer.capture("me"))
        #expect(m.canRemoveOtherProfiles)
        m.removeOtherProfiles()
        await m.downloadCenter.lastAction?.value
        #expect(!FileManager.default.fileExists(atPath: e.libraries.root.appending(path: other.storageKey).path(percentEncoded: false)))
    }
    // MARK: a single song

    @Test(.mediaCenter) func savedSongInMusicShelf() async throws {
        let server = FakeServer()
        let account = try storedAccount(server)
        let e = engine()
        let library = e.libraries.library(for: account)
        await library.upsert(done(DownloadKey(kind: .album, id: 9), title: "Fixture Album"))
        try await Task.sleep(for: .milliseconds(20)) // the song is saved later
        let song = NowPlayingTests.song42
        let key = DownloadKey(kind: .track, id: 42)
        let assets = [Asset(remotePath: "/api/music/tracks/42", localBase: "detail"), Asset(remotePath: "/api/tracks/42/stream", localBase: "track-42")]
        await library.upsert(OfflineEntry(key: key, title: song.title, subtitle: song.artist, poster: nil, savedAt: Date(), bytes: 0,
                                          state: .downloading, assets: assets.map { AssetState(asset: $0) }, error: nil, localProgress: nil))
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for (i, (data, type)) in [(try APIClient.encoder.encode(song), "application/json"), (Data("aac".utf8), "audio/aac")].enumerated() {
            let temp = root.appending(path: "seed-\(UUID().uuidString)")
            try data.write(to: temp)
            try await library.adoptIncoming(temp, for: TransferID(account: account.storageKey, key: key, asset: i, path: assets[i].localBase),
                                            contentType: type)
        }
        let m = model()
        m.attach(e)
        await m.launch()
        await m.downloadCenter.refresh()
        // «Музыка» holds the albums and the songs, newest first
        let music = try #require(m.downloadCenter.sections.first { $0.kind == .album })
        #expect(music.title == L10n.tabMusic)
        #expect(music.entries.map(\.key) == [key, DownloadKey(kind: .album, id: 9)])
        #expect(m.downloadCenter.sections.count == 1)
        #expect(m.downloadCenter.savedSections.first?.entries.map(\.key) == [key, DownloadKey(kind: .album, id: 9)])
        #expect(EntryArtwork.icon(.track) == "music.note")
        #expect(SaveText.detail(.track) == L10n.listenOffline)

        // a tap plays that one song, from the device
        m.audio.makeEngine = { FakeAudioEngine() }
        let entry = try #require(m.downloadCenter.entry(key))
        await m.openSaved(entry)
        await m.audioTask?.value
        await m.audio.settle()
        #expect(m.savedError == nil)
        #expect(m.audio.queue.items.map(\.trackId) == [42])
        m.audio.stop()
    }
    @Test func songTapPerState() {
        // finished: plays from the device, online or not
        #expect(DownloadsView.songTap(.done, online: true) == .playSaved)
        #expect(DownloadsView.songTap(.done, online: false) == .playSaved)
        // unfinished, online: plays from the server
        for state: SaveState in [.preparing(0), .downloading(0.4), .interrupted, .failed(.other)] {
            #expect(DownloadsView.songTap(state, online: true) == .playOnline, "\(state)")
        }
        // unfinished, offline: a stopped save is «Повторить» (the row's first action); a running one only shows its progress
        #expect(DownloadsView.songTap(.interrupted, online: false) == .retry)
        #expect(DownloadsView.songTap(.failed(.noSpace), online: false) == .retry)
        #expect(DownloadsView.songTap(.preparing(0.1), online: false) == nil)
        #expect(DownloadsView.songTap(.downloading(0.5), online: false) == nil)
    }

    @Test(.mediaCenter) func unfinishedSongTap() async throws {
        let server = FakeServer()
        let account = try storedAccount(server)
        let e = engine()
        let library = e.libraries.library(for: account)
        let song = NowPlayingTests.song42
        let key = DownloadKey(kind: .track, id: 42)
        await library.upsert(OfflineEntry(key: key, title: song.title, subtitle: song.artist, poster: nil, savedAt: Date(), bytes: 0,
                                          state: .downloading,
                                          assets: [AssetState(asset: Asset(remotePath: "/api/tracks/42/stream", localBase: "track-42"))],
                                          error: nil, localProgress: nil))
        server.route("GET /api/music/tracks/42", body: try APIClient.encoder.encode(song))
        let m = model()
        m.attach(e)
        await m.launch()
        m.audio.makeEngine = { FakeAudioEngine() }
        await m.downloadCenter.refresh()
        let entry = try #require(m.downloadCenter.entry(key))

        // offline while it saves: nothing to play, no stale error for the offline home
        m.isOffline = true
        await m.openSong(entry)
        #expect(m.savedError == nil)
        #expect(m.audio.content == nil)

        // online: the song plays from the server
        m.isOffline = false
        await m.openSong(entry)
        await m.audioTask?.value
        await m.audio.settle()
        #expect(m.savedError == nil)
        #expect(m.audio.queue.items.map(\.trackId) == [42])
        m.audio.stop()

        // failed and offline: the tap retries it
        var failed = entry
        failed.state = .failed
        failed.error = .other
        await library.upsert(failed)
        await m.downloadCenter.refresh()
        m.isOffline = true
        await m.openSong(try #require(m.downloadCenter.entry(key)))
        await m.downloadCenter.lastAction?.value
        #expect(m.savedError == nil)
        #expect(await library.entry(key)?.state == .downloading) // «Повторить» went to the engine
    }

    // MARK: season downloads

    private func seasonEntry(_ id: Int64, _ state: OfflineEntry.State, season: Int = 1, no: Int, series: Int64 = 4,
                             title: String = "Fixture Show") -> OfflineEntry {
        OfflineEntry(key: DownloadKey(kind: .episode, id: id), title: "E\(no)", subtitle: "", poster: nil, savedAt: Date(), bytes: 0,
                     state: state, assets: [], error: nil, localProgress: nil,
                     group: EpisodeGroup(seriesId: series, seriesTitle: title, season: season, episode: no))
    }

    @Test func seasonProgressStates() {
        let ids: [Int64] = [6, 7, 8]
        #expect(DownloadCenter.season(ids, entries: [], queued: []).state == .none)
        let partial = DownloadCenter.season(ids, entries: [seasonEntry(6, .done, no: 1)], queued: [])
        #expect(partial.state == .partial)
        #expect(partial.done == 1)
        let queued = [QueuedDownload(request: DownloadRequest(key: DownloadKey(kind: .episode, id: 8), title: "E3", subtitle: ""),
                                     origin: .season, addedAt: Date())]
        let active = DownloadCenter.season(ids, entries: [seasonEntry(6, .done, no: 1), seasonEntry(7, .downloading, no: 2)], queued: queued)
        #expect(active.state == .active)
        #expect(active.active == 2)
        #expect(active.fraction > 0.33 && active.fraction < 0.34)
        let done = DownloadCenter.season(ids, entries: ids.enumerated().map { seasonEntry($1, .done, no: $0 + 1) }, queued: [])
        #expect(done.state == .done)
        let season = Season(id: 5, number: 2, title: "", episodes: [])
        #expect(SeasonSaveBar.title(season, partial) == "Скачать сезон 2")
        #expect(SeasonSaveBar.title(season, active) == "Сохранено 1 из 3")
        #expect(SeasonSaveBar.title(season, done) == "Сезон на устройстве")
        #expect(L10n.downloadSeason(0) == "Скачать спецвыпуски")
    }

    /// The ↓ of a series page lists the title's saves under way, every season,
    /// each with its own cancel; saved episodes and other titles are not in it.
    @Test func titleDownloadsListTheSeriesSavesUnderWay() {
        var failed = seasonEntry(9, .failed, season: 2, no: 1)
        failed.error = .other
        let entries = [seasonEntry(6, .done, no: 1), seasonEntry(7, .preparing, no: 2), seasonEntry(8, .downloading, no: 3), failed,
                       seasonEntry(20, .downloading, no: 1, series: 5, title: "Other")]
        let queued = [QueuedDownload(request: DownloadRequest(key: DownloadKey(kind: .episode, id: 10), title: "E4", subtitle: "",
                                                              group: EpisodeGroup(seriesId: 4, seriesTitle: "Fixture Show", season: 1, episode: 4)),
                                     origin: .season, addedAt: Date())]
        let rows = DownloadCenter.activeRows(seriesId: 4, groups: DownloadCenter.seasonGroups(entries: entries, queued: queued))
        #expect(rows.map(\.entry.key.id) == [7, 8, 10, 9])
        #expect(rows.map(\.pending) == [false, false, true, false])
        #expect(DownloadCenter.activeRows(seriesId: 6, groups: DownloadCenter.seasonGroups(entries: entries, queued: queued)).isEmpty)
        // the season's own row when none of it runs
        #expect(TitleDownloadsPanel.seasonAction(SeasonProgress(total: 3, done: 0, active: 0, fraction: 0)) == .download)
        #expect(TitleDownloadsPanel.seasonAction(SeasonProgress(total: 3, done: 1, active: 0, fraction: 0.3)) == .download)
        #expect(TitleDownloadsPanel.seasonAction(SeasonProgress(total: 3, done: 3, active: 0, fraction: 1)) == .remove)
        #expect(TitleDownloadsPanel.seasonAction(SeasonProgress(total: 3, done: 1, active: 2, fraction: 0.5)) == nil)
    }

    /// Owner 14.12: «Загрузки» showed a grey glyph until the file was saved. The server's art
    /// shows meanwhile; the saved cover (fetched first) wins once it is on the device.
    @Test func downloadArtworkUsesTheServersArtUntilTheCoverIsSaved() {
        let file = URL(fileURLWithPath: "/tmp/cover.jpg")
        #expect(EntryArtwork.source(local: nil, poster: "/api/images/local/4/poster") == .server("/api/images/local/4/poster"))
        #expect(EntryArtwork.source(local: file, poster: "/api/images/local/4/poster") == .file(file))
        #expect(EntryArtwork.source(local: nil, poster: nil) == .glyph)
        #expect(EntryArtwork.source(local: nil, poster: "") == .glyph)
    }

    /// Owner 14.12: «Подготовка копии · 45 %» / "Preparing copy · 45%", nothing more while the server makes it.
    @Test func preparingCopyIsShortInBothLanguages() {
        #expect(L10n.preparingCopy(45) == "Подготовка копии · 45\u{00A0}%")
        #expect(L10n.preparingCopy(0) == "Подготовка копии")
        #expect(L10n.translate("Подготовка копии", to: "en") == "Preparing copy")
        #expect(L10n.translate(L10n.cancelAllDownloads, to: "en") == "Cancel All Downloads")
        #expect(L10n.translate(L10n.offlineHint, to: "en") == "Make sure the server is on and you’re on the same network.")
        #expect(L10n.episodeCode(season: 1, episode: 2) == "С1, Э2")
    }

    @Test func downloadsGroupBySeriesAndSeason() {
        let pending = QueuedDownload(request: DownloadRequest(key: DownloadKey(kind: .episode, id: 9), title: "E3", subtitle: "",
                                                              group: EpisodeGroup(seriesId: 4, seriesTitle: "Fixture Show", season: 1, episode: 3)),
                                     origin: .season, addedAt: Date())
        let entries = [seasonEntry(7, .downloading, no: 2), seasonEntry(6, .done, no: 1), seasonEntry(20, .done, season: 2, no: 1),
                       seasonEntry(30, .done, no: 1, series: 3, title: "Another")]
        let groups = DownloadCenter.seasonGroups(entries: entries, queued: [pending])
        #expect(groups.map(\.seriesTitle) == ["Another", "Fixture Show", "Fixture Show"])
        #expect(groups.map(\.season) == [1, 1, 2])
        let first = groups[1]
        #expect(first.rows.map(\.entry.key.id) == [6, 7, 9])
        #expect(first.rows.map(\.pending) == [false, false, true])
        #expect(first.done == 1)
        #expect(first.cancellable)
        #expect(!groups[2].cancellable)
        #expect(DownloadRow.detail(first.rows[2].entry, state: .preparing(0), pending: true) == "В очереди")
        #expect(L10n.cancelSeasonAria(series: "Fixture Show", season: 1) == "Отменить загрузку сезона: Fixture Show, Сезон 1")
    }

    @Test func keepIsOfferedOnSavedSmartEpisodes() {
        #expect(SaveText.actions(.done, keep: false) == [.keep, .remove])
        #expect(SaveText.actions(.done, keep: true) == [.unkeep, .remove])
        #expect(SaveText.actions(.done, keep: nil) == [.remove])
        #expect(SaveText.actions(.downloading(0.5), keep: false) == [.cancel])
        #expect(SaveText.Action.keep.title == "Оставить")
    }

    @Test func seasonThatDoesNotFitSaysWhy() async throws {
        let server = FakeServer()
        _ = try storedAccount(server)
        let series = try APIClient.decoder.decode(ItemDetail.self, from: FakeServer.capture("item-series"))
        let season = try #require(series.seasons.first)
        for ep in season.episodes { server.route("GET /api/items/\(ep.id)", body: try episodeDetail(ep)) }
        let e = engine()
        let m = model()
        m.downloadCenter.capacity = { _ in 100_000_000 }
        m.attach(e)
        await m.launch()
        m.askSeasonQuality(page: series.id, series: series, season: season)
        #expect(m.qualitySheet?.seasonId == season.id)
        await m.saveSeason(series: series, seasonId: season.id, quality: "original")
        #expect(m.qualitySheet == nil)
        let problem = try #require(m.seasonProblem)
        #expect(problem.title == L10n.noSpaceOnDevice)
        #expect(problem.message.hasPrefix("Сезон не поместится: нужно около "))
        #expect(problem.message.contains("свободно 100"))
        #expect(m.downloadCenter.queued.isEmpty)
    }

    @Test func seasonThatFitsIsQueuedWithItsGroup() async throws {
        let server = FakeServer()
        let account = try storedAccount(server)
        let series = try APIClient.decoder.decode(ItemDetail.self, from: FakeServer.capture("item-series"))
        let season = try #require(series.seasons.first)
        for ep in season.episodes { server.route("GET /api/items/\(ep.id)", body: try episodeDetail(ep)) }
        let e = engine()
        let m = model()
        m.downloadCenter.capacity = { _ in 1 << 40 }
        m.attach(e)
        await m.launch()
        await m.saveSeason(series: series, seasonId: season.id, quality: "720")
        #expect(m.seasonProblem == nil)
        await m.downloadCenter.lastAction?.value
        let library = e.libraries.library(for: account)
        var saved: [OfflineEntry] = []
        await eventually {
            saved = await library.entries()
            return saved.count == season.episodes.count
        }
        #expect(Set(saved.map(\.key.id)) == Set(season.episodes.map(\.id)))
        #expect(saved.allSatisfy { $0.group == EpisodeGroup(seriesId: series.id, seriesTitle: series.title, season: 1, episode: $0.group?.episode ?? 0) })
        #expect(saved.allSatisfy { $0.quality == "720" })
        // a second tap queues nothing new
        await m.saveSeason(series: series, seasonId: season.id, quality: "720")
        #expect(m.seasonProblem == nil)
        // «Отменить загрузку сезона» removes what is not saved
        m.downloadCenter.cancelSeason(seriesId: series.id, season: 1)
        await m.downloadCenter.lastAction?.value
        #expect(await library.entries().isEmpty)
    }

    /// A save cancelled while it fetches the episode's detail (its season
    /// was cancelled) writes nothing more: no failed row, no transfers. The
    /// detail is held for a minute, so the cancel lands mid-request.
    @Test func aCancelledSaveWritesNothingMore() async throws {
        let server = FakeServer()
        let account = try storedAccount(server)
        server.respond { seen in seen.path.hasPrefix("/api/items/") ? ((404, [:], Data()), 60) : nil }
        let e = engine()
        let library = e.libraries.library(for: account)
        let key = DownloadKey(kind: .episode, id: 7)
        let save = Task { await e.save(DownloadRequest(key: key, title: "E2", subtitle: ""), account: account) }
        // the entry appears before the detail request goes out
        while await library.entry(key) == nil { await Task.yield() }
        save.cancel()
        await save.value
        let entry = await library.entry(key)
        #expect(entry?.state != .failed)
        #expect(entry?.error == nil)
        #expect(entry?.assets.isEmpty ?? true)
    }

    /// Cancelled before it starts, a save creates no entry at all.
    @Test func aSaveCancelledBeforeItStartsCreatesNothing() async throws {
        let server = FakeServer()
        let account = try storedAccount(server)
        let e = engine()
        let key = DownloadKey(kind: .episode, id: 7)
        let save = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            await e.save(DownloadRequest(key: key, title: "E2", subtitle: ""), account: account)
        }
        await save.value
        #expect(await e.libraries.library(for: account).entry(key) == nil)
    }

    /// «Изменить» → «Удалить»: a saved movie goes with its files, a queued or
    /// running season episode is cancelled and leaves the queue; what was not
    /// selected stays.
    @Test func deletingASelectionRemovesSavedAndCancelsTheRest() async throws {
        let server = FakeServer()
        let account = try storedAccount(server)
        let series = try APIClient.decoder.decode(ItemDetail.self, from: FakeServer.capture("item-series"))
        let season = try #require(series.seasons.first)
        for ep in season.episodes { server.route("GET /api/items/\(ep.id)", body: try episodeDetail(ep)) }
        let e = engine()
        let library = e.libraries.library(for: account)
        let movie = try await saveMovie(library, account: account)
        let kept = DownloadKey(kind: .book, id: 13)
        await library.upsert(done(kept))
        let m = model()
        m.downloadCenter.capacity = { _ in 1 << 40 }
        m.attach(e)
        await m.launch()
        await m.saveSeason(series: series, seasonId: season.id, quality: "720")
        await m.downloadCenter.lastAction?.value
        let episodes = season.episodes.map { DownloadKey(kind: .episode, id: $0.id) }
        await eventually { await library.entries().count == episodes.count + 2 }
        await m.downloadCenter.refresh()
        #expect(m.downloadCenter.usedBytes > 0)

        m.downloadCenter.remove([DownloadKey(kind: .movie, id: movie.id)] + episodes)
        await m.downloadCenter.lastAction?.value
        #expect(await library.entries().map(\.key) == [kept])
        #expect(m.downloadCenter.entries.map(\.key) == [kept])
        #expect(m.downloadCenter.queued.isEmpty)
        #expect(m.downloadCenter.usedBytes == 0)
    }

    @Test func pendingBytesCountQueuedEpisodes() {
        let running = OfflineEntry(key: DownloadKey(kind: .episode, id: 6), title: "", subtitle: "", poster: nil, savedAt: Date(), bytes: 0,
                                   state: .downloading,
                                   assets: [AssetState(asset: Asset(remotePath: "/x", localBase: "video-1", expectedBytes: 1000), doneBytes: 400)],
                                   error: nil, localProgress: nil)
        let waiting = QueuedDownload(request: DownloadRequest(key: DownloadKey(kind: .episode, id: 7), title: "", subtitle: ""),
                                     origin: .season, addedAt: Date(), estimatedBytes: 5000)
        let started = QueuedDownload(request: DownloadRequest(key: DownloadKey(kind: .episode, id: 6), title: "", subtitle: ""),
                                     origin: .season, started: true, addedAt: Date(), estimatedBytes: 1000)
        // the running one counts what it still needs, not its estimate again
        #expect(DownloadCenter.pendingBytes(entries: [running], queued: [waiting, started]) == 600 + 5000)
    }

    @Test func keepIsOfferedOnEverySavedEpisode() async throws {
        let server = FakeServer()
        let account = try storedAccount(server)
        let e = engine()
        let library = e.libraries.library(for: account)
        // saved before season downloads: no series or season
        let key = DownloadKey(kind: .episode, id: 77)
        await library.upsert(done(key))
        await library.upsert(done(DownloadKey(kind: .movie, id: 1)))
        let m = model()
        m.attach(e)
        await m.launch()
        await m.downloadCenter.refresh()
        #expect(m.downloadCenter.keep(key) == false)
        #expect(m.downloadCenter.keep(DownloadKey(kind: .movie, id: 1)) == nil)
        m.run(.keep, on: try #require(m.downloadCenter.entry(key)))
        #expect(m.downloadCenter.keep(key) == true)
        await m.downloadCenter.lastAction?.value
        await m.downloadCenter.refresh()
        #expect(m.downloadCenter.kept == [77])
        #expect(L10n.keptOnDevice == "Оставлено на устройстве")
    }

    @Test func savingASavedSeasonClaimsEveryEpisode() async throws {
        let server = FakeServer()
        let account = try storedAccount(server)
        let series = try APIClient.decoder.decode(ItemDetail.self, from: FakeServer.capture("item-series"))
        let season = try #require(series.seasons.first)
        let e = engine()
        let library = e.libraries.library(for: account)
        for ep in season.episodes { await library.upsert(done(EpisodeSave.key(ep))) }
        let m = model()
        m.downloadCenter.capacity = { _ in 1 << 40 }
        m.attach(e)
        await m.launch()
        await m.downloadCenter.refresh()
        // everything is saved already: nothing to fetch, but the season is the person's
        await m.saveSeason(series: series, seasonId: season.id, quality: "720")
        await m.downloadCenter.lastAction?.value
        let queue = try #require(m.downloadCenter.queue)
        #expect(await queue.manual() == Set(season.episodes.map(\.id)))
        #expect(server.requests.allSatisfy { !$0.path.hasPrefix("/api/items/") })
    }

    @Test func aProfileKeepsOneQueue() async throws {
        let server = FakeServer()
        let account = try storedAccount(server)
        let other = ServerAccount(serverId: "srv-1", addresses: account.addresses, userId: 2, userName: "B", avatar: "grad-2")
        let e = engine()
        let center = DownloadCenter(defaults: defaults, tokens: tokens)
        center.use(e)
        center.show(account)
        let first = try #require(center.queue)
        center.show(other)
        center.show(nil)
        center.show(account)
        #expect(center.queue === first)
    }
}
