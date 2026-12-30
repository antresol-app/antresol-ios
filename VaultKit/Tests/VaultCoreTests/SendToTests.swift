import Foundation
import Testing
@testable import VaultCore

/// «Продолжить на TV», the sending side: the TVs the profile may send to, and the send.
@Suite struct SendToTests {
    /// A client on a unique stub host.
    private struct Harness {
        let client: APIClient
        let stub: Stub

        init(token: String? = "tok", _ handler: @escaping @Sendable (Stub.Seen) -> Stub.Outcome) {
            let host = Stub.host()
            let base = URL(string: "http://\(host):8420")!
            stub = Stub(handler)
            Stub.register(stub, host: host)
            client = APIClient(resolver: AddressResolver(addresses: [base], probe: { _ in nil }), token: token,
                               session: Stub.session(), plainSession: Stub.session())
        }
    }

    /// `GET /api/sendto/targets` as the server writes it (core v0.8.44): the last used first.
    private static let targetsJSON = """
    {"targets":[
      {"deviceKey":"living-room-tv","name":"Гостиная","model":"AppleTV14,1","platform":"tvos",
       "profile":{"id":2,"name":"Семья","avatar":"grad-3","photo":"/api/profiles/2/photo?v=4"},
       "lastSeen":"2026-12-07T09:58:12.123456789Z","lastUsed":"2026-12-06T20:15:00Z"},
      {"deviceKey":"projector","name":"Проектор","model":"Android TV","platform":"androidtv",
       "profile":{"id":1,"name":"Алекс","avatar":"grad-1"},
       "lastSeen":"2026-12-07T10:01:00.5Z","lastUsed":null},
      {"deviceKey":"0011223344556677","name":"Спальня","model":"AppleTV11,1","platform":"tvos",
       "profile":{"id":1,"name":"Алекс","avatar":"grad-1"},
       "lastSeen":"2026-12-05T07:00:00Z","lastUsed":null}
    ]}
    """

    private func json(_ data: Data?) throws -> [String: Any] {
        let data = try #require(data)
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private static let sent = Stub.Outcome.respond(.json(#"{"id":17,"deviceName":"Гостиная","expiresAt":"2026-12-07T10:30:00.123Z"}"#))

    // MARK: targets

    /// The server orders them (the last used first, then the one on most recently): the list keeps that order.
    @Test func targetsKeepTheServersOrder() async throws {
        let h = Harness { _ in .respond(.json(Self.targetsJSON)) }
        let targets = try await h.client.targets()
        #expect(targets.map(\.deviceKey) == ["living-room-tv", "projector", "0011223344556677"])
        #expect(targets.map(\.name) == ["Гостиная", "Проектор", "Спальня"])

        let first = targets[0]
        #expect(first.id == first.deviceKey)
        #expect(first.model == "AppleTV14,1" && first.platform == "tvos")
        #expect(first.profile == .init(id: 2, name: "Семья", avatar: "grad-3", photo: "/api/profiles/2/photo?v=4"))
        #expect(first.lastUsed == RFC3339.date(from: "2026-12-06T20:15:00Z"))
        #expect(first.lastSeen == RFC3339.date(from: "2026-12-07T09:58:12.123456789Z"))
        // never sent to: no lastUsed, and a profile without a photo
        #expect(targets[1].lastUsed == nil)
        #expect(targets[1].profile.photo == nil)
        #expect(targets[1].platform == "androidtv")

        let req = try #require(h.stub.requests.first)
        #expect(req.method == "GET" && req.path == "/api/sendto/targets")
        #expect(req.header("Authorization") == "Bearer tok")
    }

    @Test func noTargetsIsAnEmptyList() async throws {
        let h = Harness { _ in .respond(.json(#"{"targets":[]}"#)) }
        #expect(try await h.client.targets().isEmpty)
        let missing = Harness { _ in .respond(.json("{}")) }
        #expect(try await missing.client.targets().isEmpty)
    }

    /// A server without the call has no TVs to offer: no button, and no error either.
    @Test func aServerWithoutTheCallHasNoTargets() async throws {
        let h = Harness { _ in .respond(.json(#"{"error":"not found"}"#, status: 404)) }
        #expect(try await h.client.targets() == [])
    }

    @Test(arguments: [401, 403, 500]) func otherFailuresOfTheListThrow(status: Int) async throws {
        let h = Harness { _ in .respond(.json(#"{"error":"no"}"#, status: status)) }
        await #expect(throws: APIError.self) { try await h.client.targets() }
    }

    /// An entry in a shape this app does not know is left out; the rest keep their order.
    @Test func anUnknownEntryIsLeftOut() async throws {
        let body = """
        {"targets":[
          {"deviceKey":"aa","name":"A","platform":"tvos","profile":{"id":1,"name":"X","avatar":"grad-1"},"lastSeen":"2026-12-07T09:00:00Z"},
          {"name":"no key","platform":"tvos","profile":{"id":1,"name":"X","avatar":"grad-1"},"lastSeen":"2026-12-07T09:00:00Z"},
          {"deviceKey":"cc","name":"C","platform":"tvos","profile":{"id":1,"name":"X","avatar":"grad-1"},"lastSeen":"2026-12-07T09:00:00Z"}
        ]}
        """
        let h = Harness { _ in .respond(.json(body)) }
        #expect(try await h.client.targets().map(\.deviceKey) == ["aa", "cc"])
    }

    // MARK: send

    @Test func sendingALibraryTitleCarriesItemAndPosition() async throws {
        let h = Harness { _ in Self.sent }
        let result = try await h.client.send(SendBody(deviceKey: "living-room-tv", itemId: 4521, positionMs: 1_305_000))
        #expect(result.id == 17)
        #expect(result.deviceName == "Гостиная")
        #expect(result.expiresAt == RFC3339.date(from: "2026-12-07T10:30:00.123Z"))

        let req = try #require(h.stub.requests.first)
        #expect(req.method == "POST" && req.path == "/api/sendto")
        #expect(req.header("Authorization") == "Bearer tok")
        #expect(req.header("Content-Type") == "application/json")
        let body = try json(req.body)
        #expect(Set(body.keys) == ["deviceKey", "item", "positionMs"], "exactly one of item and online")
        #expect(body["deviceKey"] as? String == "living-room-tv")
        #expect((body["item"] as? [String: Any])?["id"] as? Int == 4521)
        #expect(body["positionMs"] as? Int == 1_305_000)
    }

    @Test func sendingAnOnlineTitleCarriesTheRefAndWhatTheSenderShows() async throws {
        let h = Harness { _ in Self.sent }
        let online = SendOnline(addon: "addon-7", way: "watch", kind: "series", tmdbId: 1399, season: 2, episode: 3,
                                ref: "play:abc/def==", title: "Игра престолов", poster: "/api/images/poster/abc123")
        _ = try await h.client.send(SendBody(deviceKey: "projector", online: online, positionMs: 61_500))

        let body = try json(h.stub.requests.first?.body)
        #expect(Set(body.keys) == ["deviceKey", "online", "positionMs"], "exactly one of item and online")
        #expect(body["positionMs"] as? Int == 61_500)
        let sent = try #require(body["online"] as? [String: Any])
        #expect(sent["addon"] as? String == "addon-7")
        #expect(sent["way"] as? String == "watch")
        #expect(sent["kind"] as? String == "series")
        #expect(sent["tmdbId"] as? Int == 1399)
        #expect(sent["season"] as? Int == 2)
        #expect(sent["episode"] as? Int == 3)
        #expect(sent["ref"] as? String == "play:abc/def==")
        #expect(sent["title"] as? String == "Игра престолов")
        #expect(sent["poster"] as? String == "/api/images/poster/abc123")
    }

    /// A movie has no season or episode, and a title or poster the sender did not give is left out.
    @Test func aMovieLeavesOutWhatItDoesNotHave() async throws {
        let h = Harness { _ in Self.sent }
        let online = SendOnline(addon: "addon-7", way: "watch", kind: "movie", tmdbId: 603, ref: "play:xyz")
        _ = try await h.client.send(SendBody(deviceKey: "projector", online: online, positionMs: 0))
        let sent = try #require(try json(h.stub.requests.first?.body)["online"] as? [String: Any])
        #expect(Set(sent.keys) == ["addon", "way", "kind", "tmdbId", "ref"])
    }

    @Test func aNegativePositionIsSentAsZero() throws {
        let body = SendBody(deviceKey: "k", itemId: 1, positionMs: -5)
        #expect(body.positionMs == 0)
    }

    /// The server refuses a TV whose profile may not play it, with the reason in its words: the text comes
    /// through whole, for the toast.
    @Test func aRefusalCarriesTheServersText() async throws {
        let text = "На «Проектор» нельзя: не подходит по возрасту"
        let h = Harness { _ in .respond(.json(#"{"error":"На «Проектор» нельзя: не подходит по возрасту"}"#, status: 403)) }
        let error = await #expect(throws: APIError.self) {
            try await h.client.send(SendBody(deviceKey: "projector", itemId: 9, positionMs: 1000))
        }
        #expect(error == .forbidden(text, remotePasswordless: false))
        #expect(error?.message == text)
    }

    @Test(arguments: [(404, "Устройство не найдено"), (503, "Не удалось проверить возрастной рейтинг")])
    func otherRefusalsCarryTheirTextToo(status: Int, text: String) async throws {
        let h = Harness { _ in .respond(.json(#"{"error":"\#(text)"}"#, status: status)) }
        let error = await #expect(throws: APIError.self) {
            try await h.client.send(SendBody(deviceKey: "k", itemId: 9, positionMs: 0))
        }
        #expect(error?.message == text)
    }
}
