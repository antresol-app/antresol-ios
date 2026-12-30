import Foundation
import Synchronization
import Testing
@testable import VaultCore

/// A server with the real rule (progress.applies): its own time and revisions.
final class FakeAnnotationServer: Sendable {
    private struct State {
        var rows: [String: Annotation] = [:]
        var rev: Int64 = 0
        var up = true
        var refuse = false
    }
    private let state = Mutex(State())
    static let now = RFC3339.date(from: "2026-11-02T12:00:00.000Z")!

    var up: Bool {
        get { state.withLock { $0.up } }
        set { state.withLock { $0.up = newValue } }
    }
    var refuse: Bool {
        get { state.withLock { $0.refuse } }
        set { state.withLock { $0.refuse = newValue } }
    }
    var rows: [Annotation] { state.withLock { Array($0.rows.values) } }

    /// Another device's write.
    @discardableResult
    func apply(_ a: Annotation) -> Annotation {
        state.withLock { s in
            let cur = s.rows[a.id]
            let ok: Bool
            if let cur {
                ok = cur.deleted ? (a.deleted && a.rev >= cur.rev) : (a.rev >= cur.rev || a.deleted || a.updatedAt > cur.updatedAt)
            } else {
                ok = true
            }
            guard ok else { return cur! }
            s.rev += 1
            var stored = a
            stored.rev = s.rev
            stored.updatedAt = Self.now
            stored.createdAt = cur?.createdAt ?? Self.now
            s.rows[a.id] = stored
            return stored
        }
    }

    func handle(_ req: Stub.Seen) -> Stub.Outcome {
        guard up else { return .fail(URLError(.notConnectedToInternet)) }
        if req.method == "PUT" {
            if refuse { return .respond(.json(#"{"error":"Слишком длинная заметка"}"#, status: 400)) }
            let a = try! APIClient.decoder.decode(Annotation.self, from: req.body ?? Data())
            let stored = apply(a)
            return .respond(.data(try! APIClient.encoder.encode(stored), headers: ["Content-Type": "application/json"]))
        }
        let body = try! APIClient.encoder.encode(["annotations": rows])
        return .respond(.data(body, headers: ["Content-Type": "application/json"]))
    }
}

@Suite struct AnnotationSyncTests {
    private func tempFile() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "vault-annotations-\(UUID().uuidString)/annotations.json")
    }

    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func setup() -> (FakeAnnotationServer, StubClient) {
        let server = FakeAnnotationServer()
        return (server, StubClient { server.handle($0) })
    }

    @Test func mergeByRevisionAndTombstones() {
        var a = Annotation(kind: .highlight, locator: "epubcfi(/6/4!/4,/1:0,/1:5)", fraction: 0.2, excerpt: "Слово", createdAt: t0)
        a.rev = 3
        var pink = a.edited(color: .pink, at: t0)
        pink.rev = 5
        var gone = a.tombstone(at: t0)
        gone.rev = 5
        #expect(Annotation.merge([pink], [a]) == [pink])
        #expect(Annotation.merge([pink], [gone]) == [gone])
        #expect(Annotation.merge([gone], [pink]) == [gone]) // the same revision deleted stays deleted
        #expect(Annotation.live(Annotation.merge([gone])).isEmpty)
        // an unsent edit made on the revision before the server's delete does not show
        #expect(Annotation.overlay([gone], [a.edited(note: "x", at: t0)]).first?.deleted == true)
        let b = Annotation(kind: .bookmark, locator: "page:3", fraction: 2, excerpt: String(repeating: "я", count: 1200),
                           note: String(repeating: "n", count: 10_500), color: .green, createdAt: t0)
        #expect(b.color == "" && b.fraction == 1 && b.excerpt.count == Annotation.excerptMax && b.note.count == Annotation.noteMax && b.rev == 0)
        #expect(Annotation.milliseconds("ms:61000") == 61000)
        #expect(Annotation.milliseconds("page:2") == nil)
    }

    @Test func wireFormat() throws {
        let json = #"{"id":"h1","kind":"note","locator":"epubcfi(/6/4)","fraction":0.5,"label":"Глава","excerpt":"Текст","note":"мысль","color":"blue","createdAt":"2026-10-25T19:30:00.123Z","updatedAt":"2026-10-25T19:31:00Z","rev":7,"deleted":false}"#
        let a = try APIClient.decoder.decode(Annotation.self, from: Data(json.utf8))
        #expect(a.kind == .note && a.highlightColor == .blue && a.rev == 7)
        let back = try #require(try JSONSerialization.jsonObject(with: APIClient.encoder.encode(a)) as? [String: Any])
        #expect(back["updatedAt"] as? String == "2026-10-25T19:31:00.000Z")
        #expect(back["rev"] as? Int == 7)
        // a copy saved before revisions decodes as rev 0
        let old = #"{"id":"h1","kind":"bookmark","locator":"page:1","fraction":0,"label":"","excerpt":"","note":"","color":"","createdAt":"2026-10-25T19:30:00Z","updatedAt":"2026-10-25T19:30:00Z","deleted":false}"#
        #expect(try APIClient.decoder.decode(Annotation.self, from: Data(old.utf8)).rev == 0)
    }

    @Test func offlineChangesAreKeptAndSentLaterAndTheStoredRowIsAdopted() async throws {
        let (server, h) = setup()
        server.up = false
        let file = tempFile()
        let s = AnnotationSync(file: file)
        // this device's clock is years ahead: it orders nothing
        let mark = Annotation(kind: .bookmark, locator: "epubcfi(/6/8!/4/2/1:0)", fraction: 0.4, label: "Глава 2", createdAt: t0.addingTimeInterval(9e7))
        let offline = await s.write(mark, itemId: 9, api: h.client, offline: false)
        #expect(offline.current == mark && !offline.refused)
        // the queue survives a relaunch
        let again = AnnotationSync(file: file)
        #expect(await again.live(itemId: 9) == [mark])
        server.up = true
        let r = await again.flush(h.client)
        #expect(r.sent == 1 && r.kept == 0)
        let mine = try #require(await again.live(itemId: 9).first)
        #expect(mine.rev == 1 && mine.updatedAt == FakeAnnotationServer.now)
        #expect(h.stub.requests.last?.path == "/api/annotations/9/\(mark.id)")
    }

    @Test func aSlowClockDeleteWinsAndNothingResurrects() async throws {
        let (server, h) = setup()
        let s = AnnotationSync(file: tempFile())
        let a = Annotation(kind: .note, locator: "epubcfi(/6/4!/4,/1:0,/1:5)", fraction: 0.2, note: "мысль", createdAt: t0)
        let stored = try #require(await s.write(a, itemId: 9, api: h.client, offline: false).current)
        #expect(stored.rev == 1)
        // another device (a clock ahead) edits it; this one (a clock decades behind) deletes its copy
        server.apply(stored.edited(note: "там", at: t0.addingTimeInterval(9e7)))
        let gone = await s.write(stored.tombstone(at: Date(timeIntervalSince1970: 0)), itemId: 9, api: h.client, offline: false)
        #expect(gone.current?.deleted == true && gone.current?.rev == 3)
        // an edit made offline on the revision before the delete, sent later
        let late = await s.write(stored.edited(note: "старое", at: t0.addingTimeInterval(9e8)), itemId: 9, api: h.client, offline: false)
        #expect(late.current?.deleted == true)
        #expect(await s.live(itemId: 9).isEmpty)
        #expect(await s.refresh(h.client, itemId: 9) == [])
    }

    @Test func aRefusedChangeIsKeptAndMarkedFailed() async throws {
        let (server, h) = setup()
        server.refuse = true
        let s = AnnotationSync(file: tempFile())
        let a = Annotation(kind: .bookmark, locator: "page:2", fraction: 0.1, createdAt: t0)
        let w = await s.write(a, itemId: 9, api: h.client, offline: false)
        #expect(w.refused)
        #expect(await s.failed(itemId: 9) == [a.id])
        #expect(await s.live(itemId: 9).map(\.id) == [a.id])
        server.refuse = false
        let r = await s.flush(h.client)
        #expect(r.sent == 0) // not sent again
        #expect(server.rows.isEmpty)
        // a new change of it goes again
        _ = await s.write(a.edited(note: "ещё", at: t0), itemId: 9, api: h.client, offline: false)
        #expect(await s.failed(itemId: 9).isEmpty && server.rows.count == 1)
    }

    @Test func theQueueKeepsOnePerAnnotationAndEveryDelete() async throws {
        let s = AnnotationSync(file: tempFile())
        let first = Annotation(kind: .bookmark, locator: "page:1", fraction: 0, createdAt: t0)
        await s.record(first, itemId: 9)
        await s.record(first.tombstone(at: t0), itemId: 9)
        for i in 0..<(AnnotationSync.maxPending + 2) {
            await s.record(Annotation(kind: .bookmark, locator: "page:\(i + 2)", fraction: 0, createdAt: t0), itemId: 9)
        }
        let pending = await s.pending()
        #expect(pending.count == AnnotationSync.maxPending)
        #expect(pending.contains { $0.annotation.id == first.id && $0.annotation.deleted })
        #expect(await s.lost == 3)
    }

    /// A file that does not decode (a newer build's, damage) is kept aside,
    /// never overwritten by the next write.
    @Test func anUnreadableFileIsMovedAside() async throws {
        let file = tempFile()
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: file)
        let s = AnnotationSync(file: file)
        #expect(await s.pending().isEmpty)
        let aside = file.appendingPathExtension("bad")
        #expect(try Data(contentsOf: aside) == Data("not json".utf8))
        await s.record(Annotation(kind: .bookmark, locator: "page:1", fraction: 0, createdAt: t0), itemId: 9)
        #expect(try Data(contentsOf: aside) == Data("not json".utf8))
        #expect(await AnnotationSync(file: file).pending().count == 1)
    }

    /// A file that is there but cannot be read for now (protected data before
    /// the first unlock, no file descriptor left) is not set aside: it stays,
    /// a change made meanwhile is not written over it, and when it can be
    /// read its unsent changes are back with the new one.
    @Test func aFileThatCannotBeReadStaysAndComesBack() async throws {
        for error in FlakyReader.passing {
            let file = tempFile()
            let old = Annotation(kind: .bookmark, locator: "page:1", fraction: 0, createdAt: t0)
            await AnnotationSync(file: file).record(old, itemId: 9)
            let bytes = try Data(contentsOf: file)
            let reader = FlakyReader(error)
            let s = AnnotationSync(file: file, read: reader.read)
            #expect(await s.pending().isEmpty)
            let new = Annotation(kind: .bookmark, locator: "page:2", fraction: 0.1, createdAt: t0)
            await s.record(new, itemId: 9)
            #expect(await s.pending().map(\.annotation.id) == [new.id])
            #expect(try Data(contentsOf: file) == bytes)
            #expect(!FileManager.default.fileExists(atPath: file.appendingPathExtension("bad").path(percentEncoded: false)))
            reader.heal()
            #expect(await s.pending().map(\.annotation.id) == [old.id, new.id])
            #expect(await s.live(itemId: 9).count == 2)
            // the next write holds both
            await s.record(Annotation(kind: .bookmark, locator: "page:3", fraction: 0.2, createdAt: t0), itemId: 9)
            #expect(await AnnotationSync(file: file).pending().count == 3)
        }
        // no file at all is not an unreadable one: nothing is set aside
        let fresh = tempFile()
        #expect(await AnnotationSync(file: fresh).pending().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: fresh.appendingPathExtension("bad").path(percentEncoded: false)))
    }

    /// A change written while a flush is on the wire goes in the same flush.
    @Test func aChangeWrittenDuringAFlushIsSentByIt() async throws {
        let server = FakeAnnotationServer()
        let gate = DispatchSemaphore(value: 0)
        let first = Mutex(true)
        let h = StubClient { req in
            if first.withLock({ let was = $0; $0 = false; return was }) { gate.wait() }
            return server.handle(req)
        }
        let s = AnnotationSync(file: tempFile())
        let a = Annotation(kind: .bookmark, locator: "page:1", fraction: 0, createdAt: t0)
        let b = Annotation(kind: .bookmark, locator: "page:2", fraction: 0, createdAt: t0)
        async let one = s.write(a, itemId: 9, api: h.client, offline: false)
        let deadline = Date().addingTimeInterval(15)
        while h.stub.requests.isEmpty, Date() < deadline { try await Task.sleep(for: .milliseconds(5)) }
        async let two = s.write(b, itemId: 9, api: h.client, offline: false)
        while await s.pending().count < 2, Date() < deadline { try await Task.sleep(for: .milliseconds(5)) }
        gate.signal()
        let written = await [one, two]
        #expect(written.allSatisfy { !$0.refused && $0.current?.rev ?? 0 > 0 })
        #expect(await s.pending().isEmpty)
        #expect(Set(server.rows.map(\.id)) == [a.id, b.id])
    }

    @Test func localBookmarksMoveOnce() async throws {
        let d = UserDefaults(suiteName: UUID().uuidString)!
        // as older versions of the app stored them
        let created = t0.timeIntervalSinceReferenceDate
        let stored = Data(#"""
        [{"locator":"epubcfi(/6/4!/4/2/1:0)","label":"Глава вторая","fraction":0.25,"created":\#(created)},
         {"locator":"page:7","label":"Страница 7","fraction":0.5,"created":\#(created)}]
        """#.utf8)
        d.set(stored, forKey: ReaderBookmarks.key(scope: "srv.1", bookId: 5))
        d.set(stored, forKey: ReaderBookmarks.key(scope: "srv.2", bookId: 5)) // another profile's: stays
        let s = AnnotationSync(file: tempFile())
        #expect(await s.adoptLocalBookmarks(scope: "srv.1", defaults: d) == 2)
        let live = await s.live(itemId: 5)
        #expect(live.map(\.locator) == ["epubcfi(/6/4!/4/2/1:0)", "page:7"])
        #expect(live.allSatisfy { $0.kind == .bookmark && $0.createdAt == t0 })
        #expect(await s.pending().count == 2)
        #expect(d.data(forKey: ReaderBookmarks.key(scope: "srv.1", bookId: 5)) == nil)
        #expect(d.data(forKey: ReaderBookmarks.key(scope: "srv.2", bookId: 5)) != nil)
        #expect(await s.adoptLocalBookmarks(scope: "srv.1", defaults: d) == 0)
    }
}
