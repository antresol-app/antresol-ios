import Foundation
import Synchronization
import Testing
@testable import VaultCore

/// Played time: what the player measures, what the queue keeps of it and
/// what the server is told (`played`).
@Suite struct ProgressPlayedTests {
    private func tempFile() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "vault-played-\(UUID().uuidString)/progress.json")
    }

    private func clock(skew: TimeInterval = 0) async -> ServerClock {
        let c = ServerClock(defaults: UserDefaults(suiteName: UUID().uuidString)!, serverId: "s")
        let now = Date()
        if skew != 0 { await c.update(serverDate: now.addingTimeInterval(skew), at: now) }
        return c
    }

    private func body(_ seen: Stub.Seen) throws -> [String: Any] {
        let data = try #require(seen.body)
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func spans(_ json: [String: Any]) -> [[String: Any]] { json["played"] as? [[String: Any]] ?? [] }

    /// Plays from `start` for `seconds`, one call a second, reporting every
    /// event offline; returns the last event's time.
    private func playOffline(_ s: ProgressSync, api: APIClient, item: Int64 = 9, from start: Date, startPos: Double = 0,
                             seconds: Int, reporter r: inout VaultCore.ProgressReporter) async {
        for k in 0...seconds {
            let now = start.addingTimeInterval(Double(k))
            if let e = r.tick(positionSec: startPos + Double(k), playing: true, now: now) {
                await s.report(e, itemId: item, userId: 1, api: api, offline: true)
            }
        }
    }

    @Test func reporterMeasuresPlayedTime() {
        var r = VaultCore.ProgressReporter(durationSec: 3600)
        let t = Date(timeIntervalSince1970: 1_000_000)
        var events: [ProgressEvent] = []
        for k in 0...20 {
            if let e = r.tick(positionSec: Double(k), playing: true, now: t.addingTimeInterval(Double(k))) { events.append(e) }
        }
        #expect(events.map(\.playedMs) == [10_000, 10_000])
        #expect(events.first?.playedFrom == t)
        // a seek forward of 10 minutes between two calls counts at most 2 s (2×)
        _ = r.tick(positionSec: 621, playing: true, now: t.addingTimeInterval(21))
        // paused for a minute: nothing; the pause's event carries the 2 s
        let p = r.pause(positionSec: 621, now: t.addingTimeInterval(22))
        #expect(p?.playedMs == 2000)
        _ = r.tick(positionSec: 621, playing: false, now: t.addingTimeInterval(80))
        // a seek back counts nothing
        _ = r.tick(positionSec: 100, playing: true, now: t.addingTimeInterval(81))
        _ = r.tick(positionSec: 50, playing: true, now: t.addingTimeInterval(82))
        let c = r.close(positionSec: 51, now: t.addingTimeInterval(83))
        #expect(c?.playedMs == 1000)
    }

    /// The owner's case: a 90-minute film watched offline is sent with 90
    /// minutes played, in server time, under one sitting.
    @Test func offlineFilmSendsItsPlayedTime() async throws {
        let h = StubClient { _ in .respond(.data(Data(), status: 204)) }
        let s = ProgressSync(file: tempFile(), clock: await clock(skew: 180))
        var r = VaultCore.ProgressReporter(durationSec: 6000)
        // whole seconds: the times on the wire are to the millisecond
        let start = Date(timeIntervalSince1970: (Date().timeIntervalSince1970 - 7200).rounded(.down))
        await playOffline(s, api: h.client, from: start, seconds: 5400, reporter: &r)
        let queued = try #require(await s.pending().first)
        let span = try #require(queued.played?.first)
        #expect(queued.played?.count == 1)
        #expect(span.ms == 5_400_000)
        #expect(span.from == start && span.to == start.addingTimeInterval(5400))
        let result = await s.flush(h.client, userId: 1)
        #expect(result == FlushResult(sent: 1, dropped: 0, kept: 0))
        let json = try body(try #require(h.stub.requests.first))
        let sent = spans(json)
        #expect(sent.count == 1)
        #expect(sent.first?["ms"] as? Int == 5_400_000)
        #expect(sent.first?["id"] as? String == span.id)
        #expect(sent.first?["from"] as? String == RFC3339.string(from: start.addingTimeInterval(180)))
        #expect(sent.first?["to"] as? String == RFC3339.string(from: start.addingTimeInterval(5400 + 180)))
        #expect(await s.pending().isEmpty)
    }

    /// A pause of more than 30 s starts a new sitting; the queued write keeps
    /// both until it is sent.
    @Test func pauseStartsANewSitting() async throws {
        let h = StubClient { _ in .respond(.data(Data(), status: 204)) }
        let s = ProgressSync(file: tempFile(), clock: await clock())
        var r = VaultCore.ProgressReporter(durationSec: 6000)
        let start = Date().addingTimeInterval(-7200)
        await playOffline(s, api: h.client, from: start, seconds: 600, reporter: &r)
        if let e = r.pause(positionSec: 600, now: start.addingTimeInterval(600)) {
            await s.report(e, itemId: 9, userId: 1, api: h.client, offline: true)
        }
        await playOffline(s, api: h.client, from: start.addingTimeInterval(1800), startPos: 600, seconds: 300, reporter: &r)
        let played = try #require(await s.pending().first?.played)
        #expect(played.map(\.ms) == [600_000, 300_000])
        #expect(Set(played.map(\.id)).count == 2)
    }

    /// A flush that fails keeps the played time; the retry sends the same
    /// sitting (the server credits it once); after it is sent, the sitting
    /// goes on under the same id with what it grew by.
    @Test func retriedFlushResendsTheSameSitting() async throws {
        let fail = Mutex(true)
        let h = StubClient { _ in
            fail.withLock { $0 } ? .respond(.data(Data(), status: 503)) : .respond(.data(Data(), status: 204))
        }
        let s = ProgressSync(file: tempFile(), clock: await clock())
        var r = VaultCore.ProgressReporter(durationSec: 6000)
        let start = Date().addingTimeInterval(-3600)
        await playOffline(s, api: h.client, from: start, seconds: 60, reporter: &r)
        #expect(await s.flush(h.client, userId: 1).stopped)
        fail.withLock { $0 = false }
        #expect(await s.flush(h.client, userId: 1).sent == 1)
        let first = try spans(body(h.stub.requests[0]))
        let retry = try spans(body(h.stub.requests[1]))
        #expect(first.first?["id"] as? String == retry.first?["id"] as? String)
        #expect(retry.first?["ms"] as? Int == 60_000)
        #expect(await s.pending().isEmpty)
        // online now: the next event sends the sitting so far
        let tick = r.tick(positionSec: 70, playing: true, now: start.addingTimeInterval(70))
        let e = try #require(tick)
        await s.report(e, itemId: 9, userId: 1, api: h.client)
        let next = try spans(body(try #require(h.stub.requests.last)))
        #expect(next.first?["id"] as? String == retry.first?["id"] as? String)
        #expect(next.first?["ms"] as? Int == 70_000)
    }

    /// Online playing: each 10-second report goes at once, as before, with
    /// the sitting so far.
    @Test func onlineReportsCarryTheSitting() async throws {
        let h = StubClient { _ in .respond(.data(Data(), status: 204)) }
        let s = ProgressSync(file: tempFile(), clock: await clock())
        var r = VaultCore.ProgressReporter(durationSec: 6000)
        let start = Date().addingTimeInterval(-600)
        for k in 0...30 {
            let now = start.addingTimeInterval(Double(k))
            if let e = r.tick(positionSec: Double(k), playing: true, now: now) {
                let result = await s.report(e, itemId: 9, userId: 1, api: h.client)
                #expect(result == FlushResult(sent: 1, dropped: 0, kept: 0))
            }
        }
        let sent = try h.stub.requests.map { try body($0) }
        #expect(sent.map { $0["positionMs"] as? Int } == [10_000, 20_000, 30_000])
        #expect(sent.map { spans($0).first?["ms"] as? Int } == [10_000, 20_000, 30_000])
        #expect(Set(sent.compactMap { spans($0).first?["id"] as? String }).count == 1)
    }

    /// A queue file written by an older build (no `played`) still opens; its
    /// writes go without the field, so the server infers their time as before.
    @Test func oldQueueFileDecodes() async throws {
        let file = tempFile()
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let at = RFC3339.string(from: Date().addingTimeInterval(-60))
        try Data(#"[{"itemId":4,"userId":1,"at":"\#(at)","positionMs":5000,"durationMs":60000}]"#.utf8).write(to: file)
        let h = StubClient { _ in .respond(.data(Data(), status: 204)) }
        let s = ProgressSync(file: file, clock: await clock())
        let queued = try #require(await s.pending().first)
        #expect(queued.positionMs == 5000 && queued.played == nil)
        _ = await s.flush(h.client, userId: 1)
        let json = try body(try #require(h.stub.requests.first))
        #expect(json["played"] == nil)
        #expect(json["positionMs"] as? Int == 5000)
    }

    /// Watched for an hour offline, then «Отметить как просмотренное»: the
    /// queued position goes (it no longer decides where the item opens), the
    /// hour stays and is sent, stamped a day older so the server keeps the
    /// mark; a write without played time goes entirely, as before.
    @Test func watchedMarkKeepsThePlayedTime() async throws {
        let h = StubClient { _ in .respond(.data(Data(), status: 204)) }
        let file = tempFile()
        let s = ProgressSync(file: file, clock: await clock())
        var r = VaultCore.ProgressReporter(durationSec: 6000)
        let start = Date(timeIntervalSince1970: (Date().timeIntervalSince1970 - 7200).rounded(.down))
        await playOffline(s, api: h.client, from: start, seconds: 3600, reporter: &r)
        await s.record(PendingProgress(itemId: 10, userId: 1, at: start, positionMs: 1000, durationMs: 60_000))
        let mark = Date()
        await s.discard(itemId: 9, userId: 1, madeBy: mark)
        await s.discard(itemId: 10, userId: 1, madeBy: mark)
        let left = await s.pending()
        #expect(left.map(\.itemId) == [9])
        #expect(left.first?.playedOnly == true)
        #expect(await s.queuedNewer(itemId: 9, userId: 1, than: nil) == nil)
        // and the file keeps it so
        let reopened = ProgressSync(file: file, clock: await clock())
        #expect(await reopened.pending().first?.playedOnly == true)
        let result = await s.flush(h.client, userId: 1)
        #expect(result == FlushResult(sent: 1, dropped: 0, kept: 0))
        let json = try body(try #require(h.stub.requests.first))
        #expect(spans(json).first?["ms"] as? Int == 3_600_000)
        #expect(spans(json).first?["to"] as? String == RFC3339.string(from: start.addingTimeInterval(3600)))
        #expect(json["updatedAt"] as? String == RFC3339.string(from: start.addingTimeInterval(3600 - 86400)))
        // played on after the mark: a new write with the position, the sitting goes on
        let tick = r.tick(positionSec: 3610, playing: true, now: start.addingTimeInterval(3610))
        let e = try #require(tick)
        await s.report(e, itemId: 9, userId: 1, api: h.client, offline: true)
        let next = try #require(await s.pending().first)
        #expect(next.holdsPosition && next.played?.first?.ms == 3_610_000)
    }

    /// A write recorded without spans over a queued one with spans keeps them.
    @Test func recordKeepsUnsentSpans() async throws {
        let s = ProgressSync(file: tempFile(), clock: await clock())
        let t = Date().addingTimeInterval(-100)
        let span = PlayedSpan(from: t, to: t.addingTimeInterval(10), ms: 10_000)
        await s.record(PendingProgress(itemId: 3, userId: 1, at: t.addingTimeInterval(10), positionMs: 10_000, durationMs: 60_000, played: [span]))
        await s.record(PendingProgress(itemId: 3, userId: 1, at: t.addingTimeInterval(20), positionMs: 20_000, durationMs: 60_000))
        #expect(await s.pending().first?.played == [span])
    }
}
