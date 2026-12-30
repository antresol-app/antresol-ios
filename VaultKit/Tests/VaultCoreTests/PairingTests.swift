import Foundation
import Testing
@testable import VaultCore

@Suite struct PairingLinkTests {
    let sid = "0123456789abcdef0123456789abcdef"

    @Test func parsesTheTVsLink() throws {
        let link = try #require(PairingLink.parse("http://192.168.1.10:8420/pair?code=ABC234&sid=\(sid)"))
        #expect(link.code == "ABC234")
        #expect(link.serverId == sid)
        // a reverse proxy's https origin, a base path, lower case, a trailing slash
        let proxied = try #require(PairingLink.parse("https://media.example.org/vault/pair/?code=abc-234"))
        #expect(proxied.code == "ABC234")
        #expect(proxied.serverId == nil)
        #expect(PairingLink.parse("  http://h/pair?sid=\(sid.uppercased())&code=XYZ789\n")?.serverId == sid)
    }

    @Test func refusesEverythingElse() {
        for text in ["", "ABC234", "http://h/pair", "http://h/pair?code=", "http://h/pairing?code=ABC234",
                     "http://h/pair?code=ABC10O", "ftp://h/pair?code=ABC234", "antresol://pair?code=ABC234",
                     "https://example.org/?code=ABC234"] {
            #expect(PairingLink.parse(text) == nil, "\(text)")
        }
    }

    @Test func codes() {
        #expect(PairingCode.normalize(" abc 2-34 ") == "ABC234")
        #expect(PairingCode.normalize("ABC23") == nil)
        #expect(PairingCode.normalize("IL0O12") == nil)
        #expect(PairingCode.display("ABC234") == "ABC 234")
    }
}

@Suite struct ServerDiscoveryTests {
    let id = "0123456789abcdef0123456789abcdef"

    @Test func fullTXTRecord() throws {
        let ad = try #require(ServerDiscovery.advertisement(fromTXT: [
            "txtvers": "1", "id": id, "name": "Antresol на даче", "version": "1.4.0", "scheme": "http", "port": "8420", "path": "/",
        ]))
        #expect(ad.name == "Antresol на даче")
        #expect(ad.version == "1.4.0")
        #expect(ad.port == 8420)
        #expect(ad.path == "")
        #expect(ServerDiscovery.baseURL(host: "192.168.1.10", port: 8420, advertisement: ad)?.absoluteString == "http://192.168.1.10:8420")
    }

    @Test func toleranceAndRefusals() throws {
        #expect(ServerDiscovery.advertisement(fromTXT: ["name": "x"]) == nil)
        #expect(ServerDiscovery.advertisement(fromTXT: ["id": "abc"]) == nil)
        #expect(ServerDiscovery.advertisement(fromTXT: ["id": id, "scheme": "ftp"]) == nil)
        let ad = try #require(ServerDiscovery.advertisement(fromTXT: ["ID": id.uppercased(), "txtvers": "3", "path": "media/"]))
        #expect(ad.id == id)
        #expect(ad.name == "Antresol")
        #expect(ad.txtVersion == 3)
        #expect(ServerDiscovery.baseURL(host: "10.0.0.5", port: 9000, advertisement: ad)?.absoluteString == "http://10.0.0.5:9000/media")
        #expect(ServerDiscovery.baseURL(host: "fe80::1%en0", port: 8420, advertisement: ad)?.absoluteString == "http://[fe80::1]:8420/media")
    }

    @Test func mergedByIDThenName() {
        let other = "fedcba9876543210fedcba9876543210"
        let list = DiscoveredServer.merged([
            DiscoveredServer(id: id, name: "Zeta", version: "1", baseURL: URL(string: "http://10.0.0.2:8420")!),
            DiscoveredServer(id: other, name: "alpha", version: "1", baseURL: URL(string: "http://10.0.0.3:8420")!),
            DiscoveredServer(id: id, name: "Zeta", version: "2", baseURL: URL(string: "http://10.0.0.9:8420")!),
        ])
        #expect(list.map(\.id) == [other, id])
        #expect(list.last?.address == "10.0.0.9:8420")
    }
}

@Suite struct PairingEndpointTests {
    @Test func lookupApproveDenyBodies() async throws {
        let host = Stub.host()
        let base = URL(string: "http://\(host):8420")!
        let stub = Stub { req in
            switch req.path {
            case "/api/auth/pair/lookup":
                .respond(.json(#"{"code":"ABC234","device":{"name":"Гостиная","model":"Android TV","version":"3.1.0"},"remote":true,"createdAt":"2026-11-14T12:00:00Z","expiresAt":"2026-11-14T12:05:00Z"}"#))
            case "/api/auth/pair/approve": .respond(.json(#"{"ok":true,"userId":3}"#))
            case "/api/auth/pair/deny": .respond(.data(Data(), status: 204))
            default: .respond(.json(#"{"error":"Код не найден или устарел"}"#, status: 404))
            }
        }
        Stub.register(stub, host: host)
        let client = APIClient(resolver: AddressResolver(addresses: [base], probe: { _ in nil }), token: "tok",
                               session: Stub.session(), plainSession: Stub.session())
        let found = try await client.pairLookup(code: "abc-234")
        #expect(found.code == "ABC234")
        #expect(found.device.name == "Гостиная")
        #expect(found.remote)
        #expect(found.expiresAt != nil)
        let approved = try await client.pairApprove(code: "ABC234", userId: 3)
        #expect(approved.userId == 3)
        try await client.pairDeny(code: "ABC234")

        let bodies = try stub.requests.map { req -> [String: Any] in
            #expect(req.method == "POST")
            #expect(req.header("Authorization") == "Bearer tok")
            #expect(req.header("Content-Type") == "application/json")
            let body = try #require(req.body)
            return try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        }
        #expect(bodies[0]["code"] as? String == "abc-234")
        #expect(bodies[1]["userId"] as? Int == 3)
        #expect(bodies[2]["code"] as? String == "ABC234")
    }

    @Test func decodesChoicesTargetHint() throws {
        let json = #"""
        {"code":"ABC234","device":{"name":"Гостиная"},"remote":false,
         "target":{"id":7,"name":"Семья Ивановых","avatar":"house","photo":"/p/7.jpg","isFamily":true,"isKid":false,"hasPassword":true},
         "choices":[
          {"id":2,"name":"Анна","avatar":"star","kind":"self","isKid":false,"disabled":false,"reason":"","note":""},
          {"id":7,"name":"Семья Ивановых","avatar":"house","photo":"/p/7.jpg","kind":"family","isKid":false,"members":["Анна","Иван"],"disabled":false,"reason":"","note":""},
          {"id":9,"name":"Иван","avatar":"moon","kind":"profile","isKid":true,"disabled":true,"reason":"kid","note":"Ребёнок не может"}],
         "selected":7,"hint":"ask-admin"}
        """#
        let found = try APIClient.decoder.decode(PairLookup.self, from: Data(json.utf8))
        let choices = try #require(found.choices)
        #expect(choices.map(\.id) == [2, 7, 9])
        #expect(choices.map(\.kind) == [.self_, .family, .profile])
        #expect(choices[0].name == "Анна")
        #expect(choices[0].avatar == "star")
        #expect(choices[0].photo == nil)
        #expect(choices[0].members.isEmpty)
        #expect(!choices[0].disabled)
        #expect(choices[0].note == "")
        #expect(choices[1].photo == "/p/7.jpg")
        #expect(choices[1].members == ["Анна", "Иван"])
        #expect(choices[2].isKid)
        #expect(choices[2].disabled)
        #expect(choices[2].note == "Ребёнок не может")
        #expect(found.selected == 7)
        #expect(found.hint == .askAdmin)
        let target = try #require(found.target)
        #expect(target == PairTarget(id: 7, name: "Семья Ивановых", avatar: "house", photo: "/p/7.jpg", isFamily: true, isKid: false, hasPassword: true))
    }

    @Test func hintValues() throws {
        func hint(_ raw: String) throws -> PairHint {
            try APIClient.decoder.decode(PairLookup.self, from: Data(#"{"code":"ABC234","hint":"\#(raw)"}"#.utf8)).hint
        }
        #expect(try hint("") == .none)
        #expect(try hint("create") == .create)
        #expect(try hint("ask-admin") == .askAdmin)
        #expect(try hint("something-new") == .none)
    }

    @Test func choiceToleratesMissingFieldsAndNewKinds() throws {
        let json = #"{"code":"ABC234","choices":[{"id":4,"kind":"household"},{"id":5},{"name":"no id"}],"selected":5}"#
        let found = try APIClient.decoder.decode(PairLookup.self, from: Data(json.utf8))
        let choices = try #require(found.choices)
        #expect(choices.map(\.id) == [4, 5])  // an entry without an id is of no use: left out
        #expect(choices.map(\.kind) == [.profile, .profile])
        #expect(choices[1].name == "")
        #expect(choices[1].avatar == "")
        #expect(choices[1].photo == nil)
        #expect(!choices[1].isKid)
        #expect(choices[1].members.isEmpty)
        #expect(!choices[1].disabled)
        #expect(choices[1].note == nil)
    }

    @Test func oldServerLookupHasNoChoices() throws {
        let json = #"{"code":"ABC234","device":{"name":"Гостиная","model":"Android TV","version":"3.1.0"},"remote":true,"createdAt":"2026-11-14T12:00:00Z","expiresAt":"2026-11-14T12:05:00Z"}"#
        let found = try APIClient.decoder.decode(PairLookup.self, from: Data(json.utf8))
        #expect(found.choices == nil)
        #expect(found.selected == nil)
        #expect(found.target == nil)
        #expect(found.hint == .none)
        #expect(found.device.name == "Гостиная")
    }

    @Test func hintSeenPostsAndIgnores404() async throws {
        let host = Stub.host()
        let base = URL(string: "http://\(host):8420")!
        let answer = Stub.Outcome.respond(.data(Data(), status: 204))
        let missing = Stub.Outcome.respond(.json(#"{"error":"Не найдено"}"#, status: 404))
        for (outcome, name) in [(answer, "new core"), (missing, "old core")] {
            let stub = Stub { _ in outcome }
            Stub.register(stub, host: host)
            let client = APIClient(resolver: AddressResolver(addresses: [base], probe: { _ in nil }), token: "tok",
                                   session: Stub.session(), plainSession: Stub.session())
            try await client.pairHintSeen()
            let seen = try #require(stub.requests.first, "\(name)")
            #expect(stub.requests.count == 1, "\(name)")
            #expect(seen.method == "POST", "\(name)")
            #expect(seen.path == "/api/auth/pair/hint-seen", "\(name)")
            #expect(seen.header("Authorization") == "Bearer tok", "\(name)")
        }
        // any other failure still reaches the caller
        let broken = Stub { _ in .respond(.json(#"{"error":"boom"}"#, status: 500)) }
        Stub.register(broken, host: host)
        let client = APIClient(resolver: AddressResolver(addresses: [base], probe: { _ in nil }), token: "tok",
                               session: Stub.session(), plainSession: Stub.session())
        await #expect(throws: APIError.server(status: 500, message: "boom")) { try await client.pairHintSeen() }
    }

    @Test func unknownCodeIsNotFoundWithTheServersText() async throws {
        let host = Stub.host()
        let stub = Stub { _ in .respond(.json(#"{"error":"Код не найден или устарел"}"#, status: 404)) }
        Stub.register(stub, host: host)
        let client = APIClient(resolver: AddressResolver(addresses: [URL(string: "http://\(host):8420")!], probe: { _ in nil }),
                               token: "tok", session: Stub.session(), plainSession: Stub.session())
        await #expect(throws: APIError.notFound("Код не найден или устарел")) { try await client.pairLookup(code: "ABC234") }
    }
}
