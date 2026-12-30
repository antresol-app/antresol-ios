import Foundation
import Testing
@testable import VaultCore

@Suite struct DeviceCopyPreparerTests {
    private func status(_ state: String, _ progress: Double, size: Int64 = 0) -> String {
        #"{"id":"f1a6b247d0182bd1","state":"\#(state)","progress":\#(progress),"size":\#(size),"fileId":3,"quality":{"selected":"480","applied":"480","remote":false}}"#
    }

    @Test func decodeDeviceCopyFixtures() throws {
        let queued = try APIClient.decoder.decode(CopyStatus.self, from: try fixture("device-copy-request"))
        #expect(queued.state == .queued)
        #expect(queued.quality?.applied == "480")
        let ready = try APIClient.decoder.decode(CopyStatus.self, from: try fixture("device-copy-ready"))
        #expect(ready.state == .ready)
        #expect(ready.size == 315_893)
        #expect(ready.id == queued.id)
        #expect(ready.fileId == 3)
    }

    @Test func copyPreparerPollsUntilReady() async throws {
        let polls = Counter()
        let queued = status("queued", 0)
        let running = status("running", 0.5)
        let ready = status("ready", 1, size: 315_893)
        let h = StubClient { req in
            switch (req.method, req.path) {
            case ("POST", "/api/device-copies"): return .respond(.json(queued, status: 202))
            case ("GET", "/api/device-copies/f1a6b247d0182bd1"):
                return .respond(.json(polls.next() == 1 ? running : ready))
            default: return .respond(.json("{}", status: 404))
            }
        }
        let preparer = DeviceCopyPreparer(api: h.client, interval: .milliseconds(10))
        var seen: [CopyStatus] = []
        for try await s in preparer.prepare(fileId: 3, quality: "480", audioIndex: nil) { seen.append(s) }
        #expect(seen.map(\.state) == [.queued, .running, .ready])
        #expect(seen[1].progress == 0.5)
        #expect(seen.last?.size == 315_893)
        let post = try #require(h.stub.requests.first)
        #expect(post.header("Content-Type") == "application/json")
        #expect(post.header("Authorization") == "Bearer tok")
        let postBody = try #require(post.body)
        let json = try #require(try JSONSerialization.jsonObject(with: postBody) as? [String: Any])
        #expect(json["fileId"] as? Int == 3)
        #expect(json["quality"] as? String == "480")
        #expect(json["audioIndex"] == nil)
        // the app plays HEVC: a re-encoded copy may be HEVC
        let caps = try #require(json["caps"] as? [String: Any])
        #expect((caps["videoCodecs"] as? [String])?.contains("hevc") == true)
        #expect(caps["hevcNeedsHvc1"] as? Bool == true)
    }

    /// The copy was ready while the app was in the background and nothing fetched it
    /// until he came back. The polls no longer wait for the foreground: they run whenever iOS
    /// lets the process run.
    @Test func copyPreparerPollsInTheBackground() async throws {
        let h = StubClient { req in
            req.method == "POST" ? .respond(.json(#"{"id":"f1a6b247d0182bd1","state":"queued","progress":0,"size":0,"fileId":3}"#, status: 202))
                : .respond(.json(#"{"id":"f1a6b247d0182bd1","state":"ready","progress":1,"size":9,"fileId":3}"#))
        }
        let preparer = DeviceCopyPreparer(api: h.client, interval: .milliseconds(10))
        var states: [CopyStatus.State] = []
        for try await s in preparer.prepare(fileId: 3, quality: "auto", audioIndex: nil) { states.append(s.state) }
        #expect(states == [.queued, .ready])
    }

    @Test func copyPreparerBacksOffWhileTheServerIsUnreachable() async throws {
        let s = Duration.seconds(5), m = Duration.seconds(60)
        #expect(DeviceCopyPreparer.delay(after: 0, interval: s, max: m) == .seconds(5))
        #expect(DeviceCopyPreparer.delay(after: 1, interval: s, max: m) == .seconds(10))
        #expect(DeviceCopyPreparer.delay(after: 3, interval: s, max: m) == .seconds(40))
        #expect(DeviceCopyPreparer.delay(after: 4, interval: s, max: m) == .seconds(60))
        #expect(DeviceCopyPreparer.delay(after: 50, interval: s, max: m) == .seconds(60))
    }

    @Test func copyPreparerKeepsPollingThroughAnOutage() async throws {
        let polls = Counter()
        let h = StubClient { req in
            if req.method == "POST" { return .respond(.json(#"{"id":"f1a6b247d0182bd1","state":"queued","progress":0,"size":0,"fileId":3}"#, status: 202)) }
            return polls.next() <= 3 ? .respond(.json(#"{"error":"down"}"#, status: 502))
                : .respond(.json(#"{"id":"f1a6b247d0182bd1","state":"ready","progress":1,"size":9,"fileId":3}"#))
        }
        let preparer = DeviceCopyPreparer(api: h.client, interval: .milliseconds(5), maxInterval: .milliseconds(20))
        var states: [CopyStatus.State] = []
        for try await s in preparer.prepare(fileId: 3, quality: "auto", audioIndex: nil) { states.append(s.state) }
        #expect(states == [.queued, .ready])
        #expect(polls.count == 4)
    }

    /// The copy was dropped (404) and the POST that asks for it again cannot reach the server:
    /// the poll waits and tries again instead of failing the save.
    @Test func copyPreparerRepostThroughAnOutage() async throws {
        let posts = Counter()
        let h = StubClient { req in
            guard req.method == "POST" else { return .respond(.json(#"{"error":"gone"}"#, status: 404)) }
            switch posts.next() {
            case 1: return .respond(.json(#"{"id":"f1a6b247d0182bd1","state":"queued","progress":0,"size":0,"fileId":3}"#, status: 202))
            case 2: return .respond(.json(#"{"error":"down"}"#, status: 502))
            default: return .respond(.json(#"{"id":"f1a6b247d0182bd1","state":"ready","progress":1,"size":9,"fileId":3}"#))
            }
        }
        let preparer = DeviceCopyPreparer(api: h.client, interval: .milliseconds(5), maxInterval: .milliseconds(20))
        var states: [CopyStatus.State] = []
        for try await s in preparer.prepare(fileId: 3, quality: "auto", audioIndex: nil) { states.append(s.state) }
        #expect(states == [.queued, .ready])
        #expect(posts.count == 3)
    }

    @Test func copyPreparer507() async throws {
        let h = StubClient { _ in .respond(.json(#"{"error":"На сервере не хватает места для копии"}"#, status: 507)) }
        await #expect(throws: DownloadFailure.serverNoSpace) {
            for try await _ in DeviceCopyPreparer(api: h.client, interval: .milliseconds(10)).prepare(fileId: 3, quality: "480", audioIndex: nil) {}
        }
    }

    @Test func copyPreparer429() async throws {
        let h = StubClient { _ in .respond(.json(#"{"error":"Слишком много копий в очереди. Дождитесь готовых."}"#, status: 429)) }
        await #expect(throws: DownloadFailure.tooMany) {
            for try await _ in DeviceCopyPreparer(api: h.client, interval: .milliseconds(10)).prepare(fileId: 3, quality: "480", audioIndex: nil) {}
        }
    }

    @Test func copyPreparerFailedCopy() async throws {
        let h = StubClient { req in
            req.method == "POST" ? .respond(.json(#"{"id":"f1a6b247d0182bd1","state":"queued","progress":0,"size":0,"fileId":3}"#, status: 202))
                : .respond(.json(#"{"id":"f1a6b247d0182bd1","state":"failed","progress":0,"size":0,"fileId":3,"error":"Не удалось подготовить копию"}"#))
        }
        await #expect(throws: DownloadFailure.other) {
            for try await _ in DeviceCopyPreparer(api: h.client, interval: .milliseconds(10)).prepare(fileId: 3, quality: "480", audioIndex: 1) {}
        }
        let body = try #require(h.stub.requests.first?.body)
        let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(json["audioIndex"] as? Int == 1)
    }
}
