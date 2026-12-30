import Foundation
import Testing
@testable import VaultCore

/// A client on a unique stub host (Bearer "tok").
private func client(_ handler: @escaping @Sendable (Stub.Seen) -> Stub.Outcome) -> (APIClient, Stub) {
    let host = Stub.host()
    let base = URL(string: "http://\(host):8420")!
    let stub = Stub(handler)
    Stub.register(stub, host: host)
    let resolver = AddressResolver(addresses: [base], probe: { _ in nil })
    return (APIClient(resolver: resolver, token: "tok", session: Stub.session(), plainSession: Stub.session()), stub)
}

/// The owner-list contract: `watched` and `thumb` on cards, and
/// `GET /api/items/{id}/trailers` (mocked until the server lands).
@Suite struct TrailersTests {
    static let answer = #"""
    {"trailers":[
      {"name":"Официальный трейлер","site":"YouTube","key":"abc","type":"Trailer","lang":"ru","official":true,"url":"https://www.youtube.com/watch?v=abc"},
      {"name":"Teaser","site":"YouTube","key":"d-E_f","type":"Teaser","lang":"en","official":false},
      {"name":"Odd","site":"YouTube","key":"x","type":"Trailer","url":"http://www.youtube.com/watch?v=x"},
      {"name":"Elsewhere","site":"Vimeo","key":"1","type":"Trailer"}]}
    """#

    @Test func decodeTrailers() throws {
        let list = try APIClient.decoder.decode(TrailerList.self, from: Data(Self.answer.utf8))
        #expect(list.trailers.count == 4)
        let first = list.trailers[0]
        #expect(first.name == "Официальный трейлер" && first.official && first.lang == "ru" && first.type == "Trailer")
        #expect(list.playable.map(\.key) == ["abc", "d-E_f", "x"])
        let empty = try APIClient.decoder.decode(TrailerList.self, from: Data(#"{"trailers":null}"#.utf8))
        #expect(empty.trailers.isEmpty)
    }

    @Test func trailersEndpoint() async throws {
        let answer = Self.answer
        let (api, stub) = client { req in
            switch req.path {
            case "/api/items/1/trailers": .respond(.json(answer))
            case "/api/items/2/trailers": .respond(.json(#"{"trailers":[]}"#))
            case "/api/items/3/trailers": .respond(.json(#"{"error":"Method Not Allowed"}"#, status: 405))
            default: .respond(.json(#"{"error":"Не найдено"}"#, status: 404))
            }
        }
        #expect(try await api.trailers(id: 1).map(\.key) == ["abc", "d-E_f", "x"])
        #expect(try await api.trailers(id: 2).isEmpty)
        // an older server: no button, no error
        #expect(try await api.trailers(id: 3).isEmpty)
        #expect(try await api.trailers(id: 4).isEmpty)
        #expect(stub.requests.allSatisfy { $0.method == "GET" && $0.header("Authorization") == "Bearer tok" })
    }

    @Test func cardWatchedAndThumb() throws {
        let json = #"""
        {"id":9,"kind":"episode","title":"Серия 2","poster":"/api/images/local/4/poster","backdrop":"/api/images/local/4/backdrop",
         "progress":0.3,"seriesId":4,"watched":true,"thumb":"/api/images/frame/9"}
        """#
        let card = try APIClient.decoder.decode(Card.self, from: Data(json.utf8))
        #expect(card.watched && card.thumb == "/api/images/frame/9")
        // omitted when false or empty
        let old = try APIClient.decoder.decode(Card.self, from: Data(#"{"id":1,"kind":"movie","title":"X"}"#.utf8))
        #expect(!old.watched && old.thumb.isEmpty)
        // an episode of a season keeps its thumb inside the card
        let ep = try APIClient.decoder.decode(Episode.self, from: Data(#"{"id":9,"kind":"episode","title":"E","seasonNo":1,"episodeNo":2,"watched":true,"thumb":"/api/images/frame/9"}"#.utf8))
        #expect(ep.thumb == "/api/images/frame/9" && ep.watched && ep.card.watched)
        // survives the offline library's round trip
        let back = try APIClient.decoder.decode(Card.self, from: APIClient.encoder.encode(card))
        #expect(back == card)
    }

    /// Cast photos (`/api/images/cast/<name>`) are server images: resolved
    /// on the server and fetched with the Bearer header like posters.
    @Test func castPhotoGoesToTheServerWithBearer() async throws {
        let (api, stub) = client { _ in .respond(.data(Data([0xFF, 0xD8]), headers: ["Content-Type": "image/jpeg"])) }
        let server = await api.url("/")
        let url = try #require(imageURL(server: server, ref: "/api/images/cast/Some%20Actor"))
        #expect(url.host() == server.host() && url.path() == "/api/images/cast/Some%20Actor")
        _ = try await api.data(from: url)
        #expect(stub.requests.last?.header("Authorization") == "Bearer tok")
    }
}
