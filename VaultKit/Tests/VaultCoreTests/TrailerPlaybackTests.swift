import Foundation
import Synchronization
import Testing
@testable import VaultCore

/// A client on a unique stub host (Bearer "tok").
private func client(_ handler: @escaping @Sendable (Stub.Seen) -> Stub.Outcome) -> (APIClient, Stub, URL) {
    let host = Stub.host()
    let base = URL(string: "http://\(host):8420")!
    let stub = Stub(handler)
    Stub.register(stub, host: host)
    let resolver = AddressResolver(addresses: [base], probe: { _ in nil })
    return (APIClient(resolver: resolver, token: "tok", session: Stub.session(), plainSession: Stub.session()), stub, base)
}

private let playable = Trailer(name: "A", key: "k1", play: "/api/trailers/k1/play")

/// Trailers the server plays (`play`, `POST /api/trailers/{key}/play`) and
/// the embedded player of the others.
@Suite struct TrailerPlaybackTests {
    @Test func playFieldDecodes() throws {
        let json = #"""
        {"trailers":[
          {"site":"YouTube","key":"k1","name":"A","play":"/api/trailers/k1/play"},
          {"site":"YouTube","key":"k2","name":"B"},
          {"site":"YouTube","key":"k3","name":"C","play":"https://elsewhere.test/x"},
          {"site":"YouTube","key":"k4","name":"D","play":"/api/trailers/../play"},
          {"site":"YouTube","key":"k5","name":"E","play":42}
        ]}
        """#
        let list = try APIClient.decoder.decode(TrailerList.self, from: Data(json.utf8))
        #expect(list.trailers.map(\.play) == ["/api/trailers/k1/play", nil, nil, nil, nil])
        #expect(list.trailers.map(\.playsOnServer) == [true, false, false, false, false])
    }

    @Test func embedURL() throws {
        let t = Trailer(name: "A", key: "d-E_f9")
        let url = try #require(t.embedURL(origin: "https://app.test"))
        #expect(url.absoluteString == "https://www.youtube-nocookie.com/embed/d-E_f9?autoplay=1&playsinline=1&rel=0&origin=https://app.test")
        // the player's own language is the app's (its menus and errors)
        let english = try #require(t.embedURL(origin: "https://app.test", language: "en"))
        #expect(english.absoluteString == url.absoluteString + "&hl=en")
        // a key that is not a plain id, or another site: no embed
        #expect(Trailer(name: "A", key: "a/b").embedURL(origin: "https://app.test") == nil)
        #expect(Trailer(name: "A", key: "a\"><script>").embedKey == nil)
        #expect(Trailer(name: "A", site: "Vimeo", key: "1").embedKey == nil)
        #expect(Trailer(name: "A", key: "").embedKey == nil)
    }

    @Test func playableKeepsServerAndEmbeddable() {
        let list = TrailerList(trailers: [playable, Trailer(name: "B", key: "k2"),
                                          Trailer(name: "C", site: "Vimeo", key: "1"),
                                          Trailer(name: "D", site: "Vimeo", key: "2", play: "/api/trailers/2/play")])
        #expect(list.playable.map(\.key) == ["k1", "k2", "2"])
    }

    @Test func playbackDecodes() throws {
        let p = try APIClient.decoder.decode(TrailerPlayback.self, from: Data(#"{"url":"/api/trailers/k1.mp4?mk=a","durationMs":120500}"#.utf8))
        #expect(p == TrailerPlayback(url: "/api/trailers/k1.mp4?mk=a", durationMs: 120500))
        #expect(try APIClient.decoder.decode(TrailerPlayback.self, from: Data(#"{"url":"/x"}"#.utf8)).durationMs == 0)
        #expect(throws: (any Error).self) { try APIClient.decoder.decode(TrailerPlayback.self, from: Data("{}".utf8)) }
    }

    @Test func playRequestAndURL() async throws {
        let (api, stub, base) = client { _ in .respond(.json(#"{"url":"/api/trailers/k1.mp4?mk=a%2Bb","durationMs":1}"#)) }
        let p = try await api.playTrailer(playable)
        let seen = try #require(stub.requests.first)
        #expect(seen.method == "POST" && seen.path == "/api/trailers/k1/play")
        #expect(seen.header("Authorization") == "Bearer tok")
        #expect(seen.body == nil || seen.body?.isEmpty == true)
        let url = try #require(await api.trailerURL(p))
        #expect(url.absoluteString == base.absoluteString + "/api/trailers/k1.mp4?mk=a%2Bb")
        #expect(await api.trailerURL(TrailerPlayback(url: "javascript:alert(1)")) == nil)
        #expect(await api.trailerURL(TrailerPlayback(url: "https://cdn.test/t.mp4"))?.absoluteString == "https://cdn.test/t.mp4")
    }

    @Test func withoutPlayNothingIsSent() async {
        let (api, stub, _) = client { _ in .respond(.json("{}")) }
        await #expect(throws: APIError.self) { try await api.playTrailer(Trailer(name: "A", key: "k1")) }
        #expect(stub.requests.isEmpty)
    }

    @Test func busyServerIsAskedAgainAfterRetryAfter() async throws {
        let calls = Mutex(0)
        let (api, stub, _) = client { _ in
            let n = calls.withLock { $0 += 1; return $0 }
            return n < 3 ? .respond(.json(#"{"error":"busy"}"#, status: 503, headers: ["Retry-After": "4"]))
                         : .respond(.json(#"{"url":"/api/trailers/k1.mp4?mk=m"}"#))
        }
        let slept = Mutex<[TimeInterval]>([])
        let p = try await api.playTrailer(playable) { s in slept.withLock { $0.append(s) } }
        #expect(p.url == "/api/trailers/k1.mp4?mk=m")
        #expect(slept.withLock { $0 } == [4, 4])
        #expect(stub.requests.count == 3)
    }

    @Test func busyRetriesStopAfterAbout30Seconds() async throws {
        let (api, stub, _) = client { _ in .respond(.json(#"{"error":"busy"}"#, status: 503, headers: ["Retry-After": "10"])) }
        let slept = Mutex<[TimeInterval]>([])
        await #expect(throws: APIError.server(status: 503, message: "busy")) {
            try await api.playTrailer(playable) { s in slept.withLock { $0.append(s) } }
        }
        #expect(slept.withLock { $0 } == [10, 10, 10])
        #expect(stub.requests.count == 4)
    }

    @Test func retryAfterIsClamped() {
        func pause(_ value: String?) -> TimeInterval {
            let r = HTTPURLResponse(url: URL(string: "http://x.test")!, statusCode: 503, httpVersion: nil,
                                    headerFields: value.map { ["Retry-After": $0] } ?? [:])!
            return APIClient.trailerBusyPause(r)
        }
        #expect(pause("0") == 1 && pause("120") == 10 && pause(nil) == 2 && pause("3") == 3)
    }

    @Test func fetchFailureAndUnknownKeyAreNotRetried() async throws {
        let (api, stub, _) = client { req in
            req.path.contains("gone") ? .respond(.json(#"{"error":"Не найдено"}"#, status: 404, headers: ["Retry-After": "1"]))
                                      : .respond(.json(#"{"error":"Не удалось получить трейлер"}"#, status: 502, headers: ["Retry-After": "1"]))
        }
        await #expect(throws: APIError.server(status: 502, message: "Не удалось получить трейлер")) {
            try await api.playTrailer(playable) { _ in Issue.record("502 must not be retried") }
        }
        await #expect(throws: APIError.notFound("Не найдено")) {
            try await api.playTrailer(Trailer(name: "G", key: "gone", play: "/api/trailers/gone/play")) { _ in Issue.record("404 must not be retried") }
        }
        #expect(stub.requests.count == 2)
    }
}
