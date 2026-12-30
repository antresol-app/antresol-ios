import Foundation
import Synchronization
import Testing
@testable import VaultCore

@Suite struct HLSSessionTests {
    @Test func hlsAbsoluteTime() {
        let s = HLSSession(startSec: 600)
        #expect(s.absolute(12.5) == 612.5)
        #expect(s.segmentSec == 6)
    }

    @Test func seekNeedsRestart() {
        let s = HLSSession(startSec: 600)
        #expect(s.needsRestart(target: 590, segmentsReady: 10))
        #expect(!s.needsRestart(target: 599.5, segmentsReady: 10))
        #expect(!s.needsRestart(target: 650, segmentsReady: 10))
        #expect(!s.needsRestart(target: 690, segmentsReady: 10))
        #expect(s.needsRestart(target: 691, segmentsReady: 10))
    }

    @Test func reloadAfterLongPause() {
        let s = HLSSession(startSec: 0)
        #expect(!s.needsReloadAfterPause(pausedFor: 99))
        #expect(!s.needsReloadAfterPause(pausedFor: 100))
        #expect(s.needsReloadAfterPause(pausedFor: 101))
    }

    @Test func hlsEndpoints() async throws {
        let h = StubClient { req in
            switch (req.method, req.path) {
            case ("PUT", "/api/hls/abc"): .respond(.json(#"{"segments":7,"running":true,"paused":false}"#))
            case ("DELETE", "/api/hls/abc"): .respond(.data(Data(), status: 204))
            case ("POST", "/api/play/42"): .respond(.data((try? fixture("play-hls")) ?? Data()))
            default: .respond(.json("{}", status: 404))
            }
        }
        let status = try await h.client.touchHLS("abc")
        #expect(status == HLSStatus(segments: 7, running: true, paused: false))
        try await h.client.stopHLS("abc")
        let resp = try await h.client.play(fileId: 42, PlayRequest(caps: PlayCaps.apple(av1: false), startSec: 30, replaceSession: "old"))
        #expect(resp.mode == .remux)
        let reqs = h.stub.requests
        #expect(reqs.count == 3)
        #expect(reqs[0].header("Content-Type") == nil)
        #expect(reqs[1].method == "DELETE")
        #expect(reqs[2].header("Content-Type") == "application/json")
        let body = try #require(reqs[2].body)
        let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(json["replaceSession"] as? String == "old")
        for r in reqs { #expect(r.header("Authorization") == "Bearer tok") }
    }
}

/// A client on a unique stub host, for the playback and sync tests.
struct StubClient {
    let client: APIClient
    let stub: Stub
    let base: URL

    init(token: String? = "tok", clock: ServerClock? = nil, _ handler: @escaping @Sendable (Stub.Seen) -> Stub.Outcome) {
        let host = Stub.host()
        base = URL(string: "http://\(host):8420")!
        stub = Stub(handler)
        Stub.register(stub, host: host)
        let resolver = AddressResolver(addresses: [base], probe: { _ in nil })
        client = APIClient(resolver: resolver, token: token, session: Stub.session(), plainSession: Stub.session(), clock: clock)
    }
}

/// A test fixture with its own extension (sample.vtt).
func fixtureText(_ name: String, ext: String) throws -> String {
    guard let url = Bundle.module.url(forResource: name, withExtension: ext, subdirectory: "Fixtures") else {
        throw CocoaError(.fileNoSuchFile)
    }
    return try String(contentsOf: url, encoding: .utf8)
}

/// A counter shared with a `@Sendable` stub handler.
final class Counter: Sendable {
    private let value = Mutex(0)
    func next() -> Int { value.withLock { $0 += 1; return $0 } }
    var count: Int { value.withLock { $0 } }
}

