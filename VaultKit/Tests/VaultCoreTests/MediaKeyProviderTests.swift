import Foundation
import Testing
@testable import VaultCore

@Suite struct MediaKeyProviderTests {
    /// A server that issues key N expiring `lifetime` after the server's now.
    private func keyServer(lifetime: TimeInterval, serverNow: @escaping @Sendable () -> Date = { Date() }) -> StubClient {
        let n = Counter()
        return StubClient { req in
            guard req.method == "POST", req.path == "/api/auth/media-key" else { return .respond(.json("{}", status: 404)) }
            let exp = RFC3339.string(from: serverNow().addingTimeInterval(lifetime))
            return .respond(.json(#"{"key":"v1.1.1.\#(n.next()).mac","expiresAt":"\#(exp)"}"#))
        }
    }

    @Test func mediaKeyRefresh() async throws {
        let short = keyServer(lifetime: 30 * 60)
        let p1 = MediaKeyProvider(api: short.client)
        let a = try await p1.key()
        let b = try await p1.key()
        #expect(a != b)
        #expect(short.stub.requests.count == 2)
        #expect(short.stub.requests.allSatisfy { $0.header("Authorization") == "Bearer tok" })

        let long = keyServer(lifetime: 5 * 3600)
        let p2 = MediaKeyProvider(api: long.client)
        let c = try await p2.key()
        let d = try await p2.key()
        #expect(c == d)
        #expect(long.stub.requests.count == 1)
    }

    /// `expiresAt` is server time: the "less than 1 h left" check compares
    /// it with the server's now (ServerClock), never the raw device clock.
    @Test func mediaKeyExpiryUsesServerClock() async throws {
        // skew = server - device; lifetime = what the server grants
        func requests(skew: TimeInterval, lifetime: TimeInterval) async throws -> Int {
            let defaults = UserDefaults(suiteName: UUID().uuidString)!
            let clock = ServerClock(defaults: defaults, serverId: "s")
            await clock.update(serverDate: Date().addingTimeInterval(skew), at: Date())
            let n = Counter()
            let h = StubClient(clock: clock) { _ in
                let exp = RFC3339.string(from: Date().addingTimeInterval(skew + lifetime))
                return .respond(.json(#"{"key":"k\#(n.next())","expiresAt":"\#(exp)"}"#))
            }
            let p = MediaKeyProvider(api: h.client)
            _ = try await p.key()
            _ = try await p.key()
            return h.stub.requests.count
        }
        // device 3 h ahead, 2 h left: the raw device clock would see -1 h
        #expect(try await requests(skew: -3 * 3600, lifetime: 2 * 3600) == 1)
        // device 3 h behind, 30 min left: the raw device clock would see 3.5 h
        #expect(try await requests(skew: 3 * 3600, lifetime: 30 * 60) == 2)
    }

    @Test func mediaKeyConcurrentCallsShareOneRequest() async throws {
        let h = keyServer(lifetime: 5 * 3600)
        let p = MediaKeyProvider(api: h.client)
        async let a = p.key()
        async let b = p.key()
        async let c = p.key()
        let keys = try await [a, b, c]
        #expect(Set(keys).count == 1)
        #expect(h.stub.requests.count == 1)
    }

    @Test func keyedURLUsesMk() async throws {
        let h = keyServer(lifetime: 5 * 3600)
        let p = MediaKeyProvider(api: h.client)
        let plain = URL(string: "http://h.test:8420/api/hls/abc/index.m3u8")!
        let keyed = try await p.keyed(plain)
        let items = URLComponents(url: keyed, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(items == [URLQueryItem(name: "mk", value: "v1.1.1.1.mac")])
        #expect(keyed.path(percentEncoded: false) == "/api/hls/abc/index.m3u8")

        let withQuery = URL(string: "http://h.test:8420/api/tracks/5/stream?format=aac&mk=old")!
        let k2 = try await p.keyed(withQuery)
        let q2 = URLComponents(url: k2, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(q2 == [URLQueryItem(name: "format", value: "aac"), URLQueryItem(name: "mk", value: "v1.1.1.1.mac")])
    }

    @Test func mediaKeyErrorsPropagate() async throws {
        let h = StubClient { _ in .respond(.json(#"{"error":"Только для приложения Vault"}"#, status: 403)) }
        let p = MediaKeyProvider(api: h.client)
        await #expect(throws: APIError.forbidden("Только для приложения Vault", remotePasswordless: false)) {
            _ = try await p.key()
        }
    }
}
