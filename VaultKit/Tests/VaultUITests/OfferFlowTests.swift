import Foundation
import Testing
import VaultCore
@testable import VaultUI

/// A title's offers on a fake server, through the app's own wiring: what is asked, what an offer's start sends the
/// addon, what is tried when it fails, and a server that knows no offers.
@MainActor
@Suite(.serialized, .mediaCenter) struct OfferFlowTests {
    private let defaults = UserDefaults(suiteName: UUID().uuidString)!
    private let support = FileManager.default.temporaryDirectory.appending(path: "vault-tests-\(UUID().uuidString)")

    private let target = WayTarget(kind: "movie", tmdbId: 603)
    private static let offers = #"""
    {"offers":[
      {"addonId":"alpha","label":"A","way":"w1","ref":"best","class":2160,"start":"now","voice":"Dub"},
      {"addonId":"alpha","label":"A","way":"w1","ref":"next","class":1080,"start":"now","voice":"Other"}
    ],"more":false}
    """#

    private func signedIn(_ server: FakeServer) async throws -> AppModel {
        let m = AppModel(defaults: defaults, tokens: MemoryTokenStore(), session: FakeServer.session(),
                         plainSession: FakeServer.session(), supportDirectory: support)
        await m.connect(address: server.base)
        let profiles = try APIClient.decoder.decode([ProfileSummary].self, from: FakeServer.capture("profiles"))
        let admin = try #require(profiles.first { $0.hasPassword })
        await m.signIn(admin, password: "fixture-admin", deviceName: "iPhone")
        #expect(m.phase == .main)
        server.route("GET /api/addons/web", body: Data(#"[{"id":"alpha","entry":"/e.js"}]"#.utf8))
        server.route("GET /api/addons/alpha/x/app", body: Data(#"""
        {"v":1,"ways":[{"id":"w1","label":"Смотреть здесь","icon":"play","role":"watch","kinds":["movie","series"],"scope":"any","episodes":true}]}
        """#.utf8))
        server.route("POST /api/auth/media-key", body: Data(#"{"key":"mk-test","expiresAt":"2099-01-01T00:00:00Z"}"#.utf8))
        await m.ensureWays()
        return m
    }

    private func page(_ m: AppModel) -> BestOffer {
        let offers = m.makeOffers { ("Матрица", nil) }
        offers.ways = m.ways.ways(kind: "movie", inLibrary: false, role: .watch)
        offers.attach(OfferSubject(target: target, seen: true))
        return offers
    }

    @Test func thePageAsksWithTheDevicesCapsAndAPickRunsTheOffersRef() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("POST /api/title/movie/603/offers", body: Data(Self.offers.utf8))
        server.route("POST /api/addons/alpha/x/app/run", body: Data(#"{"done":"Готово"}"#.utf8))
        let offers = page(m)
        #expect(await eventually { offers.rows.count == 2 })
        let asked = try #require(server.requests.last { $0.path == "/api/title/movie/603/offers" }.flatMap(\.json))
        let caps = try #require(asked["caps"] as? [String: Any])
        #expect(caps["hevcTS"] as? Bool == false)
        #expect((caps["videoCodecs"] as? [String])?.contains("hevc") == true)
        #expect(asked["season"] == nil)

        offers.pick(offers.rows[1])
        #expect(await eventually { !offers.busy && m.wayNotice != nil })
        let run = try #require(server.requests.last { $0.path == "/api/addons/alpha/x/app/run" }.flatMap(\.json))
        #expect(run["ref"] as? String == "next" && run["way"] as? String == "w1" && run["quick"] == nil)
        // the picked row is the title's choice, and its way the title's default
        #expect(m.wayDefaults.id(kind: "movie", tmdbId: 603) == "alpha/w1")
        #expect(offers.shown?.offer.ref == "next")
    }

    @Test func aPlayThatFailsTriesTheNextOfferThenWhatThePageDoes() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("POST /api/title/movie/603/offers", body: Data(Self.offers.utf8))
        server.error("POST /api/addons/alpha/x/app/run", status: 502, message: "Источник не отвечает")
        let offers = m.makeOffers { ("Матрица", nil) }
        offers.ways = m.ways.ways(kind: "movie", inLibrary: false, role: .watch)
        offers.attach(OfferSubject(target: target))
        server.route("GET /api/home", body: Data(#"{"hero":[],"shelves":[]}"#.utf8))
        #expect(await eventually { offers.shown?.offer.ref == "best" })
        var todays = 0
        offers.press { todays += 1 }
        #expect(await eventually { todays == 1 })
        let refs = server.requests.filter { $0.path == "/api/addons/alpha/x/app/run" }.compactMap { $0.json?["ref"] as? String }
        #expect(refs == ["best", "next"])
        // a start made by itself says nothing: what follows it speaks
        #expect(m.wayNotice == nil)
    }

    @Test func thePositionOfAPickedRowSaysSoAndNamesTheVoices() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("POST /api/title/movie/603/offers", body: Data(Self.offers.utf8))
        server.route("POST /api/addons/alpha/x/app/run", body: Data(#"{"play":{"url":"/s.mp4","session":"s1","progress":{"path":"x/app/progress","every":10}}}"#.utf8))
        server.route("PUT /api/addons/alpha/x/app/progress", status: 204, body: Data())
        let offers = page(m)
        #expect(await eventually { offers.rows.count == 2 })
        offers.pick(offers.rows[1])
        #expect(await eventually { m.video?.stream != nil })
        await m.video?.stream?.report(ProgressEvent(positionMs: 1000, durationMs: 9000, at: Date(), isFinal: false))
        let sent = try #require(server.requests.last { $0.path == "/api/addons/alpha/x/app/progress" }.flatMap(\.json))
        #expect(sent["byHand"] as? Bool == true)
        #expect(sent["voices"] as? [String] == ["Dub", "Other"])
    }

    @Test func aSlowStartOffersAStreamAndTakingItDropsTheRun() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        let offered = #"""
        {"offers":[
          {"addonId":"alpha","way":"w1","ref":"slow","class":1080,"start":"prepare","voice":"Mine","live":true,"habit":true},
          {"addonId":"alpha","way":"w1","ref":"fast","class":1080,"start":"now","voice":"Other"}
        ],"habit":{"voice":"Mine","here":true}}
        """#
        server.route("POST /api/title/movie/603/offers", body: Data(offered.utf8))
        server.route("POST /api/addons/alpha/x/app/run", body: Data(#"{"done":"Готово"}"#.utf8))
        server.respond { seen in
            guard seen.path == "/api/addons/alpha/x/app/run", server.requests.filter({ $0.path == seen.path }).count == 1 else {
                return nil
            }
            return ((200, [:], Data(#"{"input":"in1"}"#.utf8)), 3)
        }
        let offers = page(m)
        #expect(await eventually { offers.shown?.offer.ref == "slow" })
        offers.press {}
        #expect(await eventually { server.requests.contains { $0.path == "/api/addons/alpha/x/app/run" } })
        let instead = try #require(offers.instead)
        #expect(instead.title == "\(L10n.offerPlayOnline) · Other")
        instead.start()
        #expect(await eventually { !offers.busy && m.wayNotice != nil })
        let refs = server.requests.filter { $0.path == "/api/addons/alpha/x/app/run" }.compactMap { $0.json?["ref"] as? String }
        #expect(refs == ["slow", "fast"])
        // the dropped run opens no player and says nothing
        #expect(m.video == nil && m.wayNotice?.isError == false)
        #expect(m.wayDefaults.id(kind: "movie", tmdbId: 603) == nil)
    }

    @Test func thePlayerOfASlowStartSendsItsPlaceToTheInput() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        let offered = #"""
        {"offers":[
          {"addonId":"alpha","way":"w1","ref":"slow","start":"prepare","live":true,"habit":true},
          {"addonId":"alpha","way":"w1","ref":"fast","start":"now","voice":"Other"}
        ]}
        """#
        server.route("POST /api/title/movie/603/offers", body: Data(offered.utf8))
        server.route("POST /api/addons/alpha/x/app/run", body: Data(#"{"input":"in1"}"#.utf8))
        server.route("GET /api/play/input/in1", body: Data(#"{"id":"in1","addonId":"alpha","name":"File","itemId":0,"slow":false,"startSec":0}"#.utf8))
        server.route("PUT /api/play/input/in1/progress", status: 204, body: Data())
        let offers = page(m)
        #expect(await eventually { offers.shown?.offer.ref == "slow" })
        offers.press {}
        #expect(await eventually { m.video?.instead != nil })
        #expect(m.video?.instead?.offer.ref == "fast")
        await m.video?.stream?.report(ProgressEvent(positionMs: 200_000, durationMs: 2_400_000, at: Date(), isFinal: false))
        let sent = try #require(server.requests.last { $0.path == "/api/play/input/in1/progress" }.flatMap(\.json))
        #expect(sent["positionMs"] as? Int == 200_000 && sent["durationMs"] as? Int == 2_400_000)
        m.video?.close()
    }

    @Test func aServerWithoutOffersPlaysAsBefore() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.error("POST /api/title/movie/603/offers", status: 404, message: "not found")
        let offers = page(m)
        #expect(await eventually { server.requests.contains { $0.path == "/api/title/movie/603/offers" } })
        var todays = 0
        #expect(await eventually {
            if todays == 0 { offers.press { todays += 1 } }
            return todays == 1
        })
        #expect(offers.rows.isEmpty && offers.shown == nil)
        #expect(!server.requests.contains { $0.path == "/api/addons/alpha/x/app/run" })
    }
}
