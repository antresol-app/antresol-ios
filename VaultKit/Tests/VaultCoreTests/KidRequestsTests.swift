import Foundation
import Testing
@testable import VaultCore

/// A client on a unique stub host (Bearer "tok").
private func client(_ handler: @escaping @Sendable (Stub.Seen) -> Stub.Outcome) -> (APIClient, Stub) {
    let host = Stub.host()
    let stub = Stub(handler)
    Stub.register(stub, host: host)
    let resolver = AddressResolver(addresses: [URL(string: "http://\(host):8420")!], probe: { _ in nil })
    return (APIClient(resolver: resolver, token: "tok", session: Stub.session(), plainSession: Stub.session()), stub)
}

/// A kid asks a parent for what the library lacks: the server's
/// `/api/requests…` as the web uses them.
@Suite struct KidRequestsTests {
    static let found = #"""
    [{"kind":"movie","tmdbId":603,"extId":"","title":"Матрица","subtitle":"","year":1999,"poster":"https://image.tmdb.org/t/p/w342/a.jpg",
      "explicit":false,"aliases":[],"kidRequest":{"key":"tmdb:603","allowed":true,"request":null}},
     {"kind":"series","tmdbId":1399,"title":"Игра","year":0,"poster":"","aliases":[],
      "kidRequest":{"key":"tmdb:1399","allowed":true,"request":{"id":7,"key":"tmdb:1399","kind":"series","tmdbId":1399,"title":"Игра",
        "status":"declined","reason":"Слишком страшно","libraryItemId":null,"createdAt":"2026-11-25T10:00:00Z"}}},
     {"kind":"music","tmdbId":0,"extId":"mb-1","title":"Abbey Road","subtitle":"The Beatles","year":1969,"aliases":["Abbey Rd"],
      "kidRequest":{"key":"ext:mb-1","allowed":false,"blocked":"Недоступно","request":null}},
     {"kind":"","title":"no kind"},
     {"kind":"movie","title":"   "}]
    """#

    @Test func decodesCandidatesAndDropsBrokenOnes() throws {
        let list = try APIClient.decoder.decode(Lossy<KidCandidate>.self, from: Data(Self.found.utf8)).values
        #expect(list.map(\.title) == ["Матрица", "Игра", "Abbey Road"])
        let movie = list[0]
        #expect(movie.isVideo && movie.tmdbId == 603 && movie.year == 1999 && movie.extId == nil)
        #expect(movie.kidRequest == RequestState(key: "tmdb:603"))
        // a year of 0 and an empty poster are none
        #expect(list[1].year == nil && list[1].poster == nil)
        let asked = try #require(list[1].kidRequest?.request)
        #expect(asked.status == .declined && asked.reason == "Слишком страшно" && asked.libraryItemId == nil)
        #expect(asked.createdAt == RFC3339.date(from: "2026-11-25T10:00:00Z"))
        #expect(asked.slot == "series|tmdb:1399")
        // an album: named by the catalogue, refused by the server for this profile
        let album = list[2]
        #expect(!album.isVideo && album.extId == "mb-1" && album.subtitle == "The Beatles" && album.aliases == ["Abbey Rd"])
        #expect(album.kidRequest?.allowed == false && album.kidRequest?.blocked == "Недоступно")
    }

    @Test func requestStatuses() throws {
        func status(_ s: String) throws -> KidRequest.Status {
            try APIClient.decoder.decode(KidRequest.self, from: Data(#"{"id":1,"key":"k","kind":"movie","status":"\#(s)"}"#.utf8)).status
        }
        #expect(try status("pending") == .pending)
        #expect(try status("approved") == .approved)
        #expect(try status("declined") == .declined)
        #expect(try status("in_library") == .inLibrary)
        // a status of a newer server is a question still open
        #expect(try status("later") == .pending)
        let hidden = try APIClient.decoder.decode(KidRequest.self, from: Data(#"{"id":2,"key":"k","kind":"movie","title":"","hidden":true,"status":"pending"}"#.utf8))
        #expect(hidden.hidden && hidden.title.isEmpty)
    }

    @Test func askBodies() {
        let movie = KidCandidate(kind: "movie", tmdbId: 603, title: "Матрица", year: 1999, poster: "https://x/a.jpg").ask
        #expect(movie == KidRequestAsk(kind: "movie", tmdbId: 603, title: "Матрица"))
        let album = KidCandidate(kind: "music", extId: "mb-1", title: "Abbey Road", subtitle: "The Beatles", year: 1969, aliases: ["Abbey Rd"]).ask
        #expect(album == KidRequestAsk(kind: "music", extId: "mb-1", title: "Abbey Road", subtitle: "The Beatles", year: 1969, aliases: ["Abbey Rd"]))
        // a manga has no author line
        #expect(KidCandidate(kind: "comic", extId: "c1", title: "Берсерк", subtitle: "Миура").ask.subtitle == nil)
    }

    @Test func searchEndpoint() async throws {
        let answer = Self.found
        let (api, stub) = client { _ in .respond(.json(answer)) }
        let list = try await api.requestSearch("матрица", kind: .video)
        #expect(list.count == 3)
        let seen = try #require(stub.requests.first)
        #expect(seen.method == "GET" && seen.path == "/api/requests/search" && seen.header("Authorization") == "Bearer tok")
        let query = URLComponents(url: seen.url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(query.first { $0.name == "q" }?.value == "матрица" && query.first { $0.name == "kind" }?.value == "video")
    }

    @Test func askEndpointSendsOnlyWhatTheTitleNeeds() async throws {
        let (api, stub) = client { _ in
            .respond(.json(#"{"id":9,"key":"tmdb:603","kind":"movie","tmdbId":603,"title":"Матрица","status":"pending","createdAt":"2026-11-25T10:00:00Z"}"#))
        }
        let made = try await api.askRequest(KidRequestAsk(kind: "movie", tmdbId: 603, title: "Матрица"))
        #expect(made.id == 9 && made.status == .pending)
        let seen = try #require(stub.requests.first)
        #expect(seen.method == "POST" && seen.path == "/api/requests")
        let body = try #require(seen.body.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] })
        #expect(Set(body.keys) == ["kind", "tmdbId", "title"])
        #expect(body["tmdbId"] as? Int == 603)
    }

    @Test func askRefusedAboveTheLimitKeepsTheServersWords() async throws {
        let (api, _) = client { _ in .respond(.json(#"{"error":"Это 16+, а в твоём профиле можно до 12+","code":"rating"}"#, status: 403)) }
        do {
            _ = try await api.askRequest(KidRequestAsk(kind: "movie", tmdbId: 1, title: "X"))
            Issue.record("a refusal must throw")
        } catch let error as APIError {
            #expect(error == .forbidden("Это 16+, а в твоём профиле можно до 12+", remotePasswordless: false))
        }
    }

    @Test func mineEndpointAndMeAndTitleCarryTheState() async throws {
        let (api, stub) = client { req in
            req.path == "/api/requests/mine"
                ? .respond(.json(#"[{"id":2,"key":"tmdb:1","kind":"movie","title":"A","status":"approved"},{"id":1,"key":"ext:x","kind":"music","title":"B","subtitle":"C","status":"in_library","libraryItemId":5}]"#))
                : .respond(.json("{}"))
        }
        let mine = try await api.myRequests()
        #expect(mine.map(\.status) == [.approved, .inLibrary] && mine[1].libraryItemId == 5 && mine[1].subtitle == "C")
        #expect(stub.requests.first?.path == "/api/requests/mine")

        let kid = try APIClient.decoder.decode(Me.self, from: Data(#"{"id":2,"name":"K","avatar":"","hasPassword":false,"isAdmin":false,"isKid":true,"maxRating":"12+","remote":false,"canRequest":true,"requests":false}"#.utf8))
        #expect(kid.canRequest && kid.isKid)
        // an older server, or a profile that cannot ask: none
        let old = try APIClient.decoder.decode(Me.self, from: Data(#"{"id":1,"name":"A","avatar":"","hasPassword":true,"isAdmin":true,"isKid":false,"remote":false}"#.utf8))
        #expect(!old.canRequest)
        let again = try APIClient.decoder.decode(Me.self, from: JSONEncoder().encode(kid))
        #expect(again == kid)

        let page = try APIClient.decoder.decode(TitleInfo.self, from: Data(#"""
        {"tmdbId":603,"kind":"movie","title":"Матрица","inLibrary":false,"libraryItemId":null,
         "kidRequest":{"key":"tmdb:603","allowed":true,"request":{"id":3,"key":"tmdb:603","kind":"movie","title":"Матрица","status":"pending"}}}
        """#.utf8))
        #expect(page.kidRequest?.request?.status == .pending && page.kidRequest?.allowed == true)
        let adult = try APIClient.decoder.decode(TitleInfo.self, from: Data(#"{"tmdbId":1,"kind":"movie","title":"A"}"#.utf8))
        #expect(adult.kidRequest == nil)
    }
}
