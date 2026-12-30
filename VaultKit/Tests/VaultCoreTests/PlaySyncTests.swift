import Foundation
import Testing
@testable import VaultCore

@Suite struct PlaySyncTests {
    private func tempFile() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "vault-plays-\(UUID().uuidString)/plays.json")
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

    /// A plays file that cannot be read at start stays, and comes back before the plays counted since.
    @Test func playSyncFileThatCannotBeReadComesBack() async throws {
        for error in FlakyReader.passing {
            let file = tempFile()
            let t = Date(timeIntervalSinceNow: -600)
            await PlaySync(file: file, clock: await clock()).record(trackId: 1, at: t)
            let bytes = try Data(contentsOf: file)
            let reader = FlakyReader(error)
            let s = PlaySync(file: file, clock: await clock(), read: reader.read)
            #expect(await s.pending().isEmpty)
            await s.record(trackId: 2, at: t.addingTimeInterval(60))
            #expect(try Data(contentsOf: file) == bytes)
            reader.heal()
            #expect(await s.pending().map(\.trackId) == [1, 2])
            await s.record(trackId: 3, at: t.addingTimeInterval(120))
            #expect(await PlaySync(file: file, clock: await clock()).pending().map(\.trackId) == [1, 2, 3])
        }
    }

    @Test func playSyncSendsAtWithClock() async throws {
        let h = StubClient { _ in .respond(.data(Data(), status: 204)) }
        let s = PlaySync(file: tempFile(), clock: await clock(skew: -180))
        let day = RFC3339.string(from: Date()).prefix(10)
        var at = RFC3339.date(from: "\(day)T10:00:00.000Z")!
        if at > Date() { at = at.addingTimeInterval(-86400) }
        let result = await s.report(trackId: 11, at: at, api: h.client)
        #expect(result == FlushResult(sent: 1, dropped: 0, kept: 0))
        let req = try #require(h.stub.requests.first)
        #expect(req.method == "POST")
        #expect(req.path == "/api/music/plays")
        #expect(req.header("Content-Type") == "application/json")
        #expect(req.header("Authorization") == "Bearer tok")
        let json = try body(req)
        #expect(json["trackId"] as? Int == 11)
        // the device clock runs 3 minutes fast: the server's time is sent
        #expect((json["at"] as? String)?.hasSuffix("T09:57:00.000Z") == true)
        #expect(await s.pending().isEmpty)
    }

    @Test func playSyncKeepsOffline() async throws {
        let file = tempFile()
        let down = StubClient { _ in .fail(URLError(.notConnectedToInternet)) }
        let s = PlaySync(file: file, clock: await clock())
        let t = Date()
        // two plays of the same track are two entries (no merging)
        _ = await s.report(trackId: 11, at: t.addingTimeInterval(-60), api: down.client)
        let r = await s.report(trackId: 11, at: t, api: down.client)
        #expect(r.kept == 2)
        // the app knows it is offline: only queued
        let quiet = await s.report(trackId: 12, at: t, api: down.client, offline: true)
        #expect(quiet == FlushResult(sent: 0, dropped: 0, kept: 3, stopped: true))
        #expect(r.stopped)
        #expect(down.stub.requests.count == 2) // the second flush stopped at its first entry
        // persisted: a new queue on the same file sends them in order
        let up = StubClient { req in
            .respond(.data(Data(), status: playTrackId(req) == 12 ? 404 : 204))
        }
        let again = PlaySync(file: file, clock: await clock())
        #expect(await again.pending().count == 3)
        let sent = await again.flush(up.client)
        #expect(sent == FlushResult(sent: 2, dropped: 1, kept: 0))
        #expect(up.stub.requests.count == 3)
        #expect(await again.pending().isEmpty)
    }

    @Test func playSyncDropsOldAndCaps() async throws {
        let h = StubClient { _ in .respond(.data(Data(), status: 204)) }
        let s = PlaySync(file: tempFile(), clock: await clock())
        await s.record(trackId: 1, at: Date().addingTimeInterval(-31 * 86400))
        let r = await s.flush(h.client)
        #expect(r == FlushResult(sent: 0, dropped: 1, kept: 0))
        #expect(h.stub.requests.isEmpty)
        for i in 0..<(PlaySync.maxEntries + 5) { await s.record(trackId: Int64(i), at: Date()) }
        let pending = await s.pending()
        #expect(pending.count == PlaySync.maxEntries)
        #expect(pending.first?.trackId == 5)
    }

    @Test func playSyncRejectedKeepsAndContinues() async throws {
        let h = StubClient { req in
            .respond(playTrackId(req) == 1 ? .json(#"{"error":"x"}"#, status: 400) : .data(Data(), status: 204))
        }
        let s = PlaySync(file: tempFile(), clock: await clock())
        await s.record(trackId: 1, at: Date().addingTimeInterval(-2))
        await s.record(trackId: 2, at: Date())
        let r = await s.flush(h.client)
        #expect(r == FlushResult(sent: 1, dropped: 0, kept: 1))
        #expect(await s.pending().map(\.trackId) == [1])
    }
}

/// The `trackId` of a `POST /api/music/plays` body.
private func playTrackId(_ seen: Stub.Seen) -> Int? {
    guard let data = seen.body, let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
    return json["trackId"] as? Int
}
