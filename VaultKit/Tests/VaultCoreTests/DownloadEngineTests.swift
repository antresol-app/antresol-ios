import Foundation
import Synchronization
import Testing
@testable import VaultCore

/// A transport the tests drive by hand: `start` records the request, the
/// test sends the events.
final class FakeTransport: BackgroundTransport {
    struct Started: Sendable {
        var id: Int
        var request: URLRequest
        var description: String
        var resumeData: Data?
        var allowsCellular: Bool
        var notBefore: Date?
        var transfer: TransferID? { TransferID(description: description) }
        var path: String { request.url?.path ?? "" }
    }

    let events: AsyncStream<TransportEvent>
    private let continuation: AsyncStream<TransportEvent>.Continuation
    private struct State {
        var next = 100
        var started: [Started] = []
        var cancelled: [Int] = []
        var preset: [TransportTask] = []
        var running: Set<Int> = []
    }
    private let state = Mutex(State())
    /// A cancelled task ends with its `.failed` event, resume data in it, as the system's do (else the test sends it).
    private let endsCancelled: Bool
    /// Runs before `allTasks` answers.
    private let beforeTasks: (@Sendable () async -> Void)?

    init(preset: [TransportTask] = [], endsCancelled: Bool = false, beforeTasks: (@Sendable () async -> Void)? = nil) {
        (events, continuation) = AsyncStream.makeStream()
        self.endsCancelled = endsCancelled
        self.beforeTasks = beforeTasks
        state.withLock { $0.preset = preset }
    }

    var started: [Started] { state.withLock { $0.started } }
    var cancelled: [Int] { state.withLock { $0.cancelled } }
    /// Started and neither finished nor failed yet.
    var running: [Started] { state.withLock { s in s.started.filter { s.running.contains($0.id) } } }

    func start(_ request: URLRequest, description: String, resumeData: Data?, allowsCellular: Bool, notBefore: Date?) -> Int {
        state.withLock { s in
            s.next += 1
            s.started.append(Started(id: s.next, request: request, description: description, resumeData: resumeData, allowsCellular: allowsCellular,
                                     notBefore: notBefore))
            s.running.insert(s.next)
            return s.next
        }
    }

    func cancel(_ id: Int, produceResumeData: Bool) async -> Data? {
        let description = state.withLock { s in
            s.cancelled.append(id)
            s.running.remove(id)
            return s.started.first { $0.id == id }?.description ?? s.preset.first { $0.id == id }?.description ?? ""
        }
        let data = produceResumeData ? Data("resume-\(id)".utf8) : nil
        if endsCancelled { send(.failed(taskID: id, description: description, code: .cancelled, resumeData: data, forceQuit: false)) }
        return data
    }

    func allTasks() async -> [TransportTask] {
        await beforeTasks?()
        return state.withLock { s in
            s.preset + s.started.filter { s.running.contains($0.id) }
                .map { TransportTask(id: $0.id, description: $0.description, url: $0.request.url, allowsCellular: $0.allowsCellular) }
        }
    }

    func send(_ event: TransportEvent) {
        switch event {
        case .finished(let id, _, _, _, _, _), .failed(let id, _, _, _, _):
            _ = state.withLock { $0.running.remove(id) }
        default: break
        }
        continuation.yield(event)
    }

    /// Finishes `started` with `status`, leaving `body` as the downloaded file.
    func finish(_ s: Started, status: Int = 200, type: String? = "application/octet-stream", retryAfter: TimeInterval? = nil,
                body: Data = Data("bytes".utf8), root: URL) throws {
        let file = try OfflineFixtures.incoming(body, in: root)
        send(.finished(taskID: s.id, description: s.description, httpStatus: status, contentType: type, retryAfter: retryAfter, movedTo: file))
    }

    func fail(_ s: Started, resumeData: Data? = nil, forceQuit: Bool = false, code: URLError.Code? = nil) {
        send(.failed(taskID: s.id, description: s.description, code: code ?? (forceQuit ? .cancelled : .networkConnectionLost),
                     resumeData: resumeData, forceQuit: forceQuit))
    }
}

/// A device copy preparer that answers from a script and records its calls.
final class FakePreparer: CopyPreparing {
    private let calls = Mutex<[Int64]>([])
    private let audios = Mutex<[Int64: [CopyAudioRef]]>([:])
    private let answer: @Sendable (Int64, Int) -> [CopyStatus]
    private let trackOptions: @Sendable (Int64) -> CopyOptions?
    private let optionsError: (any Error)?

    /// `answer(fileId, call number from 1)` → the statuses to yield; `options(fileId)` → the
    /// tracks the server offers (nil: an older server without the list); `optionsError`: the list cannot be read.
    init(options: @escaping @Sendable (Int64) -> CopyOptions? = { _ in nil }, optionsError: (any Error)? = nil,
         _ answer: @escaping @Sendable (Int64, Int) -> [CopyStatus]) {
        self.answer = answer
        trackOptions = options
        self.optionsError = optionsError
    }

    var prepared: [Int64] { calls.withLock { $0 } }
    /// The tracks the last call for each file asked for.
    var audio: [Int64: [CopyAudioRef]] { audios.withLock { $0 } }

    func options(fileId: Int64, quality: String) async throws -> CopyOptions? {
        if let optionsError { throw optionsError }
        return trackOptions(fileId)
    }

    func prepare(fileId: Int64, quality: String, audio: [CopyAudioRef]) -> AsyncThrowingStream<CopyStatus, Error> {
        audios.withLock { $0[fileId] = audio }
        let n = calls.withLock { c in c.append(fileId); return c.filter { $0 == fileId }.count }
        let statuses = answer(fileId, n)
        return AsyncThrowingStream { c in
            for s in statuses { c.yield(s) }
            c.finish()
        }
    }
}

/// A preparer whose first call answers at once and whose later calls wait
/// until `open()` (a copy the server is still making).
final class GatedPreparer: CopyPreparing {
    private let calls = Mutex(0)
    private let gate = AsyncStream<Void>.makeStream()

    var count: Int { calls.withLock { $0 } }

    func open() { gate.continuation.yield(()) }

    func options(fileId: Int64, quality: String) async throws -> CopyOptions? { nil }

    func prepare(fileId: Int64, quality: String, audio: [CopyAudioRef]) -> AsyncThrowingStream<CopyStatus, Error> {
        let n = calls.withLock { $0 += 1; return $0 }
        let gate = gate.stream
        return AsyncThrowingStream { c in
            Task {
                c.yield(CopyStatus(id: "queued0000000000", state: .queued, progress: 0, size: 0, fileId: fileId))
                if n > 1 { for await _ in gate { break } }
                c.yield(CopyStatus(id: n == 1 ? "aaaaaaaaaaaaaaaa" : "bbbbbbbbbbbbbbbb", state: .ready, progress: 1, size: 1000, fileId: fileId))
                c.finish()
            }
        }
    }
}

/// Polls `condition` every 10 ms for up to `seconds`: long, since a busy Mac takes seconds where
/// an idle one takes milliseconds, and a test that passes never waits it out.
@discardableResult
func eventually(_ seconds: Double = 15, _ condition: () async throws -> Bool) async rethrows -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        if try await condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return try await condition()
}

@Suite struct DownloadEngineTests {
    struct Harness {
        let root = OfflineFixtures.root()
        let account: ServerAccount
        let tokens = MemoryTokenStore()
        let transport: FakeTransport
        let libraries: OfflineLibraries
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let engine: DownloadEngine

        init(transport: FakeTransport = FakeTransport(), preparer: CopyPreparing? = nil, capacity: Int64? = nil,
             entries: [OfflineEntry] = [], others: [ServerAccount] = [], deliveryGrace: TimeInterval = 30,
             completionTimeout: TimeInterval = 30, failureRetryDelay: Duration = .zero,
             session: URLSession = .vault, plainSession: URLSession = .ephemeralNoCredentials,
             addresses: [URL] = [URL(string: "http://vault.test:8420")!], addressSettleDelay: Duration = .milliseconds(10),
             reattaches: Bool = false, asksAddresses: Bool = false) async throws {
            var account = OfflineFixtures.account(address: addresses[0])
            account.addresses = addresses
            self.account = account
            self.transport = transport
            libraries = OfflineLibraries(root: root)
            try tokens.save("tok-1", for: account)
            for other in others { try tokens.save("tok-\(other.userId)", for: other) }
            let accounts = [account] + others
            let library = libraries.library(for: account)
            for e in entries { await library.upsert(e) }
            var make: (@Sendable (APIClient) -> CopyPreparing)?
            if let preparer { make = { _ in preparer } }
            engine = DownloadEngine(transport: transport, libraries: libraries, tokens: tokens, accounts: { accounts },
                                    defaults: defaults, session: session, plainSession: plainSession, makePreparer: make,
                                    capacity: { _ in capacity }, failureRetryDelay: failureRetryDelay, reattachDelay: .milliseconds(10),
                                    addressSettleDelay: addressSettleDelay, reattaches: reattaches,
                                    deliveryGrace: deliveryGrace, completionTimeout: completionTimeout)
            // the app's resolver, with the server at the first address; `asksAddresses`: the engine's own
            if !asksAddresses {
                await engine.useResolver(AddressResolver(addresses: addresses, serverId: account.serverId, probe: { _ in "srv" }), for: account.serverId)
            }
            // `reattach` starts it, as in the app
            if !reattaches { await engine.start() }
        }

        var library: OfflineLibrary { libraries.library(for: account) }

        func entry(_ key: DownloadKey) async -> OfflineEntry? { await library.entry(key) }

        func save(_ key: DownloadKey, _ assets: [Asset]) async {
            await engine.save(DownloadRequest(key: key, title: "T", subtitle: "S", poster: nil, quality: nil), assets: assets, account: account)
        }

        func waitStarted(_ n: Int) async -> Bool { await eventually { transport.started.count >= n } }
    }

    private let book = DownloadKey(kind: .book, id: 15)
    private let album = DownloadKey(kind: .album, id: 9)

    /// «Save» on a title whose copy is held (`Reconciler`): the server answering brings the copy back as it is,
    /// and another «not found» leaves it held.
    @Test func savingAHeldTitleBringsItBackWhenTheServerAnswers() async throws {
        let item = try fixture("item-movie")
        let key = DownloadKey(kind: .movie, id: 1)
        let found = Mutex(false)
        let stub = Stub { seen in
            seen.path == "/api/items/1" && found.withLock { $0 } ? .respond(.data(item)) : .respond(.json("{}", status: 404))
        }
        Stub.register(stub, host: "held.test")
        var entry = OfflineFixtures.entry(key, assets: [], state: .done)
        entry.missing = OfflineEntry.Missing(count: 1, since: Date())
        let h = try await Harness(entries: [entry], session: Stub.session(), plainSession: Stub.session(),
                                  addresses: [URL(string: "http://held.test:8420")!])
        let request = DownloadRequest(key: key, title: "T", subtitle: "", poster: nil, quality: nil)
        await h.engine.save(request, account: h.account)
        #expect(await h.entry(key)?.missing != nil)
        found.withLock { $0 = true }
        await h.engine.save(request, account: h.account)
        #expect(await h.entry(key)?.missing == nil)
        #expect(await h.entry(key)?.state == .done)
        #expect(h.transport.started.isEmpty)
    }

    @Test func engineHTTPErrorFailsAsset() async throws {
        let h = try await Harness()
        let detail: BookDetail = try APIClient.decoder.decode(BookDetail.self, from: try fixture("book"))
        await h.engine.save(DownloadRequest(key: book, title: "PDF", subtitle: "", poster: nil, quality: nil),
                            detail: .book(detail), detailJSON: try fixture("book"), account: h.account)
        #expect(await h.waitStarted(1))
        let s = try #require(h.transport.started.first)
        #expect(s.path == "/api/stream/11")
        try h.transport.finish(s, status: 404, type: "application/json", body: Data(#"{"error":"Не найдено"}"#.utf8), root: h.root)
        #expect(await eventually { await h.entry(book)?.state == .failed })
        let entry = try #require(await h.entry(book))
        #expect(entry.error == .http(404))
        #expect(entry.assets[1].finished == false)
        let files = try FileManager.default.contentsOfDirectory(atPath: h.library.entryDirectory(book).path(percentEncoded: false))
        #expect(files == ["detail.json"]) // the error body was not kept as the book
        let incoming = try FileManager.default.contentsOfDirectory(atPath: h.root.appending(path: "incoming-test").path(percentEncoded: false))
        #expect(incoming.isEmpty)
    }

    @Test func engineNamesByContentType() async throws {
        let h = try await Harness()
        await h.save(album, [OfflineFixtures.asset("track-10", path: "/api/tracks/10/stream"),
                             OfflineFixtures.asset("track-11", path: "/api/tracks/11/stream"),
                             OfflineFixtures.asset("cover", path: "/api/images/local/9/poster")])
        let types = ["track-10": "audio/aac", "track-11": "audio/flac", "cover": "image/webp"]
        var finished = Set<Int>()
        #expect(await eventually {
            for s in h.transport.started where !finished.contains(s.id) {
                finished.insert(s.id)
                try? h.transport.finish(s, type: types[s.transfer?.path ?? ""], root: h.root)
            }
            return await h.entry(album)?.state == .done
        })
        let dir = h.library.entryDirectory(album)
        for name in ["track-10.aac", "track-11.flac", "cover.webp"] {
            #expect(FileManager.default.fileExists(atPath: dir.appending(path: name).path(percentEncoded: false)), "\(name)")
        }
        #expect(h.transport.started.count == 3)
    }

    @Test func engineResumesWithResumeData() async throws {
        let h = try await Harness()
        await h.save(book, [OfflineFixtures.asset("book", path: "/api/stream/11", resumable: true)])
        #expect(await h.waitStarted(1))
        h.transport.fail(h.transport.started[0], resumeData: Data("R".utf8))
        #expect(await h.waitStarted(2))
        #expect(h.transport.started[1].resumeData == Data("R".utf8))
        #expect(h.transport.started[1].path == "/api/stream/11")
        // the resume data was kept next to the manifest while the retry was pending
        #expect(await h.entry(book)?.assets[0].tries == 1)
    }

    @Test func engineRestartsWithoutRanges() async throws {
        let h = try await Harness()
        await h.save(album, [OfflineFixtures.asset("track-12", path: "/api/tracks/12/stream", resumable: false, transcodes: true)])
        #expect(await h.waitStarted(1))
        let first = h.transport.started[0]
        h.transport.send(.progress(taskID: first.id, written: 5000, expected: -1))
        #expect(await eventually { await h.entry(album)?.assets[0].doneBytes == 5000 })
        h.transport.fail(first, resumeData: Data("useless".utf8))
        #expect(await h.waitStarted(2))
        #expect(h.transport.started[1].resumeData == nil)
        #expect(await h.entry(album)?.assets[0].doneBytes == 0)
        #expect(await h.entry(album)?.assets[0].resumeData == nil)
    }

    @Test func engineRetries503AfterRetryAfter() async throws {
        let h = try await Harness()
        await h.save(album, [OfflineFixtures.asset("track-12", path: "/api/tracks/12/stream", resumable: false, transcodes: true)])
        #expect(await h.waitStarted(1))
        try h.transport.finish(h.transport.started[0], status: 503, type: "application/json", retryAfter: 0, root: h.root)
        #expect(await h.waitStarted(2))
        #expect(await h.entry(album)?.assets[0].tries == 1)
        #expect(await h.entry(album)?.state == .downloading)
        for n in 2...11 {
            #expect(await h.waitStarted(n))
            try h.transport.finish(h.transport.started[n - 1], status: 503, type: "application/json", retryAfter: 0, root: h.root)
        }
        #expect(await eventually { await h.entry(album)?.state == .failed })
        #expect(await h.entry(album)?.error == .http(503))
        #expect(h.transport.started.count == 11)
    }

    @Test func engineResumed401Restarts() async throws {
        let h = try await Harness()
        await h.save(book, [OfflineFixtures.asset("book", path: "/api/stream/11")])
        #expect(await h.waitStarted(1))
        h.transport.fail(h.transport.started[0], resumeData: Data("R".utf8))
        #expect(await h.waitStarted(2))
        #expect(h.transport.started[1].resumeData != nil)
        try h.tokens.save("tok-2", for: h.account) // a new sign-in meanwhile
        try h.transport.finish(h.transport.started[1], status: 401, type: "application/json", root: h.root)
        #expect(await h.waitStarted(3))
        let fresh = h.transport.started[2]
        #expect(fresh.resumeData == nil)
        #expect(fresh.request.value(forHTTPHeaderField: "Authorization") == "Bearer tok-2")
        try h.transport.finish(fresh, status: 401, type: "application/json", root: h.root)
        #expect(await eventually { await h.entry(book)?.state == .failed })
        #expect(await h.entry(book)?.error == .http(401))
        #expect(h.transport.started.count == 3)
    }

    @Test func preparationKeepsAppliedQuality() async throws {
        let movie: ItemDetail = try APIClient.decoder.decode(ItemDetail.self, from: try fixture("item-movie"))
        let applied = QualityInfo(selected: "auto", applied: "720", remote: true)
        let preparer = FakePreparer { id, _ in
            [CopyStatus(id: "aaaaaaaaaaaaaaaa", state: .running, progress: 0.4, size: 0, fileId: id, quality: applied),
             CopyStatus(id: "aaaaaaaaaaaaaaaa", state: .ready, progress: 1, size: 1000, fileId: id, quality: applied)]
        }
        let h = try await Harness(preparer: preparer)
        let key = DownloadKey(kind: .movie, id: movie.id)
        await h.engine.save(DownloadRequest(key: key, title: "Fixture One", subtitle: "", poster: nil, quality: "auto"),
                            detail: .video(movie, copies: [:]), detailJSON: try fixture("item-movie"), account: h.account)
        #expect(await eventually { h.transport.started.contains { $0.path == "/api/device-copies/aaaaaaaaaaaaaaaa/file" } })
        // the quality the server applied stays on the entry once the files start
        #expect(await h.entry(key)?.appliedQuality == applied)
        #expect(await h.entry(key)?.quality == "auto")
    }

    @Test func engineReprepareOnCopy404() async throws {
        let movie: ItemDetail = try APIClient.decoder.decode(ItemDetail.self, from: try fixture("item-movie"))
        let fileId = try #require(movie.files.first?.id)
        let preparer = FakePreparer { id, n in
            [CopyStatus(id: n == 1 ? "aaaaaaaaaaaaaaaa" : "bbbbbbbbbbbbbbbb", state: .queued, progress: 0, size: 0, fileId: id),
             CopyStatus(id: n == 1 ? "aaaaaaaaaaaaaaaa" : "bbbbbbbbbbbbbbbb", state: .ready, progress: 1, size: 1000, fileId: id)]
        }
        let h = try await Harness(preparer: preparer)
        let key = DownloadKey(kind: .movie, id: movie.id)
        await h.engine.save(DownloadRequest(key: key, title: "Fixture One", subtitle: "", poster: nil, quality: "480"),
                            detail: .video(movie, copies: [:]), detailJSON: try fixture("item-movie"), account: h.account)
        #expect(preparer.prepared == [fileId])
        #expect(await eventually { h.transport.started.contains { $0.path == "/api/device-copies/aaaaaaaaaaaaaaaa/file" } })
        let video = try #require(h.transport.started.first { $0.path.hasPrefix("/api/device-copies/") })
        h.transport.send(.progress(taskID: video.id, written: 400, expected: 1000))
        #expect(await eventually { await h.entry(key)?.assets.contains { $0.doneBytes == 400 } == true })
        try h.transport.finish(video, status: 404, type: "application/json", root: h.root)
        #expect(await eventually { h.transport.started.contains { $0.path == "/api/device-copies/bbbbbbbbbbbbbbbb/file" } })
        #expect(preparer.prepared == [fileId, fileId])
        let state = try #require(await h.entry(key)?.assets.first { $0.asset.localBase == "video-1" })
        #expect(state.doneBytes == 0)
        #expect(state.resumeData == nil)
        #expect(state.asset.remotePath == "/api/device-copies/bbbbbbbbbbbbbbbb/file")
    }

    @Test func reprepareDoesNotBlockOtherEvents() async throws {
        let movie: ItemDetail = try APIClient.decoder.decode(ItemDetail.self, from: try fixture("item-movie"))
        let preparer = GatedPreparer()
        let h = try await Harness(preparer: preparer)
        let key = DownloadKey(kind: .movie, id: movie.id)
        await h.engine.save(DownloadRequest(key: key, title: "Fixture One", subtitle: "", poster: nil, quality: "480"),
                            detail: .video(movie, copies: [:]), detailJSON: try fixture("item-movie"), account: h.account)
        #expect(await eventually { h.transport.started.contains { $0.path == "/api/device-copies/aaaaaaaaaaaaaaaa/file" } })
        // another item, on another host (the per-host limit is taken by the movie)
        await h.save(book, [OfflineFixtures.asset("book", path: "http://other.test/api/stream/11")])
        #expect(await eventually { h.transport.started.contains { $0.request.url?.host() == "other.test" } })
        let video = try #require(h.transport.started.first { $0.path.hasPrefix("/api/device-copies/") })
        try h.transport.finish(video, status: 404, type: "application/json", root: h.root)
        #expect(await eventually { preparer.count == 2 }) // re-preparing, and the copy is not ready yet
        let other = try #require(h.transport.started.first { $0.request.url?.host() == "other.test" })
        try h.transport.finish(other, type: "application/pdf", root: h.root)
        // the consumer is not stuck behind the re-prepare
        #expect(await eventually { await h.entry(book)?.state == .done })
        #expect(!h.transport.started.contains { $0.path == "/api/device-copies/bbbbbbbbbbbbbbbb/file" })
        preparer.open()
        #expect(await eventually { h.transport.started.contains { $0.path == "/api/device-copies/bbbbbbbbbbbbbbbb/file" } })
    }

    @Test func removeCancelsReprepare() async throws {
        let movie: ItemDetail = try APIClient.decoder.decode(ItemDetail.self, from: try fixture("item-movie"))
        let preparer = GatedPreparer()
        let h = try await Harness(preparer: preparer)
        let key = DownloadKey(kind: .movie, id: movie.id)
        await h.engine.save(DownloadRequest(key: key, title: "Fixture One", subtitle: "", poster: nil, quality: "480"),
                            detail: .video(movie, copies: [:]), detailJSON: try fixture("item-movie"), account: h.account)
        #expect(await eventually { h.transport.started.contains { $0.path.hasPrefix("/api/device-copies/") } })
        let video = try #require(h.transport.started.first { $0.path.hasPrefix("/api/device-copies/") })
        try h.transport.finish(video, status: 409, type: "application/json", root: h.root)
        #expect(await eventually { preparer.count == 2 })
        await h.engine.remove(key, account: h.account)
        preparer.open()
        try? await Task.sleep(for: .milliseconds(100))
        #expect(await h.entry(key) == nil)
        #expect(!h.transport.started.contains { $0.path == "/api/device-copies/bbbbbbbbbbbbbbbb/file" })
    }

    /// core-offline-7: the entry was removed and saved again (no assets yet)
    /// before the re-prepare task ran. It must not index the missing asset
    /// (a trap) nor fail the new save.
    @Test func reprepareAfterRemoveAndSaveAgainDoesNotTrap() async throws {
        let movie = DownloadKey(kind: .movie, id: 2)
        let h = try await Harness(preparer: FakePreparer { _, _ in [] },
                                  entries: [OfflineFixtures.entry(movie, assets: [], state: .preparing)])
        let stale = TransferID(account: h.account.storageKey, key: movie, asset: 0, path: "video-1")
        await h.engine.reprepare(stale, account: h.account)
        #expect(await h.entry(movie)?.state == .preparing)
    }

    @Test func completionHandlerAfterAdoption() async throws {
        let h = try await Harness()
        await h.save(book, [OfflineFixtures.asset("book", path: "/api/stream/11")])
        #expect(await h.waitStarted(1))
        let file = h.library.entryDirectory(book).appending(path: "book.pdf")
        let seen = Mutex<Bool?>(nil)
        await h.engine.setEventsCompletion { seen.withLock { $0 = FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) } }
        try h.transport.finish(h.transport.started[0], type: "application/pdf", root: h.root)
        h.transport.send(.allEventsDelivered)
        // called after the file was adopted (the events before it are handled first)
        #expect(await eventually { seen.withLock { $0 } != nil })
        #expect(seen.withLock { $0 } == true)
    }

    @Test func completionHandlerArrivingLateIsCalledAtOnce() async throws {
        let h = try await Harness()
        h.transport.send(.allEventsDelivered) // the session finished before the app delegate handed the handler over
        #expect(await eventually { await h.engine.eventsDeliveredPending })
        let called = Mutex(false)
        await h.engine.setEventsCompletion { called.withLock { $0 = true } }
        #expect(await eventually { called.withLock { $0 } })
        #expect(await h.engine.eventsDeliveredPending == false)
    }

    @Test func staleDeliveryDoesNotFireNextHandlerEarly() async throws {
        let h = try await Harness()
        // a wake whose handler never came
        h.transport.send(.allEventsDelivered)
        #expect(await eventually { await h.engine.eventsDeliveredPending })
        // the next batch begins: the old delivery is not this batch's
        await h.save(book, [OfflineFixtures.asset("book", path: "/api/stream/11")])
        #expect(await h.waitStarted(1))
        h.transport.fail(h.transport.started[0], resumeData: Data("R".utf8))
        #expect(await eventually { await h.engine.eventsDeliveredPending == false })
        let file = h.library.entryDirectory(book).appending(path: "book.pdf")
        let seen = Mutex<Bool?>(nil)
        await h.engine.setEventsCompletion { seen.withLock { $0 = FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) } }
        try? await Task.sleep(for: .milliseconds(100))
        #expect(seen.withLock { $0 } == nil) // not fired early
        #expect(await h.waitStarted(2))
        try h.transport.finish(h.transport.started[1], type: "application/pdf", root: h.root)
        h.transport.send(.allEventsDelivered)
        #expect(await eventually { seen.withLock { $0 } != nil })
        #expect(seen.withLock { $0 } == true) // after this wake's file was adopted
    }

    @Test func deliveryOlderThanGraceIsNotClaimed() async throws {
        let h = try await Harness(deliveryGrace: 0.05)
        h.transport.send(.allEventsDelivered)
        #expect(await eventually { await h.engine.eventsDeliveredPending })
        try await Task.sleep(for: .milliseconds(150))
        let called = Mutex(false)
        await h.engine.setEventsCompletion { called.withLock { $0 = true } }
        try await Task.sleep(for: .milliseconds(100))
        #expect(called.withLock { $0 } == false) // waits for its own wake's delivery
        h.transport.send(.allEventsDelivered)
        #expect(await eventually { called.withLock { $0 } })
    }

    // core-offline-2: the system's handler is never stranded

    @Test func storedHandlerCalledBeforeReplace() async throws {
        let h = try await Harness()
        let first = Mutex(false), second = Mutex(false)
        await h.engine.setEventsCompletion { first.withLock { $0 = true } } // its wake's delivery never came
        await h.engine.setEventsCompletion { second.withLock { $0 = true } } // the next wake
        #expect(await eventually { first.withLock { $0 } })
        #expect(second.withLock { $0 } == false)
        h.transport.send(.allEventsDelivered)
        #expect(await eventually { second.withLock { $0 } })
    }

    @Test func unclaimedHandlerCalledAfterTimeout() async throws {
        let h = try await Harness(completionTimeout: 0.1)
        let called = Mutex(false)
        await h.engine.setEventsCompletion { called.withLock { $0 = true } }
        #expect(await eventually(2) { called.withLock { $0 } })
    }

    @Test func cancelledTaskFailureAfterDeliveryKeepsIt() async throws {
        // reattach cancels a task nobody owns; its failure arrives after the wake's delivery
        let h = try await Harness(transport: FakeTransport(preset: [TransportTask(id: 78, description: "garbage")]))
        await h.engine.reattach()
        #expect(h.transport.cancelled.contains(78))
        h.transport.send(.allEventsDelivered)
        h.transport.send(.failed(taskID: 78, description: "garbage", code: .cancelled, resumeData: nil, forceQuit: false))
        try await Task.sleep(for: .milliseconds(100))
        #expect(await h.engine.eventsDeliveredPending)
        let called = Mutex(false)
        await h.engine.setEventsCompletion { called.withLock { $0 = true } }
        #expect(await eventually(0.5) { called.withLock { $0 } })
    }

    @Test func sweepDuringMoveKeepsTheFile() async throws {
        let account = OfflineFixtures.account()
        let transfer = TransferID(account: account.storageKey, key: book, asset: 0, path: "book")
        let h = try await Harness(entries: [OfflineFixtures.entry(book, assets: [OfflineFixtures.asset("book", path: "/api/stream/11")])])
        let config = URLSessionConfiguration.default
        config.protocolClasses = [StubURLProtocol.self]
        let transport = URLSessionTransport(configuration: config, incomingRoot: h.root)
        defer { transport.invalidate() }
        let engine = h.engine
        let sidecarAtMove = Mutex<Bool?>(nil)
        // the launch sweep runs exactly between the sidecar write and the move
        transport.setBeforeMove { target in
            sidecarAtMove.withLock { $0 = FileManager.default.fileExists(atPath: IncomingSidecar.url(for: target).path(percentEncoded: false)) }
            let done = DispatchSemaphore(value: 0)
            Task.detached {
                await engine.adoptOrphans()
                done.signal()
            }
            done.wait()
        }
        let task = transport.session.downloadTask(with: URL(string: "http://\(Stub.host())/api/stream/11")!)
        task.taskDescription = transfer.description
        let temp = FileManager.default.temporaryDirectory.appending(path: "cfnetwork-\(UUID().uuidString).tmp")
        try Data("%PDF".utf8).write(to: temp)
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            DispatchQueue.global().async {
                transport.urlSession(transport.session, downloadTask: task, didFinishDownloadingTo: temp)
                c.resume()
            }
        }
        #expect(sidecarAtMove.withLock { $0 } == true)
        let incoming = h.root.appending(path: "srv/1/.incoming")
        let names = try FileManager.default.contentsOfDirectory(atPath: incoming.path(percentEncoded: false)).sorted()
        #expect(names.count == 2) // the file and its sidecar both survived the sweep
        let file = try #require(names.first { !$0.hasSuffix(".json") })
        #expect(try Data(contentsOf: incoming.appending(path: file)) == Data("%PDF".utf8))
    }

    @Test func staleSidecarDeletedFreshKept() async throws {
        let h = try await Harness()
        let incoming = h.root.appending(path: "srv/1/.incoming", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: incoming, withIntermediateDirectories: true)
        let fresh = incoming.appending(path: "1-A.json")
        let stale = incoming.appending(path: "2-B.json")
        try Data("{}".utf8).write(to: fresh)
        try Data("{}".utf8).write(to: stale)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-600)], ofItemAtPath: stale.path(percentEncoded: false))
        await h.engine.adoptOrphans()
        #expect(FileManager.default.fileExists(atPath: fresh.path(percentEncoded: false)))
        #expect(!FileManager.default.fileExists(atPath: stale.path(percentEncoded: false)))
    }

    /// Relaunched while the manifest cannot be read (a locked device): what was downloaded and what is still being
    /// downloaded wait for it, nothing is deleted, cancelled or started twice.
    @Test func anUnreadManifestLosesNoDownloads() async throws {
        let account = OfflineFixtures.account()
        let done = TransferID(account: account.storageKey, key: book, asset: 0, path: "book")
        let live = TransferID(account: account.storageKey, key: album, asset: 0, path: "track-10")
        let first = try await Harness(entries: [
            OfflineFixtures.entry(book, assets: [OfflineFixtures.asset("book", path: "/api/stream/11")]),
            OfflineFixtures.entry(album, assets: [OfflineFixtures.asset("track-10", path: "/api/tracks/10/stream")]),
        ])
        let incoming = first.root.appending(path: "srv/1/.incoming", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: incoming, withIntermediateDirectories: true)
        func drop(_ name: String, _ transfer: TransferID, type: String) throws -> URL {
            let file = incoming.appending(path: name)
            try Data(name.utf8).write(to: file)
            try JSONEncoder().encode(IncomingSidecar(description: transfer.description, status: 200, contentType: type))
                .write(to: IncomingSidecar.url(for: file))
            return file
        }
        let file = try drop("7-A", done, type: "application/pdf")

        let reader = FlakyReader(CocoaError(.fileReadNoPermission))
        let libraries = OfflineLibraries(root: first.root, read: reader.read)
        let transport = FakeTransport(preset: [TransportTask(id: 77, description: live.description,
                                                             url: URL(string: "http://vault.test:8420/api/tracks/10/stream"), allowsCellular: false)])
        let engine = DownloadEngine(transport: transport, libraries: libraries, tokens: first.tokens, accounts: { [account] },
                                    defaults: first.defaults, reattachDelay: .milliseconds(10), addressSettleDelay: .milliseconds(10), reattaches: true)
        await engine.reattach()
        try await Task.sleep(for: .milliseconds(100))
        #expect(transport.cancelled.isEmpty)
        #expect(FileManager.default.fileExists(atPath: file.path(percentEncoded: false)))
        // the live one ends before the manifest can be read
        let second = try drop("77-B", live, type: "audio/flac")
        transport.send(.finished(taskID: 77, description: live.description, httpStatus: 200, contentType: "audio/flac", retryAfter: nil, movedTo: second))
        try await Task.sleep(for: .milliseconds(100))
        #expect(FileManager.default.fileExists(atPath: second.path(percentEncoded: false)))

        // unlocked, and the app comes to the screen
        let told = Mutex(0)
        await engine.observe { told.withLock { $0 += 1 } }
        reader.heal()
        await engine.resumeHeld()
        let library = libraries.library(for: account)
        #expect(await library.entry(book)?.state == .done)
        #expect(await library.entry(album)?.state == .done)
        #expect(await eventually { told.withLock { $0 } == 2 }) // the season queue goes on
        #expect(transport.started.isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: incoming.path(percentEncoded: false)).isEmpty)
    }

    @Test func orphanWithAnotherAssetsPathIsNotAdopted() async throws {
        let account = OfflineFixtures.account()
        let wrong = TransferID(account: account.storageKey, key: book, asset: 0, path: "cover")
        let h = try await Harness(entries: [OfflineFixtures.entry(book, assets: [OfflineFixtures.asset("book", path: "/api/stream/11")])])
        let incoming = h.root.appending(path: "srv/1/.incoming", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: incoming, withIntermediateDirectories: true)
        let file = incoming.appending(path: "5-X")
        try Data("img".utf8).write(to: file)
        try JSONEncoder().encode(IncomingSidecar(description: wrong.description, status: 200, contentType: "image/jpeg"))
            .write(to: IncomingSidecar.url(for: file))
        await h.engine.adoptOrphans()
        #expect(await h.entry(book)?.assets[0].finished == false)
        #expect(!FileManager.default.fileExists(atPath: file.path(percentEncoded: false)))
    }

    @Test func orphanInIncomingAdoptedAtLaunch() async throws {
        let account = OfflineFixtures.account()
        let transfer = TransferID(account: account.storageKey, key: book, asset: 0, path: "book")
        let entry = OfflineFixtures.entry(book, assets: [OfflineFixtures.asset("book", path: "/api/stream/11")])
        let h = try await Harness(entries: [entry])
        let incoming = h.root.appending(path: "srv/1/.incoming", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: incoming, withIntermediateDirectories: true)
        func drop(_ name: String, body: String, sidecar: IncomingSidecar?) throws {
            let file = incoming.appending(path: name)
            try Data(body.utf8).write(to: file)
            if let sidecar { try JSONEncoder().encode(sidecar).write(to: IncomingSidecar.url(for: file)) }
        }
        // the finished book whose event was never handled
        try drop("7-A", body: "%PDF", sidecar: IncomingSidecar(description: transfer.description, status: 200, contentType: "application/pdf"))
        // an error body, and a file without a sidecar: deleted
        try drop("8-B", body: "{}", sidecar: IncomingSidecar(description: transfer.description, status: 404, contentType: "application/json"))
        try drop("9-C", body: "?", sidecar: nil)
        await h.engine.reattach()
        #expect(await h.entry(book)?.state == .done)
        #expect(try Data(contentsOf: h.library.entryDirectory(book).appending(path: "book.pdf")) == Data("%PDF".utf8))
        #expect(try FileManager.default.contentsOfDirectory(atPath: incoming.path(percentEncoded: false)).isEmpty)
        try? await Task.sleep(for: .milliseconds(200))
        #expect(h.transport.started.isEmpty) // not downloaded again
    }

    @Test func removeOtherProfilesStopsTheirDownloads() async throws {
        let two = OfflineFixtures.account(user: 2)
        let h = try await Harness(others: [two])
        await h.engine.save(DownloadRequest(key: book, title: "T", subtitle: ""), assets: [OfflineFixtures.asset("book", path: "/api/stream/11")],
                            account: two)
        #expect(await h.waitStarted(1))
        let theirs = h.transport.started[0]
        #expect(theirs.transfer?.account == two.storageKey)
        let cached = h.libraries.library(for: two)
        await h.engine.removeOtherProfiles(keeping: h.account)
        #expect(h.transport.cancelled.contains(theirs.id))
        #expect(!FileManager.default.fileExists(atPath: h.root.appending(path: "srv/2").path(percentEncoded: false)))
        #expect(await cached.entries().isEmpty)
        #expect(await h.libraries.library(for: two).entries().isEmpty)
        // a late event of the cancelled task and a new pump bring nothing back
        try h.transport.finish(theirs, type: "application/pdf", root: h.root)
        await h.save(album, [OfflineFixtures.asset("detail", path: "/api/music/albums/9")])
        #expect(await h.waitStarted(2))
        try? await Task.sleep(for: .milliseconds(100))
        #expect(h.transport.started.count == 2)
        #expect(h.transport.started[1].transfer?.account == h.account.storageKey)
        #expect(!FileManager.default.fileExists(atPath: h.root.appending(path: "srv/2/manifest.json").path(percentEncoded: false)))
        #expect(await h.library.otherProfilesBytes() == 0)
    }

    @Test func transcodedAssetsSerialized() async throws {
        let h = try await Harness()
        await h.save(album, [OfflineFixtures.asset("track-11", path: "/api/tracks/11/stream", resumable: false, transcodes: true),
                             OfflineFixtures.asset("track-12", path: "/api/tracks/12/stream", resumable: false, transcodes: true),
                             OfflineFixtures.asset("cover", path: "/api/images/local/9/poster")])
        #expect(await h.waitStarted(2))
        try? await Task.sleep(for: .milliseconds(50))
        #expect(h.transport.running.filter { $0.path.hasPrefix("/api/tracks/") }.count == 1)
        var finished = Set<Int>()
        var most = 0
        let done = await eventually {
            most = max(most, h.transport.running.filter { $0.path.hasPrefix("/api/tracks/") }.count)
            for s in h.transport.running where !finished.contains(s.id) {
                finished.insert(s.id)
                try? h.transport.finish(s, type: "audio/aac", root: h.root)
            }
            return await h.entry(album)?.state == .done
        }
        #expect(done)
        #expect(most == 1)
    }

    @Test func engineForceQuitMarksInterrupted() async throws {
        let h = try await Harness()
        await h.save(book, [OfflineFixtures.asset("book", path: "/api/stream/11")])
        #expect(await h.waitStarted(1))
        h.transport.fail(h.transport.started[0], resumeData: Data("R".utf8), forceQuit: true)
        #expect(await eventually { await h.entry(book)?.state == .interrupted })
        try? await Task.sleep(for: .milliseconds(50))
        #expect(h.transport.started.count == 1) // no silent restart
        #expect(await h.entry(book)?.assets[0].resumeData != nil)
        await h.engine.retry(book, account: h.account) // «Повторить»
        #expect(await h.waitStarted(2))
        #expect(h.transport.started[1].resumeData == Data("R".utf8))
        #expect(await h.entry(book)?.state == .downloading)
    }

    @Test func aFullDeviceMidTransferFailsAsNoSpace() async throws {
        let h = try await Harness()
        await h.save(book, [OfflineFixtures.asset("book", path: "/api/stream/11")])
        #expect(await h.waitStarted(1))
        h.transport.fail(h.transport.started[0], resumeData: Data("R".utf8), code: TransportEvent.outOfSpace)
        #expect(await eventually { await h.entry(book)?.state == .failed })
        #expect(await h.entry(book)?.error == .noSpace) // «На устройстве не хватает места», not retried
        try? await Task.sleep(for: .milliseconds(50))
        #expect(h.transport.started.count == 1)
    }

    @Test func aWriteErrorThatIsNotASpaceProblemIsRetried() async throws {
        let h = try await Harness()
        await h.save(book, [OfflineFixtures.asset("book", path: "/api/stream/11")])
        #expect(await h.waitStarted(1))
        h.transport.fail(h.transport.started[0], code: .cannotWriteToFile)
        #expect(await h.waitStarted(2))
        #expect(await h.entry(book)?.error == nil)
    }

    @Test func outOfSpaceErrorsAreRecognised() {
        #expect(DownloadEngine.isOutOfSpace(CocoaError(.fileWriteOutOfSpace)))
        #expect(DownloadEngine.isOutOfSpace(NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))))
        #expect(DownloadEngine.isOutOfSpace(NSError(domain: NSCocoaErrorDomain, code: 1,
                                                    userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))])))
        #expect(!DownloadEngine.isOutOfSpace(URLError(.timedOut)))
        #expect(!DownloadEngine.isOutOfSpace(URLError(.cannotWriteToFile)))
        #expect(!DownloadEngine.isOutOfSpace(URLError(.cannotCreateFile)))
        #expect(DownloadEngine.failure(CocoaError(.fileWriteOutOfSpace)) == .noSpace)
    }

    @Test func engineReattachOnLaunch() async throws {
        let account = OfflineFixtures.account()
        let transfer = TransferID(account: account.storageKey, key: book, asset: 0, path: "book")
        let entry = OfflineFixtures.entry(book, assets: [OfflineFixtures.asset("book", path: "/api/stream/11")])
        let transport = FakeTransport(preset: [TransportTask(id: 77, description: transfer.description),
                                               TransportTask(id: 78, description: "garbage")])
        let h = try await Harness(transport: transport, entries: [entry])
        await h.engine.reattach()
        #expect(await h.engine.runningTransfers()[77] == transfer)
        try? await Task.sleep(for: .milliseconds(200))
        #expect(h.transport.started.isEmpty) // the reattached task is not started twice
        let file = try OfflineFixtures.incoming(Data("%PDF".utf8), in: h.root)
        h.transport.send(.finished(taskID: 77, description: transfer.description, httpStatus: 200, contentType: "application/pdf",
                                   retryAfter: nil, movedTo: file))
        #expect(await eventually { await h.entry(book)?.state == .done })
        #expect(FileManager.default.fileExists(atPath: h.library.entryDirectory(book).appending(path: "book.pdf").path(percentEncoded: false)))
    }

    /// A relaunch has events waiting already, and the first of them makes the engine start what is left to do:
    /// by then it knows the tasks that are alive, and starts none of them again.
    @Test func relaunchKnowsTheLiveTasksBeforeItHandlesTheEventsWaiting() async throws {
        let account = OfflineFixtures.account()
        let one = TransferID(account: account.storageKey, key: album, asset: 0, path: "track-10")
        let two = TransferID(account: account.storageKey, key: album, asset: 1, path: "track-11")
        let entry = OfflineFixtures.entry(album, assets: [OfflineFixtures.asset("track-10", path: "/api/tracks/10/stream"),
                                                          OfflineFixtures.asset("track-11", path: "/api/tracks/11/stream")])
        // the session takes a moment to tell its tasks, long enough for an event to be handled
        let transport = FakeTransport(preset: [TransportTask(id: 78, description: two.description)],
                                      beforeTasks: { try? await Task.sleep(for: .milliseconds(300)) })
        let h = try await Harness(transport: transport, entries: [entry], reattaches: true)
        let file = try OfflineFixtures.incoming(Data("song".utf8), in: h.root)
        transport.send(.finished(taskID: 77, description: one.description, httpStatus: 200, contentType: "audio/aac",
                                 retryAfter: nil, movedTo: file))
        await h.engine.reattach()
        #expect(await eventually { await h.entry(album)?.assets[0].finished == true })
        await h.engine.pump()
        #expect(transport.started.isEmpty)
        #expect(await h.engine.runningTransfers() == [78: two])
    }

    /// Whoever asks for a start before the relaunched engine has seen the session's tasks (the season queue's
    /// tick, a retry) waits for that.
    @Test func nothingStartsBeforeReattach() async throws {
        let account = OfflineFixtures.account()
        let transfer = TransferID(account: account.storageKey, key: book, asset: 0, path: "book")
        let transport = FakeTransport(preset: [TransportTask(id: 77, description: transfer.description)])
        let entry = OfflineFixtures.entry(book, assets: [OfflineFixtures.asset("book", path: "/api/stream/11")])
        let h = try await Harness(transport: transport, entries: [entry], reattaches: true)
        await h.save(album, [OfflineFixtures.asset("detail", path: "/api/music/albums/9")])
        #expect(transport.started.isEmpty)
        await h.engine.reattach()
        #expect(await h.waitStarted(1))
        #expect(transport.started.map(\.path) == ["/api/music/albums/9"])
    }

    // MARK: home and away

    private static let home = URL(string: "http://home.test:8420")!
    private static let away = URL(string: "https://away.test")!

    /// The server's addresses, answering as `atHome` says.
    private final class Place: Sendable {
        private let home = Mutex(true)
        var atHome: Bool {
            get { home.withLock { $0 } }
            set { home.withLock { $0 = newValue } }
        }

        func resolver() -> AddressResolver {
            AddressResolver(addresses: [DownloadEngineTests.home, DownloadEngineTests.away], serverId: "srv", stagger: .milliseconds(1)) { url in
                (url == DownloadEngineTests.home) == self.atHome ? "srv" : nil
            }
        }
    }

    /// A film started at home goes on through the external address once the person has left, from the bytes it
    /// has; back home the same way.
    @Test func runningTransferFollowsTheServersAddress() async throws {
        let h = try await Harness(transport: FakeTransport(endsCancelled: true))
        let place = Place()
        let resolver = place.resolver()
        await resolver.refresh()
        await h.engine.useResolver(resolver, for: "srv")
        await h.save(book, [OfflineFixtures.asset("book", path: "/api/stream/11"),
                            OfflineFixtures.asset("cover", path: "https://image.tmdb.org/t/p/w500/poster.jpg")])
        #expect(await h.waitStarted(2))
        let (first, cover) = (h.transport.started[0], h.transport.started[1])
        #expect(first.request.url?.absoluteString == "http://home.test:8420/api/stream/11")
        place.atHome = false
        await resolver.refresh()
        #expect(await h.waitStarted(3))
        let second = h.transport.started[2]
        #expect(second.request.url?.absoluteString == "https://away.test/api/stream/11")
        #expect(second.request.value(forHTTPHeaderField: "Authorization") == "Bearer tok-1")
        #expect(second.resumeData == Data("resume-\(first.id)".utf8))
        // another host's file has no other address; the move is no failed try
        #expect(!h.transport.cancelled.contains(cover.id))
        #expect(await h.entry(book)?.assets[0].tries == 0)
        #expect(await h.entry(book)?.state == .downloading)
        place.atHome = true
        await resolver.refresh()
        #expect(await h.waitStarted(4))
        #expect(h.transport.started[3].request.url?.host() == "home.test")
        #expect(h.transport.started[3].resumeData == Data("resume-\(second.id)".utf8))
    }

    /// The network flaps: the address is another one for a moment and nothing restarts. Nor when a round
    /// finds the same address, or none at all.
    @Test func anAddressThatComesBackRestartsNothing() async throws {
        let h = try await Harness(transport: FakeTransport(endsCancelled: true), addressSettleDelay: .seconds(4))
        let place = Place()
        let resolver = place.resolver()
        await resolver.refresh()
        await h.engine.useResolver(resolver, for: "srv")
        await h.save(book, [OfflineFixtures.asset("book", path: "/api/stream/11")])
        #expect(await h.waitStarted(1))
        place.atHome = false
        await resolver.refresh()
        #expect(await resolver.active() == Self.away)
        try await Task.sleep(for: .milliseconds(200))
        place.atHome = true
        await resolver.refresh()
        #expect(await resolver.active() == Self.home)
        await resolver.refresh()
        // the last change's look at the transfers
        try await Task.sleep(for: .milliseconds(50))
        await h.engine.addressSettled()
        #expect(h.transport.cancelled.isEmpty)
        #expect(h.transport.started.count == 1)
    }

    /// The home address is only the first of the list until one has answered: a relaunch without the server
    /// leaves the transfers where they are.
    @Test func noAnswerMovesNoTransfer() async throws {
        let account = OfflineFixtures.account()
        let transfer = TransferID(account: account.storageKey, key: book, asset: 0, path: "book")
        let transport = FakeTransport(preset: [TransportTask(id: 77, description: transfer.description,
                                                             url: Self.away.appending(path: "api/stream/11"), allowsCellular: false)])
        let entry = OfflineFixtures.entry(book, assets: [OfflineFixtures.asset("book", path: "/api/stream/11")])
        let h = try await Harness(transport: transport, entries: [entry], reattaches: true)
        let resolver = AddressResolver(addresses: [Self.home, Self.away], serverId: "srv", stagger: .milliseconds(1)) { _ in nil }
        await h.engine.useResolver(resolver, for: "srv")
        await h.engine.reattach()
        await resolver.refresh()
        try await Task.sleep(for: .milliseconds(100))
        await h.engine.addressSettled()
        #expect(transport.cancelled.isEmpty)
        #expect(transport.started.isEmpty)
    }

    /// A background relaunch has no AppModel: the engine finds the address that answers itself, for what it
    /// starts and for the tasks of the run before.
    @Test func backgroundRelaunchAwayFromHomeUsesTheAddressThatAnswers() async throws {
        let (homeHost, awayHost) = (Stub.host(), Stub.host())
        Stub.register(Stub { _ in .fail(URLError(.cannotConnectToHost)) }, host: homeHost)
        Stub.register(Stub { _ in .respond(.json(#"{"ok":true,"version":"dev","serverId":"srv"}"#)) }, host: awayHost)
        let home = URL(string: "http://\(homeHost):8420")!
        let account = OfflineFixtures.account()
        let transfer = TransferID(account: account.storageKey, key: book, asset: 0, path: "book")
        let transport = FakeTransport(preset: [TransportTask(id: 77, description: transfer.description,
                                                             url: home.appending(path: "api/stream/11"), allowsCellular: false)],
                                      endsCancelled: true)
        let entries = [OfflineFixtures.entry(book, assets: [OfflineFixtures.asset("book", path: "/api/stream/11")]),
                       OfflineFixtures.entry(album, assets: [OfflineFixtures.asset("track-10", path: "/api/tracks/10/stream")])]
        let h = try await Harness(transport: transport, entries: entries, plainSession: Stub.session(),
                                  addresses: [home, URL(string: "https://\(awayHost)")!], reattaches: true, asksAddresses: true)
        await h.engine.reattach()
        #expect(await h.waitStarted(2))
        #expect(Set(transport.started.map(\.path)) == ["/api/tracks/10/stream", "/api/stream/11"])
        #expect(transport.started.allSatisfy { $0.request.url?.host() == awayHost })
        #expect(transport.started.first { $0.path == "/api/stream/11" }?.resumeData == Data("resume-77".utf8))
    }

    /// Another server has the home address (the same private IP on another network): it gets no transfer, so no
    /// token, and nothing counts as a failed try. Back home the transfer starts by itself.
    @Test func aStrangerAtTheAddressGetsNoTransfer() async throws {
        let h = try await Harness()
        let id = Mutex("stranger")
        let resolver = AddressResolver(addresses: h.account.addresses, serverId: "srv") { _ in id.withLock { $0 } }
        await h.engine.useResolver(resolver, for: "srv")
        await resolver.refresh()
        await h.save(book, [OfflineFixtures.asset("book", path: "/api/stream/11"),
                            OfflineFixtures.asset("cover", path: "https://image.tmdb.org/t/p/w500/poster.jpg")])
        #expect(await h.waitStarted(1))
        await h.engine.pump()
        #expect(h.transport.started.map { $0.request.url?.host() } == ["image.tmdb.org"])
        #expect(await h.entry(book)?.state == .downloading)
        id.withLock { $0 = "srv" }
        await resolver.refresh()
        #expect(await h.waitStarted(2))
        #expect(h.transport.started[1].request.url?.absoluteString == "http://vault.test:8420/api/stream/11")
        #expect(h.transport.started[1].request.value(forHTTPHeaderField: "Authorization") == "Bearer tok-1")
        #expect(await h.entry(book)?.assets[0].tries == 0)
    }

    /// A background relaunch asks a single address too; what was held back starts when the app comes to the screen
    /// and the server answers.
    @Test func backgroundRelaunchAsksTheOnlyAddress() async throws {
        let host = Stub.host()
        let id = Mutex("stranger")
        let stub = Stub { _ in .respond(.json(#"{"ok":true,"version":"dev","serverId":"\#(id.withLock { $0 })"}"#)) }
        Stub.register(stub, host: host)
        let entry = OfflineFixtures.entry(book, assets: [OfflineFixtures.asset("book", path: "/api/stream/11")])
        let h = try await Harness(entries: [entry], plainSession: Stub.session(), addresses: [URL(string: "http://\(host):8420")!],
                                  reattaches: true, asksAddresses: true)
        await h.engine.reattach()
        #expect(await eventually { !stub.requests.isEmpty })
        await h.engine.pump()
        #expect(h.transport.started.isEmpty)
        id.withLock { $0 = "srv" }
        await h.engine.resumeHeld()
        #expect(await h.waitStarted(1))
        #expect(h.transport.started[0].request.url?.host() == host)
    }

    /// «Загружать только по Wi-Fi» holds for the transfers under way too, with the bytes they have.
    @Test func wifiOnlySwitchReachesRunningTransfers() async throws {
        let h = try await Harness(transport: FakeTransport(endsCancelled: true))
        await h.save(book, [OfflineFixtures.asset("book", path: "/api/stream/11")])
        #expect(await h.waitStarted(1))
        await h.engine.networkRuleChanged() // nothing changed
        #expect(h.transport.cancelled.isEmpty)
        h.defaults.set(false, forKey: DownloadEngine.wifiOnlyKey)
        await h.engine.networkRuleChanged()
        #expect(await h.waitStarted(2))
        #expect(h.transport.started[1].allowsCellular == true)
        #expect(h.transport.started[1].resumeData == Data("resume-\(h.transport.started[0].id)".utf8))
        h.defaults.set(true, forKey: DownloadEngine.wifiOnlyKey)
        await h.engine.networkRuleChanged()
        #expect(await h.waitStarted(3))
        #expect(h.transport.started[2].allowsCellular == false)
        #expect(await h.entry(book)?.assets[0].tries == 0)
    }

    /// A transfer that was done before it could be stopped keeps its file.
    @Test func aTransferDoneWhileItMovesIsKept() async throws {
        let h = try await Harness()
        await h.save(book, [OfflineFixtures.asset("book", path: "/api/stream/11")])
        #expect(await h.waitStarted(1))
        h.defaults.set(false, forKey: DownloadEngine.wifiOnlyKey)
        await h.engine.networkRuleChanged()
        #expect(h.transport.cancelled == [h.transport.started[0].id])
        try h.transport.finish(h.transport.started[0], type: "application/pdf", root: h.root)
        #expect(await eventually { await h.entry(book)?.state == .done })
        #expect(h.transport.started.count == 1)
    }

    @Test func reattachMarksStalePreparationInterrupted() async throws {
        let movie = DownloadKey(kind: .movie, id: 2)
        let h = try await Harness(entries: [OfflineFixtures.entry(movie, assets: [], state: .preparing),
                                            OfflineFixtures.entry(album, assets: [], state: .queued)])
        await h.engine.reattach()
        #expect(await h.entry(movie)?.state == .interrupted)
        #expect(await h.entry(album)?.state == .interrupted)
    }

    /// IOS ended the app while the server was still making the copy. At the next
    /// launch the save starts over on its own (the server gives the same copy, ready by then)
    /// and the file downloads, with no «Повторить» from the person.
    @Test func reattachStartsAnInterruptedPreparationOver() async throws {
        let item = try fixture("item-movie")
        let movie: ItemDetail = try APIClient.decoder.decode(ItemDetail.self, from: item)
        let key = DownloadKey(kind: .movie, id: movie.id)
        let stub = Stub { seen in
            seen.path == "/api/items/\(movie.id)" ? .respond(.data(item)) : .respond(.json("{}", status: 404))
        }
        Stub.register(stub, host: "vault.test")
        let preparer = FakePreparer { id, _ in
            [CopyStatus(id: "aaaaaaaaaaaaaaaa", state: .ready, progress: 1, size: 1000, fileId: id)]
        }
        var entry = OfflineFixtures.entry(key, assets: [], state: .preparing)
        entry.quality = "480"
        let h = try await Harness(preparer: preparer, entries: [entry], session: Stub.session(), plainSession: Stub.session())
        await h.engine.reattach()
        #expect(await eventually { h.transport.started.contains { $0.path == "/api/device-copies/aaaaaaaaaaaaaaaa/file" } })
        #expect(preparer.prepared.count == 1)
        #expect(await h.entry(key)?.state == .downloading)
        #expect(await h.entry(key)?.quality == "480")
    }

    /// A transfer cut mid-way (the proxy closed it, the network dropped) starts again at once
    /// from its resume data, as a task the background session begins after the wait: a timer
    /// of the app's own would not fire while iOS keeps the app suspended.
    @Test func failedTransferRetriesThroughTheSessionWithBackoff() async throws {
        let h = try await Harness(failureRetryDelay: .seconds(2))
        await h.save(book, [OfflineFixtures.asset("book", path: "/api/stream/11", resumable: true)])
        #expect(await h.waitStarted(1))
        #expect(h.transport.started[0].notBefore == nil)
        let before = Date()
        h.transport.fail(h.transport.started[0], resumeData: Data("R1".utf8))
        #expect(await h.waitStarted(2))
        let second = h.transport.started[1]
        #expect(second.resumeData == Data("R1".utf8))
        let wait1 = try #require(second.notBefore).timeIntervalSince(before)
        #expect(wait1 > 1.5 && wait1 < 3)
        h.transport.fail(second, resumeData: Data("R2".utf8))
        #expect(await h.waitStarted(3))
        let wait2 = try #require(h.transport.started[2].notBefore).timeIntervalSince(before)
        #expect(wait2 > 3.5 && wait2 < 5)
        #expect(h.transport.started[2].resumeData == Data("R2".utf8))
        #expect(await h.entry(book)?.state == .downloading)
        // «Повторить» by hand begins at once
        h.transport.fail(h.transport.started[2], resumeData: Data("R3".utf8), forceQuit: true)
        #expect(await eventually { await h.entry(book)?.state == .interrupted })
        await h.engine.retry(book, account: h.account)
        #expect(await h.waitStarted(4))
        #expect(h.transport.started[3].notBefore == nil)
    }

    /// A long file over a link that drops now and then: every cut that came after new bytes
    /// starts the try count over, so the save is not failed after `maxTries` cuts.
    @Test func cutsAfterProgressDoNotUseUpTheTries() async throws {
        let h = try await Harness()
        await h.save(book, [OfflineFixtures.asset("book", path: "/api/stream/11", resumable: true)])
        let cuts = DownloadEngine.maxTries + 3
        for n in 1...cuts {
            #expect(await h.waitStarted(n))
            let s = h.transport.started[n - 1]
            h.transport.send(.progress(taskID: s.id, written: Int64(n) * 1000, expected: 100_000))
            h.transport.fail(s, resumeData: Data("R\(n)".utf8))
        }
        #expect(await h.waitStarted(cuts + 1))
        #expect(await h.entry(book)?.state == .downloading)
        #expect((await h.entry(book)?.assets[0].tries ?? 0) == 1)
    }

    /// Cuts with no new bytes in between still give up after `maxTries`.
    @Test func cutsWithoutProgressFailAfterMaxTries() async throws {
        let h = try await Harness()
        await h.save(book, [OfflineFixtures.asset("book", path: "/api/stream/11", resumable: true)])
        for n in 1...(DownloadEngine.maxTries + 1) {
            #expect(await h.waitStarted(n))
            h.transport.fail(h.transport.started[n - 1], resumeData: Data("R".utf8))
        }
        #expect(await eventually { await h.entry(book)?.state == .failed })
    }

    /// «Отменить» in the ↓ list while the save still fetches its detail (a save started over at
    /// launch is there for a moment): the entry stays gone and no device copy is asked for.
    @Test func removeWhileFetchingTheDetailKeepsTheEntryGone() async throws {
        let item = try fixture("item-movie")
        let movie: ItemDetail = try APIClient.decoder.decode(ItemDetail.self, from: item)
        let key = DownloadKey(kind: .movie, id: movie.id)
        let host = Stub.host()
        Stub.register(Stub { seen in
            seen.path == "/api/items/\(movie.id)" ? .after(0.3, .data(item)) : .respond(.json("{}", status: 404))
        }, host: host)
        let preparer = FakePreparer { id, _ in [CopyStatus(id: "aaaaaaaaaaaaaaaa", state: .ready, progress: 1, size: 1000, fileId: id)] }
        let h = try await Harness(preparer: preparer, session: Stub.session(), plainSession: Stub.session(),
                                  addresses: [URL(string: "http://\(host):8420")!])
        let save = Task { await h.engine.save(DownloadRequest(key: key, title: "T", subtitle: "", poster: nil, quality: "480"), account: h.account) }
        #expect(await eventually { await h.entry(key) != nil })
        await h.engine.remove(key, account: h.account)
        await save.value
        #expect(await h.entry(key) == nil)
        #expect(preparer.prepared.isEmpty)
        #expect(h.transport.started.isEmpty)
    }

    @Test func retryDelayDoublesUpToTheCap() async throws {
        let h = try await Harness(failureRetryDelay: .seconds(2))
        #expect(await h.engine.retryDelay(tries: 1) == 2)
        #expect(await h.engine.retryDelay(tries: 2) == 4)
        #expect(await h.engine.retryDelay(tries: 5) == 32)
        #expect(await h.engine.retryDelay(tries: 10) == DownloadEngine.maxRetryDelay)
    }

    @Test func engineAuthHeader() async throws {
        let h = try await Harness()
        await h.save(book, [OfflineFixtures.asset("book", path: "/api/stream/11")])
        #expect(await h.waitStarted(1))
        let req = h.transport.started[0].request
        #expect(req.url?.absoluteString == "http://vault.test:8420/api/stream/11")
        #expect(req.value(forHTTPHeaderField: "Authorization") == "Bearer tok-1")
        #expect(req.httpShouldHandleCookies == false)
    }

    @Test func engineNoAuthForeignHost() async throws {
        let h = try await Harness()
        let key = DownloadKey(kind: .movie, id: 4)
        await h.save(key, [OfflineFixtures.asset("cover", path: "https://image.tmdb.org/t/p/w500/poster.jpg")])
        #expect(await h.waitStarted(1))
        let req = h.transport.started[0].request
        #expect(req.url?.host() == "image.tmdb.org")
        #expect(req.value(forHTTPHeaderField: "Authorization") == nil)
    }

    @Test func wifiOnlySetsCellularFlag() async throws {
        let h = try await Harness()
        await h.save(book, [OfflineFixtures.asset("book", path: "/api/stream/11")])
        #expect(await h.waitStarted(1))
        #expect(h.transport.started[0].allowsCellular == false) // the default: Wi-Fi only
        h.defaults.set(false, forKey: DownloadEngine.wifiOnlyKey)
        await h.save(album, [OfflineFixtures.asset("detail", path: "/api/music/albums/9")])
        #expect(await h.waitStarted(2))
        #expect(h.transport.started[1].allowsCellular == true)
    }

    @Test func engineUnzipsComic() async throws {
        let h = try await Harness()
        let key = DownloadKey(kind: .comic, id: 17)
        await h.save(key, [OfflineFixtures.asset("vol-18/pages-archive", path: "/api/comics/14/pages.zip", unzip: true, fileId: 14)])
        #expect(await h.waitStarted(1))
        let zip = try #require(Bundle.module.url(forResource: "store3", withExtension: "zip", subdirectory: "Fixtures"))
        try h.transport.finish(h.transport.started[0], type: "application/zip", body: try Data(contentsOf: zip), root: h.root)
        #expect(await eventually { await h.entry(key)?.state == .done })
        let dir = h.library.entryDirectory(key).appending(path: "vol-18")
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path(percentEncoded: false)).sorted()
        #expect(names == ["page-0001.jpg", "page-0002.jpg", "page-0003.jpg"])
    }

    @Test func noSpace() async throws {
        let h = try await Harness(capacity: 100 << 20)
        await h.save(book, [OfflineFixtures.asset("book", path: "/api/stream/11", bytes: 1 << 30)])
        #expect(await eventually { await h.entry(book)?.state == .failed })
        #expect(await h.entry(book)?.error == .noSpace)
        #expect(h.transport.started.isEmpty)
    }

    @Test func failedEntryKeepsResumeDataAndRemoveCancels() async throws {
        let h = try await Harness()
        await h.save(book, [OfflineFixtures.asset("book", path: "/api/stream/11"), OfflineFixtures.asset("cover", path: "/api/images/11")])
        #expect(await h.waitStarted(2))
        // the cover is gone: the entry fails, and its other transfer stops with what it has
        try h.transport.finish(h.transport.started[1], status: 404, root: h.root)
        #expect(await eventually { await h.entry(book)?.state == .failed })
        #expect(h.transport.cancelled == [h.transport.started[0].id])
        await h.engine.retry(book, account: h.account)
        #expect(await h.waitStarted(3))
        #expect(h.transport.started[2].resumeData == Data("resume-\(h.transport.started[0].id)".utf8))
        await h.engine.remove(book, account: h.account)
        #expect(await h.entry(book) == nil)
        #expect(h.transport.cancelled.contains(h.transport.started[2].id))
    }

    // MARK: a single song

    /// Finishes every started transfer as it appears until `done` holds.
    private func finishAll(_ h: Harness, until done: @escaping () async -> Bool) async -> Bool {
        var finished = Set<Int>()
        return await eventually {
            for s in h.transport.started where !finished.contains(s.id) {
                finished.insert(s.id)
                let base = s.transfer?.path ?? ""
                try? h.transport.finish(s, type: base.hasPrefix("track-") ? "audio/aac" : "image/jpeg", body: Data(base.utf8), root: h.root)
            }
            return await done()
        }
    }

    @Test func engineSavesTrack() async throws {
        let song = DownloadPlanTests.song42()
        let songJSON = try APIClient.encoder.encode(song)
        let host = Stub.host()
        let stub = Stub { req in
            req.path == "/api/music/tracks/42" ? .respond(.data(songJSON, headers: ["Content-Type": "application/json"]))
                : .respond(.json(#"{"error":"Не найдено"}"#, status: 404))
        }
        Stub.register(stub, host: host)
        let base = URL(string: "http://\(host):8420")!
        let account = OfflineFixtures.account(address: base)
        let tokens = MemoryTokenStore()
        try tokens.save("tok-1", for: account)
        let root = OfflineFixtures.root()
        let transport = FakeTransport()
        let engine = DownloadEngine(transport: transport, libraries: OfflineLibraries(root: root), tokens: tokens, accounts: { [account] },
                                    defaults: UserDefaults(suiteName: UUID().uuidString)!, session: Stub.session(), plainSession: Stub.session(),
                                    capacity: { _ in nil }, failureRetryDelay: .zero)
        await engine.useResolver(AddressResolver(addresses: [base], probe: { _ in nil }), for: account.serverId)
        await engine.start()
        let key = DownloadKey(kind: .track, id: 42)
        await engine.save(DownloadRequest(key: key, title: song.title, subtitle: song.artist, poster: song.cover), account: account)
        #expect(stub.requests.contains { $0.path == "/api/music/tracks/42" })
        let library = engine.libraries.library(for: account)
        #expect(await library.entry(key)?.assets.map(\.asset.localBase) == ["detail", "cover", "track-42"])
        #expect(await eventually { transport.started.count >= 2 })
        #expect(Set(transport.started.map(\.path)) == ["/api/images/local/9/poster", "/api/tracks/42/stream"])
        var finished = Set<Int>()
        #expect(await eventually {
            for s in transport.started where !finished.contains(s.id) {
                finished.insert(s.id)
                try? transport.finish(s, type: s.path.hasPrefix("/api/tracks") ? "audio/aac" : "image/jpeg", root: root)
            }
            return await library.entry(key)?.state == .done
        })
        let media = OfflineMedia(library: library, tokens: tokens)
        #expect(await media.track(id: 42) == song) // detail.json is the song
        #expect(await media.localAudio(trackId: 42)?.lastPathComponent == "track-42.aac")
    }

    @Test func albumSaveAfterSongSaveKeepsBoth() async throws {
        let h = try await Harness()
        let song = DownloadKey(kind: .track, id: 42)
        await h.save(song, [OfflineFixtures.asset("cover", path: "/api/images/local/9/poster"),
                            OfflineFixtures.asset("track-42", path: "/api/tracks/42/stream")])
        #expect(await finishAll(h) { await h.entry(song)?.state == .done })
        // then the album it is on: a separate entry with its own copy of the song
        await h.save(album, [OfflineFixtures.asset("cover", path: "/api/images/local/9/poster"),
                             OfflineFixtures.asset("track-42", path: "/api/tracks/42/stream"),
                             OfflineFixtures.asset("track-43", path: "/api/tracks/43/stream")])
        #expect(await finishAll(h) { await h.entry(album)?.state == .done })
        #expect(Set(await h.library.entries().map(\.key)) == [song, album])
        // «Удалить с устройства» on the song keeps the album's file
        await h.engine.remove(song, account: h.account)
        #expect(await h.entry(song) == nil)
        #expect(!FileManager.default.fileExists(atPath: h.library.entryDirectory(song).path(percentEncoded: false)))
        #expect(await h.entry(album)?.state == .done)
        let file = h.library.entryDirectory(album).appending(path: "track-42.aac")
        #expect(FileManager.default.fileExists(atPath: file.path(percentEncoded: false)))
        let media = OfflineMedia(library: h.library, tokens: h.tokens)
        #expect(await media.localAudio(trackId: 42)?.path(percentEncoded: false) == file.path(percentEncoded: false))
    }
}
