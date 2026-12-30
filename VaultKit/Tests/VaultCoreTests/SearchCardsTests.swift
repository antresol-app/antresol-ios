import Foundation
import Testing
@testable import VaultCore

private func client(_ handler: @escaping @Sendable (Stub.Seen) -> Stub.Outcome) -> (APIClient, Stub) {
    let host = Stub.host()
    let base = URL(string: "http://\(host):8420")!
    let stub = Stub(handler)
    Stub.register(stub, host: host)
    let resolver = AddressResolver(addresses: [base], probe: { _ in nil })
    return (APIClient(resolver: resolver, token: "tok", session: Stub.session(), plainSession: Stub.session()), stub)
}

private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
    try APIClient.decoder.decode(T.self, from: Data(json.utf8))
}

/// What the server reads of a query parameter: a «+» is a space, the rest is percent-decoded,
/// and a pair with a bare «;» in it is dropped whole.
private func serverValue(_ name: String, of url: URL) -> String? {
    let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedQuery ?? ""
    let pair = query.split(separator: "&").first { $0.hasPrefix(name + "=") && !$0.contains(";") }
    return pair.flatMap { $0.dropFirst(name.count + 1).replacingOccurrences(of: "+", with: " ").removingPercentEncoding }
}

/// The cards an addon answers a search text with: models and calls.
@Suite struct SearchCardsTests {
    @Test func searchAnswerKeepsTheValidCardsAndDropsEachBrokenOne() throws {
        let url = try #require(Bundle.module.url(forResource: "cards-search", withExtension: "json", subdirectory: "Fixtures"))
        let result = try APIClient.decoder.decode(WaySearchResult.self, from: Data(contentsOf: url))
        let cards = result.cards
        #expect(result.titles.isEmpty)
        try #require(cards.map(\.ref) == ["c-idle", "c-busy", "c-have", "c-error"])
        #expect(cards[0].way == "fetch" && cards[0].label == "Download" && cards[0].detail == "Sample channel · 12:34")
        #expect(cards[0].title.hasPrefix("A very long clip title"))
        #expect(cards[0].poster == "/api/images/local/41/poster" && cards[0].libraryItemId == nil && cards[0].state == nil)
        #expect(cards[1].state == WayState(active: true, fraction: 0.4, text: "Downloading 40%", cancel: true))
        #expect(cards[2].libraryItemId == 42 && cards[2].poster == nil)
        #expect(cards[3].detail == nil && cards[3].state == WayState(active: false, text: "This clip is not available"))
        #expect(cards.map(\.id) == cards.map(\.ref))
    }

    @Test func anAnswerWithoutCardsIsTheOldShape() throws {
        let old = try decode(WaySearchResult.self, #"{"titles":[{"kind":"movie","tmdbId":603,"title":"Sample Film"}]}"#)
        #expect(old.titles.map(\.title) == ["Sample Film"] && old.cards.isEmpty)
        for json in [#"{"titles":[],"cards":null}"#, #"{"titles":[],"cards":{}}"#, "{}"] {
            let result = try decode(WaySearchResult.self, json)
            #expect(result.titles.isEmpty && result.cards.isEmpty, "\(json)")
        }
        // an id that is no id is none; a state this app cannot read is none, and the card stays
        let odd = try decode(WaySearchResult.self, #"""
        {"cards":[{"ref":"a","way":"w","label":" Go ","title":" One ","libraryItemId":0,"state":"x","detail":"","poster":""},
                  {"ref":"b","way":"w","label":"Go","title":"Two","libraryItemId":-3},
                  {"ref":" ","way":"w","label":"Go","title":"Blank ref"},
                  {"ref":"c","way":"","label":"Go","title":"Blank way"},
                  {"ref":"d","way":"w","label":"Go","title":"  "}]}
        """#)
        try #require(odd.cards.map(\.ref) == ["a", "b"])
        #expect(odd.cards[0].libraryItemId == nil && odd.cards[0].state == nil && odd.cards[0].detail == nil && odd.cards[0].poster == nil)
        #expect(odd.cards[0].label == "Go" && odd.cards[0].title == "One" && odd.cards[1].libraryItemId == nil)
    }

    @Test func aBookCardSaysWhichPageOpensItAndTheShapeOfItsCover() throws {
        let result = try decode(WaySearchResult.self, #"""
        {"titles":[],"cards":[
          {"ref":"b1","way":"keep","label":"Добавить","title":"Преступление и наказание","detail":"Фёдор Достоевский · 1866",
           "poster":"https://covers.test/b1.jpg","art":"portrait","libraryItemId":41,"libraryKind":"book"},
          {"ref":"a1","way":"keep","label":"Добавить","title":"Album","art":"square","libraryItemId":7,"libraryKind":"album"},
          {"ref":"o1","way":"keep","label":"Go","title":"Odd","art":"","libraryKind":"","libraryItemId":3},
          {"ref":"x1","way":"keep","label":"Go","title":"Wrong types","art":5,"libraryKind":["book"]}]}
        """#)
        try #require(result.cards.map(\.ref) == ["b1", "a1", "o1", "x1"])
        let book = result.cards[0]
        #expect(book.libraryItemId == 41 && book.libraryKind == "book" && book.art == "portrait")
        #expect(book.poster == "https://covers.test/b1.jpg" && book.detail == "Фёдор Достоевский · 1866")
        #expect(result.cards[1].libraryKind == "album" && result.cards[1].art == "square")
        // an empty or unreadable value is none, and the card stays
        #expect(result.cards[2].libraryKind == nil && result.cards[2].art == nil && result.cards[2].libraryItemId == 3)
        #expect(result.cards[3].libraryKind == nil && result.cards[3].art == nil)
        // a card of an older addon has neither
        let old = try decode(SearchCard.self, #"{"ref":"r","way":"w","label":"Go","title":"T","libraryItemId":42}"#)
        #expect(old.libraryItemId == 42 && old.libraryKind == nil && old.art == nil)
    }

    @Test func theKindIsAskedOnlyWhenGiven() async throws {
        let (api, stub) = client { _ in .respond(.json(#"{"titles":[],"cards":[]}"#)) }
        _ = try await api.waySearch(addon: "alpha", query: "преступление")
        _ = try await api.waySearch(addon: "alpha", query: "преступление", kind: "book,audiobook")
        _ = try await api.waySearch(addon: "alpha", query: "преступление", kind: "")
        let seen = stub.requests
        try #require(seen.count == 3)
        let items = seen.map { URLComponents(url: $0.url, resolvingAgainstBaseURL: false)?.queryItems ?? [] }
        #expect(items[0] == [URLQueryItem(name: "q", value: "преступление")])
        #expect(items[1] == [URLQueryItem(name: "q", value: "преступление"), URLQueryItem(name: "kind", value: "book,audiobook")])
        #expect(serverValue("kind", of: seen[1].url) == "book,audiobook")
        #expect(items[2] == [URLQueryItem(name: "q", value: "преступление")])
    }

    @Test func stateCarriesTheReadyItem() throws {
        let ready = try decode(WayStateAnswer.self, #"{"ways":{"fetch":{"active":false,"libraryItemId":43}}}"#).ways
        #expect(ready["fetch"]?.libraryItemId == 43 && ready["fetch"]?.active == false)
        let none = try decode(WayStateAnswer.self, #"{"ways":{"a":{"active":false,"libraryItemId":0},"b":{"libraryItemId":"x"}}}"#).ways
        #expect(none["a"] == .idle && none["b"] == .idle)
    }

    @Test func cardCallsCarryWayAndRefOnly() async throws {
        let ref = "r&1+2#3;4"
        let (api, stub) = client { req in
            switch req.path {
            case "/api/addons/alpha/x/app/step":
                return .respond(.json(#"{"title":"Quality","rows":[{"ref":"c-idle:1080","label":"1080p","final":true}]}"#))
            case "/api/addons/alpha/x/app/run": return .respond(.json(#"{"done":"Download started"}"#))
            case "/api/addons/alpha/x/app/cancel": return .respond(.json(#"{"done":"Cancelled"}"#))
            default: return .respond(.json(#"{"ways":{"fetch":{"active":true,"fraction":0.7,"text":"Downloading 70%","cancel":true}}}"#))
            }
        }
        let call = CardCall(way: "fetch", ref: ref)
        #expect(try await api.cardStep(addon: "alpha", call).rows.map(\.ref) == ["c-idle:1080"])
        #expect(try await api.cardRun(addon: "alpha", call) == .done("Download started"))
        #expect(try await api.cardCancel(addon: "alpha", call) == "Cancelled")
        let states = try await api.cardState(addon: "alpha", ref: ref)
        #expect(states["fetch"] == WayState(active: true, fraction: 0.7, text: "Downloading 70%", cancel: true))
        let seen = stub.requests
        try #require(seen.count == 4)
        for request in seen.prefix(3) {
            let data = try #require(request.body)
            let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: String])
            #expect(request.method == "POST" && body == ["way": "fetch", "ref": ref], "\(request.path)")
        }
        #expect(seen[3].method == "GET" && seen[3].path == "/api/addons/alpha/x/app/state")
        #expect(serverValue("ref", of: seen[3].url) == ref)
        #expect(URLComponents(url: seen[3].url, resolvingAgainstBaseURL: false)?.queryItems?.map(\.name) == ["ref"])
        // an addon id that is no path segment is asked nothing
        await #expect(throws: APIError.notFound(nil)) { try await api.cardState(addon: "a/b", ref: ref) }
        await #expect(throws: APIError.notFound(nil)) { try await api.cardRun(addon: "a/b", call) }
        #expect(stub.requests.count == 4)
    }

    @Test func theQueryIsEncodedWhole() async throws {
        let hostile = "https://example.com/v?x=1&y=a+b%20#t=5 мир"
        // a «;» too: the server refuses a parameter that has a bare one
        let semicolon = "https://example.com/v;p=1?x=a;b"
        let long = hostile + String(repeating: "a+&%#;=я?/", count: 200)
        #expect(long.count == hostile.count + 2000)
        let (api, stub) = client { _ in .respond(.json(#"{"titles":[]}"#)) }
        _ = try await api.waySearch(addon: "alpha", query: hostile)
        _ = try await api.waySearch(addon: "alpha", query: long)
        _ = try await api.waySearch(addon: "alpha", query: semicolon)
        let seen = stub.requests
        try #require(seen.count == 3)
        for (request, query) in zip(seen, [hostile, long, semicolon]) {
            let encoded = try #require(URLComponents(url: request.url, resolvingAgainstBaseURL: false)?.percentEncodedQuery)
            #expect(!encoded.contains("+") && !encoded.contains("&") && !encoded.contains(";") && request.url.fragment == nil)
            #expect(serverValue("q", of: request.url) == query)
        }
        for request in seen.prefix(2) {
            let encoded = URLComponents(url: request.url, resolvingAgainstBaseURL: false)?.percentEncodedQuery ?? ""
            #expect(encoded.contains("%2B") && encoded.contains("%26") && encoded.contains("%23") && encoded.contains("%2520"))
        }
        #expect(URLComponents(url: seen[2].url, resolvingAgainstBaseURL: false)?.percentEncodedQuery?.contains("%3B") == true)
    }
}
