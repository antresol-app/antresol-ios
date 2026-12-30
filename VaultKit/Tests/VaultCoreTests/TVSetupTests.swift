import Foundation
import Testing
@testable import VaultCore

@Suite struct TVSetupTests {
    let sid = "0123456789abcdef0123456789abcdef"

    @Test func parsesTheTVSetupLink() throws {
        let link = try #require(TVSetupLink.parse(" http://192.168.1.50:49152/setup?n=abc_-DEF&v=1 "))
        #expect(link.endpoint.absoluteString == "http://192.168.1.50:49152/setup")
        #expect(link.nonce == "abc_-DEF")
        #expect(link.tvAddress == "192.168.1.50")
        #expect(TVSetupLink.parse("http://10.0.0.7:5000/setup?n=x") != nil, "no v is version 1")
        #expect(TVSetupLink.parse("http://[fe80::1]:5000/setup?n=x&v=1") != nil)
    }

    @Test func refusesAnythingButAPrivateHTTPSetupURL() {
        for bad in ["https://192.168.1.50:49152/setup?n=x&v=1",   // the TV serves plain http
                    "http://8.8.8.8:49152/setup?n=x&v=1",         // not the home network
                    "http://tv.local:49152/setup?n=x&v=1",        // a name, not an IP
                    "http://192.168.1.50/setup?n=x&v=1",          // no port
                    "http://192.168.1.50:49152/pair?n=x&v=1",
                    "http://192.168.1.50:49152/setup?v=1",        // no nonce
                    "http://192.168.1.50:49152/setup?n=x&v=2",    // a newer protocol
                    "ABC234"] {
            #expect(TVSetupLink.parse(bad) == nil, "\(bad)")
        }
    }

    @Test func tellsBothKindsOfTVCodeApart() {
        #expect(TVLink.parse("http://192.168.1.50:49152/setup?n=abc&v=1") == .setup(TVSetupLink(endpoint: URL(string: "http://192.168.1.50:49152/setup")!, nonce: "abc")))
        #expect(TVLink.parse("https://media.example/pair?code=ABC234&sid=\(sid)") == .pair(PairingLink(code: "ABC234", serverId: sid)))
        #expect(TVLink.parse("http://192.168.1.10:8420/pair?code=ABC234") == .pair(PairingLink(code: "ABC234", serverId: nil)))
        #expect(TVLink.parse("https://example.org/") == nil)
    }

    @Test func localAddresses() {
        for ok in ["10.1.2.3", "172.20.0.1", "192.168.0.1", "169.254.1.1", "127.0.0.1", "::1", "fd00::5", "fe80::1%en0", "::ffff:10.0.0.1"] {
            #expect(LocalAddress.isPrivate(ok), "\(ok)")
        }
        for bad in ["172.32.0.1", "1.1.1.1", "2001:db8::1", "example.com", "300.1.1.1"] {
            #expect(!LocalAddress.isPrivate(bad), "\(bad)")
        }
    }

    @Test func requestIsTheJSONContract() throws {
        let link = TVSetupLink(endpoint: URL(string: "http://192.168.1.50:49152/setup")!, nonce: "abc")
        let request = try TVSetupClient.request(link, server: URL(string: "http://192.168.1.10:8420")!, serverId: sid, language: "ru")
        #expect(request.httpMethod == "POST")
        #expect(request.url == link.endpoint)
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil, "nothing of the session goes to the TV")
        let data = try #require(request.httpBody)
        let body = try JSONSerialization.jsonObject(with: data) as? [String: String]
        #expect(body == ["n": "abc", "server": "http://192.168.1.10:8420", "serverId": sid])
    }

    @Test func readsTheAnswerAndTheErrors() throws {
        let ok = Data(#"{"code":"ABC234","sid":"\#(sid)","server":"http://192.168.1.10:8420","device":"Apple TV"}"#.utf8)
        #expect(try TVSetupClient.answer(data: ok, status: 200) == TVSetupAnswer(code: "ABC234", sid: sid, server: "http://192.168.1.10:8420", device: "Apple TV"))
        #expect(throws: TVSetupError(status: 404, code: "expired_nonce", message: nil)) {
            try TVSetupClient.answer(data: Data(#"{"error":"expired_nonce"}"#.utf8), status: 404)
        }
        #expect(throws: TVSetupError(status: 502, code: "unreachable", message: "Нет связи")) {
            try TVSetupClient.answer(data: Data(#"{"error":"unreachable","message":"Нет связи"}"#.utf8), status: 502)
        }
        #expect(throws: TVSetupError(status: 500, code: "", message: nil)) {
            try TVSetupClient.answer(data: Data("<html>".utf8), status: 500)
        }
    }
}
