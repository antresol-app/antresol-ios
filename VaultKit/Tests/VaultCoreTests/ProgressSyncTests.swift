import Foundation
import Synchronization
import Testing
@testable import VaultCore

@Suite struct ProgressSyncTests {
    private func tempFile() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "vault-sync-\(UUID().uuidString)/progress.json")
    }

    private func clock(skew: TimeInterval = 0) async -> ServerClock {
        let c = ServerClock(defaults: UserDefaults(suiteName: UUID().uuidString)!, serverId: "s")
        // one `now`: two Date() calls would make the offset 179.9999 s and the ms-truncated time 10:02:59.999
        let now = Date()
        if skew != 0 { await c.update(serverDate: now.addingTimeInterval(skew), at: now) }
        return c
    }

    private func entry(_ item: Int64, user: Int64 = 1, at: Date = Date(), pos: Int64 = 1000) -> PendingProgress {
        PendingProgress(itemId: item, userId: user, at: at, positionMs: pos, durationMs: 60_000)
    }

    private func body(_ seen: Stub.Seen) throws -> [String: Any] {
        let data = try #require(seen.body)
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private static func utc(_ text: String) -> Date { RFC3339.date(from: text)! }

    @Test func progressSyncPersists() async throws {
        let file = tempFile()
        let a = ProgressSync(file: file, clock: await clock())
        await a.record(entry(5, pos: 1234))
        let b = ProgressSync(file: file, clock: await clock())
        let pending = await b.pending()
        #expect(pending.count == 1)
        #expect(pending.first?.itemId == 5)
        #expect(pending.first?.positionMs == 1234)
    }

    @Test func progressSyncReplacesSameItem() async throws {
        let s = ProgressSync(file: tempFile(), clock: await clock())
        let t = Date()
        await s.record(entry(5, at: t, pos: 1000))
        await s.record(entry(5, at: t.addingTimeInterval(10), pos: 2000))
        // an older write for the same item does not replace the newer one
        await s.record(entry(5, at: t.addingTimeInterval(5), pos: 1500))
        // another profile's entry for the same item is its own
        await s.record(entry(5, user: 2, at: t, pos: 9000))
        let pending = await s.pending()
        #expect(pending.count == 2)
        #expect(pending.first { $0.userId == 1 }?.positionMs == 2000)
        #expect(pending.first { $0.userId == 2 }?.positionMs == 9000)
    }

    @Test func progressSyncObserverSeesRecords() async throws {
        let seen = Mutex<[Int64]>([])
        let s = ProgressSync(file: tempFile(), clock: await clock()) { p in seen.withLock { $0.append(p.positionMs ?? 0) } }
        let t = Date()
        await s.record(entry(5, at: t, pos: 1000))
        await s.record(entry(5, at: t.addingTimeInterval(-5), pos: 500)) // older: not recorded, not observed
        await s.record(entry(5, at: t.addingTimeInterval(5), pos: 2000))
        #expect(seen.withLock { $0 } == [1000, 2000])
    }

    @Test func progressSyncDiscardItem() async throws {
        let s = ProgressSync(file: tempFile(), clock: await clock())
        await s.record(entry(5))
        await s.record(entry(5, user: 2))
        await s.record(entry(6))
        await s.discard(itemId: 5)
        #expect(await s.pending().map(\.itemId) == [6])
    }

    /// The shared open-position rule (ui-players-2): the queued write wins
    /// over an older server position, compared in server time.
    @Test func queuedNewerComparesInServerTime() async throws {
        let s = ProgressSync(file: tempFile(), clock: await clock(skew: -180)) // the device runs 3 min fast
        let at = Date(timeIntervalSince1970: 100_000)
        await s.record(PendingProgress(itemId: 5, userId: 1, at: at, locator: "page:9", fraction: 0.9))
        // nothing known on the server: the queued one
        #expect(await s.queuedNewer(itemId: 5, userId: 1, than: nil)?.locator == "page:9")
        // the queued write is 3 min earlier in server time: a server write 2 min before it (device time) is newer
        #expect(await s.queuedNewer(itemId: 5, userId: 1, than: at.addingTimeInterval(-120)) == nil)
        #expect(await s.queuedNewer(itemId: 5, userId: 1, than: at.addingTimeInterval(-240))?.locator == "page:9")
        // another profile or item, or a write without what the caller needs
        #expect(await s.queuedNewer(itemId: 5, userId: 2, than: nil) == nil)
        #expect(await s.queuedNewer(itemId: 6, userId: 1, than: nil) == nil)
        #expect(await s.queuedNewer(itemId: 5, userId: 1, than: nil, where: { $0.positionMs != nil }) == nil)
    }

    @Test func progressSyncBodyUsesServerClock() async throws {
        let h = StubClient { _ in .respond(.data(Data(), status: 204)) }
        let s = ProgressSync(file: tempFile(), clock: await clock(skew: 180))
        // a recent `at` (the 30-day rule), at 10:00:00.000 UTC of today
        let day = RFC3339.string(from: Date()).prefix(10)
        var at = Self.utc("\(day)T10:00:00.000Z")
        if at > Date() { at = at.addingTimeInterval(-86400) }
        await s.record(entry(7, at: at, pos: 2_400_000))
        let result = await s.flush(h.client, userId: 1)
        #expect(result == FlushResult(sent: 1, dropped: 0, kept: 0))
        let req = try #require(h.stub.requests.first)
        #expect(req.method == "PUT")
        #expect(req.path == "/api/progress/7")
        #expect(req.header("Content-Type") == "application/json")
        let json = try body(req)
        let updatedAt = try #require(json["updatedAt"] as? String)
        #expect(updatedAt.hasSuffix("T10:03:00.000Z"))
        #expect(updatedAt == RFC3339.string(from: at.addingTimeInterval(180)))
        #expect(json["positionMs"] as? Int == 2_400_000)
        #expect(json["durationMs"] as? Int == 60_000)
        #expect(json["locator"] == nil)
        #expect(await s.pending().isEmpty)
    }

    @Test func progressSyncLocatorBody() async throws {
        let h = StubClient { _ in .respond(.data(Data(), status: 204)) }
        let s = ProgressSync(file: tempFile(), clock: await clock())
        await s.record(PendingProgress(itemId: 8, userId: 1, at: Date(), locator: "page:12", fraction: 0.4))
        _ = await s.flush(h.client, userId: 1)
        let json = try body(try #require(h.stub.requests.first))
        #expect(json["locator"] as? String == "page:12")
        #expect(json["fraction"] as? Double == 0.4)
        #expect(json["positionMs"] == nil)
        #expect(json["updatedAt"] is String)
    }

    @Test func progressSyncStatusRules() async throws {
        func run(_ outcome: Stub.Outcome) async -> (FlushResult, [Int64], Int) {
            let h = StubClient { req in req.path == "/api/progress/1" ? outcome : .respond(.data(Data(), status: 204)) }
            let s = ProgressSync(file: tempFile(), clock: await clock())
            let t = Date()
            await s.record(entry(1, at: t.addingTimeInterval(-20)))
            await s.record(entry(2, at: t.addingTimeInterval(-10)))
            let r = await s.flush(h.client, userId: 1)
            return (r, await s.pending().map(\.itemId).sorted(), h.stub.requests.count)
        }
        // 404 / 410: settled by dropping
        let notFound = await run(.respond(.json(#"{"error":"Не найдено"}"#, status: 404)))
        #expect(notFound.0 == FlushResult(sent: 1, dropped: 1, kept: 0))
        #expect(notFound.1.isEmpty)
        let gone = await run(.respond(.data(Data(), status: 410)))
        #expect(gone.0 == FlushResult(sent: 1, dropped: 1, kept: 0))
        // 400: kept, the next entry still goes
        let bad = await run(.respond(.json(#"{"error":"Неверное время записи"}"#, status: 400)))
        #expect(bad.0 == FlushResult(sent: 1, dropped: 0, kept: 1))
        #expect(bad.1 == [1])
        #expect(bad.2 == 2)
        // 401: stop; the second entry is not sent
        let unauthorized = await run(.respond(.json("{}", status: 401)))
        #expect(unauthorized.0 == FlushResult(sent: 0, dropped: 0, kept: 2, stopped: true))
        #expect(unauthorized.1 == [1, 2])
        #expect(unauthorized.2 == 1)
        let forbidden = await run(.respond(.data(Data(), status: 403, headers: ["X-Vault-Error": "remote-passwordless"])))
        #expect(forbidden.0.kept == 2 && forbidden.0.stopped && forbidden.2 == 1)
        // offline: kept, and said to be unreachable (the app learns it is offline)
        let offline = await run(.fail(URLError(.notConnectedToInternet)))
        #expect(offline.0 == FlushResult(sent: 0, dropped: 0, kept: 2, stopped: true, unreachable: true))
        #expect(offline.2 == 1)
        // 503 / 429 / 408: kept, stop
        for status in [503, 429, 408, 500] {
            let busy = await run(.respond(.data(Data(), status: status)))
            // the server answered: it is there, only busy or refusing
            #expect(busy.0 == FlushResult(sent: 0, dropped: 0, kept: 2, stopped: true), "\(status)")
            #expect(busy.2 == 1, "\(status)")
        }
    }

    @Test func progressSyncFlushesOnlyThatProfile() async throws {
        let h = StubClient { _ in .respond(.data(Data(), status: 204)) }
        let s = ProgressSync(file: tempFile(), clock: await clock())
        await s.record(entry(1, user: 1))
        await s.record(entry(2, user: 2))
        let r = await s.flush(h.client, userId: 1)
        #expect(r == FlushResult(sent: 1, dropped: 0, kept: 0))
        #expect(h.stub.requests.map(\.path) == ["/api/progress/1"])
        #expect(await s.pending().map(\.userId) == [2])
    }

    @Test func progressSyncDrops30Days() async throws {
        let h = StubClient { _ in .respond(.data(Data(), status: 204)) }
        let s = ProgressSync(file: tempFile(), clock: await clock())
        await s.record(entry(1, at: Date().addingTimeInterval(-31 * 86400)))
        await s.record(entry(2, at: Date().addingTimeInterval(-29 * 86400)))
        let r = await s.flush(h.client, userId: 1)
        #expect(r == FlushResult(sent: 1, dropped: 1, kept: 0))
        #expect(h.stub.requests.map(\.path) == ["/api/progress/2"])
    }

    @Test func progressSyncCap200() async throws {
        let file = tempFile()
        let s = ProgressSync(file: file, clock: await clock())
        let t = Date()
        for i in 1...205 {
            await s.record(entry(Int64(i), at: t.addingTimeInterval(Double(i))))
        }
        let pending = await s.pending()
        #expect(pending.count == 200)
        #expect(Set(pending.map(\.itemId)) == Set((6...205).map(Int64.init)))
        #expect(await ProgressSync(file: file, clock: await clock()).pending().count == 200)
    }

    /// A newer record that arrives while its item is in flight survives the
    /// 204 of the older write.
    @Test func progressSyncKeepsNewerRecordDuringFlush() async throws {
        let file = tempFile()
        let s = ProgressSync(file: file, clock: await clock())
        let t = Date()
        await s.record(entry(1, at: t.addingTimeInterval(-10), pos: 1000))
        let h = StubClient { _ in
            // the player saves again while the request is on the wire
            let done = DispatchSemaphore(value: 0)
            Task {
                await s.record(PendingProgress(itemId: 1, userId: 1, at: t, positionMs: 5000, durationMs: 60_000))
                done.signal()
            }
            done.wait()
            return .respond(.data(Data(), status: 204))
        }
        let r = await s.flush(h.client, userId: 1)
        #expect(r.sent == 1)
        let pending = await s.pending()
        #expect(pending.map(\.positionMs) == [5000])
    }

    /// Waits until the stub has seen `n` requests.
    private func seen(_ stub: Stub, _ n: Int) async throws {
        #expect(await eventually { stub.requests.count >= n })
    }

    private func reports(_ s: ProgressSync, _ api: APIClient, positions: [Int64], start: Date) async -> [FlushResult] {
        await withTaskGroup(of: FlushResult.self) { group in
            for (k, pos) in positions.enumerated() {
                let e = ProgressEvent(positionMs: pos, durationMs: 60_000, at: start.addingTimeInterval(Double(k + 1)), isFinal: k == positions.count - 1)
                group.addTask { await s.report(e, itemId: 1, userId: 1, api: api) }
            }
            return await group.reduce(into: []) { $0.append($1) }
        }
    }

    /// Reports made while a slow flush is on the wire join it: one more pass
    /// at most, and it carries the final position.
    @Test func progressSyncCoalescesFlushes() async throws {
        // slow, without holding the loading thread other tests' requests share
        let h = StubClient { _ in .after(0.3, .data(Data(), status: 204)) }
        let s = ProgressSync(file: tempFile(), clock: await clock())
        let t = Date().addingTimeInterval(-60)
        await s.record(entry(1, at: t, pos: 1000))
        let first = Task { await s.flush(h.client, userId: 1) }
        try await seen(h.stub, 1)
        let results = await reports(s, h.client, positions: [2000, 3000, 4000, 5000, 6000], start: t)
        _ = await first.value
        #expect(results.count == 5)
        #expect(await s.passes == 2)
        #expect(h.stub.requests.count == 2)
        let last = try body(try #require(h.stub.requests.last))
        #expect(last["positionMs"] as? Int == 6000)
        #expect(await s.pending().isEmpty)
    }

    /// A server that hangs until the request times out (a home address seen
    /// from away): one pass, no line of flushes behind it, and the final
    /// position stays queued for the back-online flush.
    @Test func progressSyncHungServerNoBacklog() async throws {
        let h = StubClient { _ in .failAfter(0.3, URLError(.timedOut)) }
        let s = ProgressSync(file: tempFile(), clock: await clock())
        let t = Date().addingTimeInterval(-60)
        await s.record(entry(1, at: t, pos: 1000))
        let first = Task { await s.flush(h.client, userId: 1) }
        try await seen(h.stub, 1)
        let results = await reports(s, h.client, positions: [2000, 3000, 4000, 5000, 6000], start: t)
        _ = await first.value
        // no line of flushes: one pass and one request, however long the machine took
        #expect(results.allSatisfy { $0.kept == 1 })
        // no answer in time: the server cannot be reached
        #expect(results.allSatisfy { $0.unreachable })
        #expect(await s.passes == 1)
        #expect(h.stub.requests.count == 1)
        #expect(await s.pending().map(\.positionMs) == [6000])
        // back online: the next flush delivers it
        let ok = StubClient { _ in .respond(.data(Data(), status: 204)) }
        #expect(await s.flush(ok.client, userId: 1) == FlushResult(sent: 1, dropped: 0, kept: 0))
    }

    @Test func reportOfflineOnlyQueues() async throws {
        let h = StubClient { _ in .respond(.data(Data(), status: 204)) }
        let s = ProgressSync(file: tempFile(), clock: await clock())
        let e = ProgressEvent(positionMs: 3000, durationMs: 60_000, at: Date(), isFinal: false)
        let r = await s.report(e, itemId: 9, userId: 1, api: h.client, offline: true)
        #expect(r == FlushResult(sent: 0, dropped: 0, kept: 1, stopped: true))
        #expect(h.stub.requests.isEmpty)
        #expect(await s.pending().first?.positionMs == 3000)
    }

    /// An item discarded while an earlier entry is on the wire is not sent.
    @Test func progressSyncDiscardDuringFlush() async throws {
        let h = StubClient { req in
            req.path == "/api/progress/1" ? .after(0.3, .data(Data(), status: 204)) : .respond(.data(Data(), status: 204))
        }
        let s = ProgressSync(file: tempFile(), clock: await clock())
        let t = Date()
        await s.record(entry(1, at: t.addingTimeInterval(-20)))
        await s.record(entry(2, at: t.addingTimeInterval(-10)))
        let flush = Task { await s.flush(h.client, userId: 1) }
        try await seen(h.stub, 1)
        await s.discard(itemId: 2)
        #expect(await flush.value == FlushResult(sent: 1, dropped: 0, kept: 0))
        #expect(h.stub.requests.map(\.path) == ["/api/progress/1"])
    }

    /// A discard that lands while the send waits for the corrected clock:
    /// the entry is not sent.
    @Test func progressSyncDiscardWhileClockAwaited() async throws {
        let h = StubClient { _ in .respond(.data(Data(), status: 204)) }
        let s = ProgressSync(file: tempFile(), clock: await clock())
        await s.record(entry(2, at: Date().addingTimeInterval(-10)))
        let (waiting, waiter) = AsyncStream<Void>.makeStream()
        let (go, release) = AsyncStream<Void>.makeStream()
        await s.setClockWait {
            waiter.yield()
            for await _ in go { break }
        }
        let flush = Task { await s.flush(h.client, userId: 1) }
        for await _ in waiting { break }
        await s.discard(itemId: 2)
        release.yield()
        #expect(await flush.value == FlushResult(sent: 0, dropped: 0, kept: 0))
        #expect(h.stub.requests.isEmpty)
    }

    @Test func progressSyncUnreadableFileMovedAside() async throws {
        let file = tempFile()
        try AtomicFile.write(Data("not json".utf8), to: file)
        let s = ProgressSync(file: file, clock: await clock())
        #expect(await s.pending().isEmpty)
        let aside = file.appendingPathExtension("bad")
        #expect(try String(contentsOf: aside, encoding: .utf8) == "not json")
    }

    /// The queue's file cannot be read when the app starts (before the first
    /// unlock after a restart, no file descriptor left): it stays as it is,
    /// a position recorded meanwhile is not written over it, and when it can
    /// be read its writes are back, the newer one of an item winning.
    @Test func progressSyncFileThatCannotBeReadComesBack() async throws {
        for error in FlakyReader.passing {
            let file = tempFile()
            let before = ProgressSync(file: file, clock: await clock())
            await before.record(entry(5, at: Date(timeIntervalSinceNow: -60), pos: 1000))
            await before.record(entry(9, at: Date(timeIntervalSinceNow: -60), pos: 2000))
            let bytes = try Data(contentsOf: file)
            let reader = FlakyReader(error)
            let s = ProgressSync(file: file, clock: await clock(), read: reader.read)
            #expect(await s.pending().isEmpty)
            await s.record(entry(9, pos: 7000))
            #expect(await s.pending().map(\.positionMs) == [7000])
            #expect(try Data(contentsOf: file) == bytes)
            #expect(!FileManager.default.fileExists(atPath: file.appendingPathExtension("bad").path(percentEncoded: false)))
            reader.heal()
            #expect(await s.pending().map(\.itemId) == [5, 9])
            #expect(await s.pending().map(\.positionMs) == [1000, 7000])
            // the next write holds both
            await s.record(entry(11, pos: 3000))
            #expect(await ProgressSync(file: file, clock: await clock()).pending().map(\.itemId) == [5, 9, 11])
        }
    }

    @Test func reportRecordsThenFlushes() async throws {
        let h = StubClient { _ in .fail(URLError(.notConnectedToInternet)) }
        let s = ProgressSync(file: tempFile(), clock: await clock())
        let event = ProgressEvent(positionMs: 3000, durationMs: 60_000, at: Date(), isFinal: false)
        let r = await s.report(event, itemId: 9, userId: 1, api: h.client)
        #expect(r.kept == 1)
        #expect(await s.pending().first?.positionMs == 3000)
        #expect(h.stub.requests.count == 1)
    }

    /// «Непросмотренное» carries no time even with a skewed clock: the
    /// server stamps it with its own now, so it is never a no-op.
    @Test func setWatchedLetsTheServerStampTheMark() async throws {
        let h = StubClient(clock: await clock(skew: -3600)) { _ in .respond(.data(Data(), status: 204)) }
        try await h.client.setWatched(id: 7, watched: false)
        let req = try #require(h.stub.requests.first)
        #expect(req.method == "POST")
        #expect(req.path == "/api/items/7/watched")
        let json = try body(req)
        #expect(json["watched"] as? Bool == false)
        #expect(json["updatedAt"] == nil)
    }

    /// After a mark: only that profile's writes made by then go.
    @Test func progressSyncDiscardPerProfileBeforeTheMark() async throws {
        let s = ProgressSync(file: tempFile(), clock: await clock())
        let mark = Date().addingTimeInterval(-60)
        await s.record(entry(5, at: mark.addingTimeInterval(-10)))
        await s.record(entry(5, user: 2, at: mark.addingTimeInterval(-10)))
        await s.record(entry(6, at: mark.addingTimeInterval(10)))
        await s.discard(itemId: 5, userId: 1, madeBy: mark)
        await s.discard(itemId: 6, userId: 1, madeBy: mark) // recorded while the mark was on the wire: kept
        #expect(await s.pending().map { "\($0.itemId)/\($0.userId)" }.sorted() == ["5/2", "6/1"])
    }

    /// The server shows an «unwatched» mark as no position with the mark's
    /// time: a write queued here before it no longer decides where the item
    /// opens (the server ignores it when it is sent).
    @Test func unwatchedMarkOutranksOlderQueuedWrite() async throws {
        let s = ProgressSync(file: tempFile(), clock: await clock())
        let at = Date().addingTimeInterval(-600)
        await s.record(entry(5, at: at, pos: 59_000))
        let unmarked = try APIClient.decoder.decode(ServerProgress.self, from: Data(
            #"{"positionMs":0,"durationMs":0,"finished":false,"locator":"","fraction":0,"updatedAt":"\#(RFC3339.string(from: at.addingTimeInterval(60)))"}"#.utf8))
        #expect(unmarked.positionMs == 0)
        #expect(await s.queuedNewer(itemId: 5, userId: 1, than: unmarked.updatedAt) == nil)
        // a write after the mark still wins
        await s.record(entry(5, at: at.addingTimeInterval(120), pos: 3000))
        #expect(await s.queuedNewer(itemId: 5, userId: 1, than: unmarked.updatedAt)?.positionMs == 3000)
    }

    @Test func defaultFileUsesStorageKey() {
        let account = ServerAccount(serverId: "abc", addresses: [], userId: 3, userName: "x", avatar: "")
        let base = URL(filePath: "/tmp/support")
        #expect(ProgressSync.file(for: account, in: base).path(percentEncoded: false) == "/tmp/support/Vault/Sync/abc/3/progress.json")
    }
}
