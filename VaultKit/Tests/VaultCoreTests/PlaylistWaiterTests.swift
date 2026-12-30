import Foundation
import Testing
@testable import VaultCore

@Suite struct PlaylistWaiterTests {
    private func playlist(_ handler: @escaping @Sendable (Stub.Seen) -> Stub.Outcome) -> (URL, Stub) {
        let host = Stub.host()
        let stub = Stub(handler)
        Stub.register(stub, host: host)
        return (URL(string: "http://\(host):8420/api/hls/abc/index.m3u8?mk=v1.key")!, stub)
    }

    @Test func playlistWaiterRetries503() async throws {
        let n = Counter()
        let (url, stub) = playlist { _ in
            n.next() <= 2 ? .respond(.data(Data(), status: 503, headers: ["Retry-After": "0"]))
                : .respond(.data(Data("#EXTM3U\n".utf8), headers: ["Content-Type": "application/vnd.apple.mpegurl"]))
        }
        try await PlaylistWaiter.wait(url: url, using: Stub.session(), timeout: 30)
        #expect(stub.requests.count == 3)
        #expect(stub.requests.allSatisfy { $0.method == "GET" && $0.url.query()?.contains("mk=v1.key") == true })
    }

    @Test func playlistWaiterGivesUp() async throws {
        let (url, stub) = playlist { _ in .respond(.data(Data(), status: 503, headers: ["Retry-After": "0"])) }
        let started = Date()
        await #expect(throws: APIError.server(status: 503, message: nil)) {
            try await PlaylistWaiter.wait(url: url, using: Stub.session(), timeout: 1)
        }
        #expect(Date().timeIntervalSince(started) < 5)
        #expect(stub.requests.count >= 2)
    }

    @Test func playlistWaiterNotFound() async throws {
        let (gone, _) = playlist { _ in .respond(.data(Data(), status: 410)) }
        await #expect(throws: APIError.notFound(nil)) {
            try await PlaylistWaiter.wait(url: gone, using: Stub.session(), timeout: 5)
        }
        let (missing, _) = playlist { _ in .respond(.json(#"{"error":"Не найдено"}"#, status: 404)) }
        await #expect(throws: APIError.notFound(nil)) {
            try await PlaylistWaiter.wait(url: missing, using: Stub.session(), timeout: 5)
        }
    }

    @Test func playlistWaiterLongRetryAfterStopsAtDeadline() async throws {
        let (url, stub) = playlist { _ in .respond(.data(Data(), status: 503, headers: ["Retry-After": "10"])) }
        let started = Date()
        await #expect(throws: APIError.server(status: 503, message: nil)) {
            try await PlaylistWaiter.wait(url: url, using: Stub.session(), timeout: 1)
        }
        #expect(Date().timeIntervalSince(started) < 3)
        #expect(stub.requests.count >= 1)
    }
}
