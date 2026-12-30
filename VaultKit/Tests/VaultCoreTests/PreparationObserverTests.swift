import Foundation
import Synchronization
import Testing
@testable import VaultCore

/// Records what the engine tells of its preparations.
final class RecordingObserver: PreparationObserver {
    enum Event: Equatable {
        case started(String)
        case progressed(Double)
        case ended(PreparationEnd)
    }

    private let log = Mutex<[Event]>([])
    private let preparations = Mutex<[Preparation]>([])
    var events: [Event] { log.withLock { $0 } }
    var started: [Preparation] { preparations.withLock { $0 } }

    func preparationStarted(_ preparation: Preparation) async {
        preparations.withLock { $0.append(preparation) }
        log.withLock { $0.append(.started(preparation.title)) }
    }

    func preparationProgressed(_ preparation: Preparation, fraction: Double) async {
        log.withLock { $0.append(.progressed(fraction)) }
    }

    func preparationEnded(_ preparation: Preparation, _ end: PreparationEnd) async {
        log.withLock { $0.append(.ended(end)) }
    }
}

/// A copy the server keeps making: one queued status, then nothing until cancelled.
final class EndlessPreparer: CopyPreparing {
    func options(fileId: Int64, quality: String) async throws -> CopyOptions? { nil }

    func prepare(fileId: Int64, quality: String, audio: [CopyAudioRef]) -> AsyncThrowingStream<CopyStatus, Error> {
        AsyncThrowingStream { c in
            c.yield(CopyStatus(id: "cccccccccccccccc", state: .running, progress: 0.25, size: 0, fileId: fileId))
            let task = Task {
                try? await Task.sleep(for: .seconds(60))
                c.finish()
            }
            c.onTermination = { _ in task.cancel() }
        }
    }
}

/// An observer that holds the engine in `preparationStarted` until `open()` (the main actor busy).
final class GatedObserver: PreparationObserver {
    private let gate = AsyncStream<Void>.makeStream()
    private let state = Mutex<(entered: Bool, ends: [PreparationEnd])>((false, []))
    var entered: Bool { state.withLock { $0.entered } }
    var ends: [PreparationEnd] { state.withLock { $0.ends } }

    func open() { gate.continuation.yield(()) }

    func preparationStarted(_ preparation: Preparation) async {
        state.withLock { $0.entered = true }
        for await _ in gate.stream { break }
    }

    func preparationProgressed(_ preparation: Preparation, fraction: Double) async {}

    func preparationEnded(_ preparation: Preparation, _ end: PreparationEnd) async {
        state.withLock { $0.ends.append(end) }
    }
}

@Suite struct PreparationObserverTests {
    private func movie() throws -> ItemDetail {
        try APIClient.decoder.decode(ItemDetail.self, from: try fixture("item-movie"))
    }

    private func save(_ h: DownloadEngineTests.Harness, _ movie: ItemDetail) async throws -> DownloadKey {
        let key = DownloadKey(kind: .movie, id: movie.id)
        let request = DownloadRequest(key: key, title: "Fixture One", subtitle: "", poster: nil, quality: "720")
        let detail = try fixture("item-movie")
        let engine = h.engine
        let account = h.account
        Task { await engine.save(request, detail: .video(movie, copies: [:]), detailJSON: detail, account: account) }
        return key
    }

    @Test func readyCopyReportsProgressThenEnd() async throws {
        let movie = try movie()
        let preparer = FakePreparer { id, _ in
            [CopyStatus(id: "aaaaaaaaaaaaaaaa", state: .queued, progress: 0, size: 0, fileId: id),
             CopyStatus(id: "aaaaaaaaaaaaaaaa", state: .running, progress: 0.4, size: 0, fileId: id),
             CopyStatus(id: "aaaaaaaaaaaaaaaa", state: .running, progress: 0.4, size: 0, fileId: id),
             CopyStatus(id: "aaaaaaaaaaaaaaaa", state: .ready, progress: 1, size: 1000, fileId: id)]
        }
        let h = try await DownloadEngineTests.Harness(preparer: preparer)
        let observer = RecordingObserver()
        await h.engine.setPreparationObserver(observer)
        _ = try await save(h, movie)
        #expect(await eventually { observer.events.last == .ended(.ready) })
        // a poll with nothing new tells nothing
        #expect(observer.events == [.started("Fixture One"), .progressed(0.4), .progressed(1), .ended(.ready)])
        #expect(await eventually { h.transport.started.contains { $0.path == "/api/device-copies/aaaaaaaaaaaaaaaa/file" } })
    }

    @Test func failedCopyEndsFailed() async throws {
        let movie = try movie()
        let preparer = FakePreparer { id, _ in
            [CopyStatus(id: "aaaaaaaaaaaaaaaa", state: .failed, progress: 0, size: 0, fileId: id)]
        }
        let h = try await DownloadEngineTests.Harness(preparer: preparer)
        let observer = RecordingObserver()
        await h.engine.setPreparationObserver(observer)
        let key = try await save(h, movie)
        #expect(await eventually { observer.events.last == .ended(.failed) })
        #expect(await h.entry(key)?.state == .failed)
    }

    /// Stop in the system's UI: the save is cancelled as «Отменить» in the ↓ list.
    @Test func cancelSaveRemovesThePreparingEntry() async throws {
        let movie = try movie()
        let h = try await DownloadEngineTests.Harness(preparer: EndlessPreparer())
        let observer = RecordingObserver()
        await h.engine.setPreparationObserver(observer)
        let key = try await save(h, movie)
        #expect(await eventually { observer.events.contains(.progressed(0.25)) })
        #expect(await h.engine.hasPreparations)
        let p = try #require(observer.started.first)
        #expect(p.key == key && p.account == h.account.storageKey)
        await h.engine.cancelSave(p.key, accountKey: p.account)
        #expect(await eventually { observer.events.last == .ended(.cancelled) })
        #expect(await h.entry(key) == nil)
        #expect(await eventually { await !h.engine.hasPreparations })
        #expect(h.transport.started.isEmpty)
    }

    /// «Отменить» while the observer is still being told of the start: the preparation stops, the removed save does
    /// not come back with a download.
    @Test func removalWhileTheObserverIsToldStopsThePreparation() async throws {
        let movie = try movie()
        let preparer = FakePreparer { id, _ in [CopyStatus(id: "aaaaaaaaaaaaaaaa", state: .ready, progress: 1, size: 1000, fileId: id)] }
        let h = try await DownloadEngineTests.Harness(preparer: preparer)
        let observer = GatedObserver()
        await h.engine.setPreparationObserver(observer)
        let key = try await save(h, movie)
        #expect(await eventually { observer.entered })
        await h.engine.remove(key, account: h.account)
        observer.open()
        #expect(await eventually { !observer.ends.isEmpty })
        #expect(observer.ends == [.cancelled])
        #expect(await eventually { await !h.engine.hasPreparations })
        #expect(await h.entry(key) == nil)
        #expect(h.transport.started.isEmpty)
    }

    @Test func prepareFractionSpansAllCopies() {
        func s(_ state: CopyStatus.State, _ p: Double) -> CopyStatus {
            CopyStatus(id: "aaaaaaaaaaaaaaaa", state: state, progress: p, size: 0, fileId: 1)
        }
        #expect(DownloadEngine.prepareFraction(s(.running, 0.5), part: 0, of: 1) == 0.5)
        #expect(DownloadEngine.prepareFraction(s(.running, 0.5), part: 1, of: 2) == 0.75)
        #expect(DownloadEngine.prepareFraction(s(.ready, 0.2), part: 0, of: 2) == 0.5)
        // out-of-range server values stay within 0…1
        #expect(DownloadEngine.prepareFraction(s(.running, 1.7), part: 0, of: 1) == 1)
        #expect(DownloadEngine.prepareFraction(s(.running, -1), part: 0, of: 1) == 0)
        #expect(DownloadEngine.prepareFraction(s(.running, 0.5), part: 0, of: 0) == 0.5)
    }
}
