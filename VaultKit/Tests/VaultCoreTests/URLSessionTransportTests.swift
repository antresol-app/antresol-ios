import Foundation
import Testing
@testable import VaultCore

@Suite struct URLSessionTransportTests {
    private func transport(root: URL) -> URLSessionTransport {
        // a *default* configuration (background sessions do not run custom protocols)
        let config = URLSessionConfiguration.default
        config.protocolClasses = [StubURLProtocol.self]
        return URLSessionTransport(configuration: config, incomingRoot: root)
    }

    private let transfer = TransferID(account: "srv/1", key: DownloadKey(kind: .album, id: 9), asset: 2, path: "track-10")

    @Test func taskDescriptionRoundTrip() throws {
        let text = transfer.description
        let json = try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        #expect(json["a"] as? String == "srv/1")
        #expect(json["k"] as? String == "album:9")
        #expect(json["i"] as? Int == 2)
        #expect(json["p"] as? String == "track-10")
        #expect(TransferID(description: text) == transfer)
        #expect(TransferID(description: "not json") == nil)
        #expect(TransferID(description: #"{"a":"x","k":"film:1","i":0,"p":"y"}"#) == nil)
    }

    @Test func transportMovesBeforeReturn() async throws {
        let root = OfflineFixtures.root()
        let t = transport(root: root)
        defer { t.invalidate() }
        let task = t.session.downloadTask(with: URL(string: "http://\(Stub.host())/api/x")!)
        task.taskDescription = transfer.description
        let temp = FileManager.default.temporaryDirectory.appending(path: "cfnetwork-\(UUID().uuidString).tmp")
        try Data("payload".utf8).write(to: temp)

        t.urlSession(t.session, downloadTask: task, didFinishDownloadingTo: temp)

        // the delegate method has returned: the system may delete `temp` now, the bytes are already ours
        #expect(!FileManager.default.fileExists(atPath: temp.path(percentEncoded: false)))
        let incoming = root.appending(path: "srv/1/.incoming")
        let all = try FileManager.default.contentsOfDirectory(atPath: incoming.path(percentEncoded: false))
        let names = all.filter { !$0.hasSuffix(".json") }
        #expect(names.count == 1)
        #expect(names.first?.hasPrefix("\(task.taskIdentifier)-") == true)
        // the sidecar says what the event says, for a launch that never handles the event
        let sidecarData = try Data(contentsOf: incoming.appending(path: (names.first ?? "") + ".json"))
        let sidecar = try JSONDecoder().decode(IncomingSidecar.self, from: sidecarData)
        #expect(sidecar.description == transfer.description)
        var iterator = t.events.makeAsyncIterator()
        guard case let .finished(id, description, _, _, _, movedTo) = await iterator.next() else {
            Issue.record("no .finished event")
            return
        }
        #expect(id == task.taskIdentifier)
        #expect(description == transfer.description)
        #expect(try Data(contentsOf: movedTo) == Data("payload".utf8))
    }

    /// The delegate's progress callback comes many times a second: reports are
    /// coalesced per task, and the end of the transfer is never dropped.
    @Test func progressIsCoalescedPerTask() async throws {
        let root = OfflineFixtures.root()
        let config = URLSessionConfiguration.default
        config.protocolClasses = [StubURLProtocol.self]
        let t = URLSessionTransport(configuration: config, incomingRoot: root, progressInterval: .seconds(60))
        defer { t.invalidate() }
        let url = URL(string: "http://\(Stub.host())/api/x")!
        let a = t.session.downloadTask(with: url), b = t.session.downloadTask(with: url)
        for written in 1...50 as ClosedRange<Int64> {
            t.urlSession(t.session, downloadTask: a, didWriteData: 1, totalBytesWritten: written, totalBytesExpectedToWrite: 100)
        }
        t.urlSession(t.session, downloadTask: b, didWriteData: 1, totalBytesWritten: 7, totalBytesExpectedToWrite: 100)
        // a failure ends the stream's input for this test: what came is what stays
        t.urlSession(t.session, task: a, didCompleteWithError: URLError(.cancelled))
        var progress: [(Int, Int64)] = []
        for await event in t.events {
            switch event {
            case let .progress(id, written, _): progress.append((id, written))
            case .failed: t.invalidate()
            default: break
            }
        }
        // one report per task (the first), none of the 49 after it
        #expect(progress.map(\.0) == [a.taskIdentifier, b.taskIdentifier])
        #expect(progress.map(\.1) == [1, 7])
    }

    /// core-offline-3: a sidecar that cannot be written (a full disk) fails
    /// the transfer, so it is retried, instead of moving in a file that the
    /// launch sweep then deletes as garbage.
    @Test func sidecarWriteFailureFailsTransfer() async throws {
        let root = OfflineFixtures.root()
        let t = transport(root: root)
        defer { t.invalidate() }
        t.setSidecarWriter { _, _ in throw CocoaError(.fileWriteOutOfSpace) }
        let task = t.session.downloadTask(with: URL(string: "http://\(Stub.host())/api/x")!)
        task.taskDescription = transfer.description
        let temp = FileManager.default.temporaryDirectory.appending(path: "cfnetwork-\(UUID().uuidString).tmp")
        try Data("payload".utf8).write(to: temp)
        defer { try? FileManager.default.removeItem(at: temp) }

        t.urlSession(t.session, downloadTask: task, didFinishDownloadingTo: temp)

        let incoming = root.appending(path: "srv/1/.incoming")
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: incoming.path(percentEncoded: false))) ?? []).filter { !$0.hasSuffix(".json") }
        #expect(names.isEmpty, "no file without its sidecar in .incoming")
        var iterator = t.events.makeAsyncIterator()
        let event = await iterator.next()
        guard case let .failed(id, description, _, _, forceQuit) = event else {
            Issue.record("expected .failed, got \(String(describing: event))")
            return
        }
        #expect(id == task.taskIdentifier)
        #expect(description == transfer.description)
        #expect(!forceQuit)
    }

    @Test func transportDownloadsAndReportsHeaders() async throws {
        let root = OfflineFixtures.root()
        let host = Stub.host()
        let stub = Stub { _ in .respond(.data(Data(repeating: 7, count: 2048), headers: ["Content-Type": "audio/aac", "Retry-After": "3"])) }
        Stub.register(stub, host: host)
        let t = transport(root: root)
        defer { t.invalidate() }
        var req = URLRequest(url: URL(string: "http://\(host)/api/tracks/10/stream")!)
        req.setValue("Bearer tok", forHTTPHeaderField: "Authorization")
        let id = t.start(req, description: transfer.description, resumeData: nil, allowsCellular: false, notBefore: nil)
        var finished: (Int, String?, TimeInterval?, URL)?
        for await event in t.events {
            if case let .finished(taskID, _, status, type, retry, movedTo) = event {
                #expect(taskID == id)
                finished = (status, type, retry, movedTo)
                break
            }
            if case .failed = event { Issue.record("failed: \(event)"); break }
        }
        let f = try #require(finished)
        #expect(f.0 == 200)
        #expect(f.1 == "audio/aac")
        #expect(f.2 == 3)
        #expect(try Data(contentsOf: f.3).count == 2048)
        #expect(stub.requests.first?.header("Authorization") == "Bearer tok")
    }

    /// A download stopped at one address goes on at another, and at a third, from the bytes it had, with the
    /// token and the network rule of now: the system's own resume data would ask the first address again.
    @Test func resumesAtAnotherAddress() async throws {
        // every 64 KB differ, so a part put in the wrong place shows
        let body = (0..<48).reduce(into: Data()) { $0.append(Data(repeating: UInt8($1), count: 1 << 16)) }
        // the first two go silent on the way, so their transfers are alive until they are stopped
        let servers = [try await RangeServer(body: body, stopsAfter: 1 << 20), try await RangeServer(body: body, stopsAfter: 2 << 20),
                       try await RangeServer(body: body)]
        defer { for server in servers { server.stop() } }
        let t = URLSessionTransport(configuration: .ephemeral, incomingRoot: OfflineFixtures.root(), progressInterval: .zero)
        defer { t.invalidate() }
        var events = t.events.makeAsyncIterator()
        var data: Data?
        for (n, server) in servers.enumerated() {
            var request = URLRequest(url: server.url.appending(path: "/api/stream/11"))
            request.setValue("Bearer \(n)", forHTTPHeaderField: "Authorization")
            let id = t.start(request, description: transfer.description, resumeData: data, allowsCellular: n == 1, notBefore: nil)
            if n < 2 {
                let task = try #require(await t.allTasks().first { $0.id == id })
                try #require(task.url == request.url && task.allowsCellular == (n == 1))
                while case let .progress(_, written, _)? = await events.next(), written < (n + 1) << 20 {}
                data = await t.cancel(id, produceResumeData: true)
                #expect(data != nil)
                // the task's end carries it too: the engine goes by that
                guard case let .failed(failed, _, code, resumeData, _)? = await events.next() else {
                    Issue.record("no .failed event")
                    return
                }
                #expect(failed == id && code == .cancelled && resumeData != nil)
            } else {
                var end = await events.next()
                while case .progress? = end { end = await events.next() }
                guard case let .finished(finished, _, status, _, _, file)? = end else {
                    Issue.record("not finished: \(String(describing: end))")
                    return
                }
                #expect(finished == id && status == 206)
                #expect(try Data(contentsOf: file) == body)
            }
            let asked = try #require(server.requests.first)
            #expect(server.requests.count == 1)
            #expect(asked["range"] == (n == 0 ? nil : "bytes=\(n << 20)-"))
            #expect(asked["if-range"] == (n == 0 ? nil : RangeServer.modified))
            #expect(asked["authorization"] == "Bearer \(n)")
        }
    }

    /// Resume data that is damaged, or that the system does not take, costs the bytes it stood for, never the download.
    @Test func unusableResumeDataStartsOver() async throws {
        let body = Data(repeating: 5, count: 4096)
        let server = try await RangeServer(body: body)
        defer { server.stop() }
        let t = URLSessionTransport(configuration: .ephemeral, incomingRoot: OfflineFixtures.root())
        defer { t.invalidate() }
        var events = t.events.makeAsyncIterator()
        let odd = try PropertyListSerialization.data(fromPropertyList: ["a": 1], format: .binary, options: 0)
        for data in [Data("junk".utf8), odd] {
            let id = t.start(URLRequest(url: server.url.appending(path: "x")), description: transfer.description, resumeData: data,
                             allowsCellular: false, notBefore: nil)
            var end = await events.next()
            while case .progress? = end { end = await events.next() }
            guard case let .finished(finished, _, status, _, _, movedTo)? = end else {
                Issue.record("not finished: \(String(describing: end))")
                return
            }
            #expect(finished == id && status == 200)
            #expect(try Data(contentsOf: movedTo) == body)
        }
        #expect(server.requests.allSatisfy { $0["range"] == nil })
    }

    /// Data that asks what is wanted already is used as the system made it.
    @Test func resumeDataIsRewrittenOnlyForAnotherRequest() async throws {
        let server = try await RangeServer(body: Data(count: 2 << 20), stopsAfter: 1 << 20)
        defer { server.stop() }
        let t = URLSessionTransport(configuration: .ephemeral, incomingRoot: OfflineFixtures.root(), progressInterval: .zero)
        defer { t.invalidate() }
        var events = t.events.makeAsyncIterator()
        var request = URLRequest(url: server.url.appending(path: "x"))
        request.setValue("Bearer one", forHTTPHeaderField: "Authorization")
        let id = t.start(request, description: transfer.description, resumeData: nil, allowsCellular: false, notBefore: nil)
        while case let .progress(_, written, _)? = await events.next(), written < 1 << 20 {}
        let data = try #require(await t.cancel(id, produceResumeData: true))
        request.allowsCellularAccess = false
        #expect(ResumeData.retargeted(data, to: request) == data)
        request.allowsCellularAccess = true
        let cellular = try #require(ResumeData.retargeted(data, to: request))
        #expect(cellular != data)
        #expect(ResumeData.retargeted(cellular, to: request) == cellular)
        #expect(ResumeData.retargeted(Data("junk".utf8), to: request) == nil)
    }

    /// A retry's wait is the task's `earliestBeginDate` (the session's clock, which runs while the app is suspended).
    @Test func transportSetsTheRetryWaitOnTheTask() async throws {
        let root = OfflineFixtures.root()
        let t = transport(root: root)
        defer { t.invalidate() }
        let at = Date().addingTimeInterval(600)
        let id = t.start(URLRequest(url: URL(string: "http://\(Stub.host())/x")!), description: transfer.description, resumeData: nil,
                         allowsCellular: false, notBefore: at)
        let task = try #require(await t.session.allTasks.first { $0.taskIdentifier == id })
        #expect(task.earliestBeginDate == at)
        task.cancel()
    }

    /// Downloads go through a background session: they continue with the
    /// screen locked or the app suspended, and iOS relaunches the app for them.
    @Test func appConfigurationIsBackground() {
        let c = URLSessionTransport.backgroundConfiguration()
        #expect(c.identifier == AppIdentifiers.downloadsSession)
        #expect(c.sessionSendsLaunchEvents)
        #expect(!c.isDiscretionary)
    }
}
