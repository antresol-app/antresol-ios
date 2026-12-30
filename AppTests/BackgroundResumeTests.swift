import Foundation
import Testing
import VaultCore

/// A download of the real background session stopped at one address of the
/// server and gone on with at another. What the system keeps in its resume
/// data is not documented (`ResumeData`), and a background session's differs
/// from the others', so this asks the system itself: run it with every new iOS.
@Suite struct BackgroundResumeTests {
    @Test func aBackgroundDownloadGoesOnAtAnotherAddress() async throws {
        // every 64 KB differ, so a part put in the wrong place shows
        let body = (0..<48).reduce(into: Data()) { $0.append(Data(repeating: UInt8($1), count: 1 << 16)) }
        // the first two go silent on the way, so their transfers are alive until they are stopped
        let servers = [try await RangeServer(body: body, stopsAfter: 1 << 20), try await RangeServer(body: body, stopsAfter: 2 << 20),
                       try await RangeServer(body: body)]
        defer { for server in servers { server.stop() } }
        let root = FileManager.default.temporaryDirectory.appending(path: "vault-resume-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let config = URLSessionTransport.backgroundConfiguration(identifier: AppIdentifiers.downloadsSession + ".tests." + UUID().uuidString)
        let t = URLSessionTransport(configuration: config, incomingRoot: root, progressInterval: .zero)
        defer { t.invalidate() }
        var events = t.events.makeAsyncIterator()
        let description = TransferID(account: "srv/1", key: DownloadKey(kind: .movie, id: 9), asset: 0, path: "video-1").description
        var data: Data?
        for (n, server) in servers.enumerated() {
            var request = URLRequest(url: server.url.appending(path: "x"))
            request.setValue("Bearer \(n)", forHTTPHeaderField: "Authorization")
            let id = t.start(request, description: description, resumeData: data, allowsCellular: n == 1, notBefore: nil)
            if n < 2 {
                let task = try #require(await t.allTasks().first { $0.id == id })
                try #require(task.url == request.url && task.allowsCellular == (n == 1))
                // the system may report the last bytes late: some of this server's are enough
                while case let .progress(_, written, _)? = await events.next(), written <= n << 20 {}
                _ = await t.cancel(id, produceResumeData: true)
            }
            var end = await events.next()
            while case .progress? = end { end = await events.next() }
            switch end {
            case let .failed(_, _, _, resumeData, _)? where n < 2:
                data = try #require(resumeData)
            case let .finished(_, _, status, _, _, file)? where n == 2:
                #expect(status == 206)
                #expect(try Data(contentsOf: file) == body)
            default:
                Issue.record("server \(n): \(String(describing: end))")
                return
            }
            let asked = try #require(server.requests.first)
            #expect((asked["range"] == nil) == (n == 0))
            #expect(asked["authorization"] == "Bearer \(n)")
        }
    }
}
