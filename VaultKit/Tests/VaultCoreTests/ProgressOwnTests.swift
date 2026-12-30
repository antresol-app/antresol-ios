import Foundation
import Testing
@testable import VaultCore

/// «Вернуться к своей отметке», the core's side: `own` and `viaFamily` of `GET /api/progress/{id}`, the restore
/// (`POST /api/progress/{id}/own`), an addon's own mark (`x/app/own`) and what plays after going back.
@Suite struct ProgressOwnTests {
    private struct Harness {
        let client: APIClient
        let stub: Stub

        init(_ handler: @escaping @Sendable (Stub.Seen) -> Stub.Outcome) {
            let host = Stub.host()
            let base = URL(string: "http://\(host):8420")!
            stub = Stub(handler)
            Stub.register(stub, host: host)
            client = APIClient(resolver: AddressResolver(addresses: [base], probe: { _ in nil }), token: "tok",
                               session: Stub.session(), plainSession: Stub.session())
        }
    }

    /// A series' progress as core v0.8.44 writes it for a member whose place the Family moved: the mark names E2.
    private static let seriesProgress = """
    {"positionMs":0,"durationMs":0,"finished":false,"locator":"","fraction":0,"updatedAt":"2026-12-06T20:00:00Z",
     "own":{"itemId":42,"season":1,"episode":2,"positionMs":43000,"played":false},"viaFamily":{"id":9,"name":"Семья"}}
    """

    @Test func progressCarriesTheOwnMarkAndTheFamily() throws {
        let p = try APIClient.decoder.decode(ServerProgress.self, from: Data(Self.seriesProgress.utf8))
        #expect(p.own == OwnMark(itemId: 42, season: 1, episode: 2, positionMs: 43000))
        #expect(p.viaFamily == FamilyRef(id: 9, name: "Семья"))
        #expect(p.own?.place == OwnPlace(season: 1, episode: 2, positionMs: 43000, played: false))
        // anyone else: neither
        let plain = try APIClient.decoder.decode(ServerProgress.self, from: Data(#"{"positionMs":5000,"durationMs":9000}"#.utf8))
        #expect(plain.own == nil && plain.viaFamily == nil)
        #expect(OwnMarkReturn.library(plain, itemId: 7) == nil)
    }

    /// The series' mark goes back with one POST of the series; then its episode plays from 0:43.
    @Test func seriesRestoreRewindsToOwnEpisode() async throws {
        let h = Harness { seen in
            seen.method == "POST" && seen.path == "/api/progress/500/own"
                ? .respond(.json(#"{"positionMs":0,"durationMs":0,"finished":false}"#)) : .respond(.json("{}", status: 404))
        }
        let p = try APIClient.decoder.decode(ServerProgress.self, from: Data(Self.seriesProgress.utf8))
        let back = try #require(OwnMarkReturn.library(p, itemId: 500, seriesId: 500))
        #expect(back.family == "Семья")
        let start = try await h.client.returnToOwnMark(back)
        #expect(start == .item(id: 42, positionSec: 43))
        #expect(h.stub.requests.map { "\($0.method) \($0.path)" } == ["POST /api/progress/500/own"])
    }

    /// A finished own episode plays the series on; a finished movie from its start.
    @Test func aPlayedMarkPlaysOn() {
        let ep = OwnMark(itemId: 42, season: 1, episode: 2, positionMs: 0, played: true)
        #expect(OwnMarkReturn(libraryItemId: 500, library: ep, seriesId: 500).start == .series(id: 500))
        let movie = OwnMark(itemId: 7, played: true)
        #expect(OwnMarkReturn(libraryItemId: 7, library: movie).start == .item(id: 7, positionSec: 0))
        #expect(OwnMarkReturn().start == nil)
    }

    /// A library title the addons play too: their histories go back beside the library's, and a refusal (no mark there)
    /// changes nothing.
    @Test func libraryRestoreAlsoAsksTheAddons() async throws {
        let h = Harness { seen in
            if seen.path == "/api/progress/7/own" { return .respond(.json(#"{"positionMs":43000}"#)) }
            return .respond(.json(#"{"error":"Своего места здесь нет"}"#, status: 409))
        }
        var back = OwnMarkReturn(libraryItemId: 7, library: OwnMark(itemId: 7, positionMs: 43000))
        back.target = WayTarget(kind: "movie", tmdbId: 603)
        back.addons = ["alpha"]
        #expect(try await h.client.returnToOwnMark(back) == .item(id: 7, positionSec: 43))
        let addonCall = try #require(h.stub.requests.first { $0.path == "/api/addons/alpha/x/app/own" })
        #expect(addonCall.method == "POST")
    }

    /// A title off the library: the addon's own mark, then its way at once; a refusal is the error.
    @Test func onlineRestoresThroughTheAddon() async throws {
        let h = Harness { seen in
            seen.method == "GET"
                ? .respond(.json(#"{"own":{"season":0,"episode":0,"positionMs":43000},"current":{"positionMs":720000},"viaFamily":"Семья"}"#))
                : .respond(.json("", status: 204))
        }
        let target = WayTarget(kind: "movie", tmdbId: 9001)
        let answer = try await h.client.wayOwn(addon: "alpha", target: target)
        #expect(answer?.current?.positionMs == 720_000)
        let back = try #require(OwnMarkReturn.addon(answer, addon: "alpha", target: target))
        #expect(back.place == OwnPlace(season: nil, episode: nil, positionMs: 43000, played: false))
        #expect(try await h.client.returnToOwnMark(back) == .way(addon: "alpha"))
        let get = try #require(h.stub.requests.first)
        #expect(get.path == "/api/addons/alpha/x/app/own" && get.url.query?.contains("tmdbId=9001") == true)
        let post = try #require(h.stub.requests.last)
        #expect(post.method == "POST" && post.path == "/api/addons/alpha/x/app/own")
        let body = try #require(post.body.flatMap { try JSONSerialization.jsonObject(with: $0) as? [String: Any] })
        #expect(body["kind"] as? String == "movie" && body["tmdbId"] as? Int == 9001)

        let refused = Harness { _ in .respond(.json(#"{"error":"Своего места здесь нет"}"#, status: 409)) }
        await #expect(throws: APIError.self) { try await refused.client.returnToOwnMark(back) }
    }

    /// An addon that keeps no marks has no route: no mark, no error.
    @Test func anAddonWithoutMarksAnswersNone() async throws {
        let h = Harness { _ in .respond(.json(#"{"error":"not found"}"#, status: 404)) }
        #expect(try await h.client.wayOwn(addon: "alpha", target: WayTarget(kind: "movie", tmdbId: 1)) == nil)
        let none = Harness { _ in .respond(.json(#"{"own":null,"current":{"positionMs":5000}}"#)) }
        let answer = try await none.client.wayOwn(addon: "alpha", target: WayTarget(kind: "movie", tmdbId: 1))
        #expect(OwnMarkReturn.addon(answer, addon: "alpha", target: WayTarget(kind: "movie", tmdbId: 1)) == nil)
    }
}
