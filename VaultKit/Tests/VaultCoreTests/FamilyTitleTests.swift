import Foundation
import Testing
@testable import VaultCore

private func client(_ handler: @escaping @Sendable (Stub.Seen) -> Stub.Outcome) -> (APIClient, Stub) {
    let host = Stub.host()
    let stub = Stub(handler)
    Stub.register(stub, host: host)
    let resolver = AddressResolver(addresses: [URL(string: "http://\(host):8420")!], probe: { _ in nil })
    return (APIClient(resolver: resolver, token: "tok", session: Stub.session(), plainSession: Stub.session()), stub)
}

/// «Семья» of a movie or show the library does not have: where the others stopped in the addons' histories
/// (`GET /api/title/{kind}/{tmdbId}/family`), and taking one place over (`POST /api/title/{kind}/{tmdbId}/adopt`).
@Suite struct FamilyTitleTests {
    static let answer = #"""
    {"members":[
      {"userId":2,"name":"Anna","avatar":"grad-3","isKid":false,"itemId":0,"addonId":"alpha","positionMs":2040000,"durationMs":6600000,
       "fraction":0.31,"finished":false,"updatedAt":"2026-12-06T10:00:00Z"},
      {"userId":3,"name":"Boris","avatar":"grad-4","isKid":false,"itemId":0,"addonId":"alpha","positionMs":0,"season":1,"episode":3,"next":true},
      {"userId":4,"name":"Kid","itemId":0,"addonId":"alpha","positionMs":5400000,"finished":true}
    ]}
    """#

    @Test func theFamilyOfATitleOffTheLibrary() async throws {
        let body = Self.answer
        let (api, stub) = client { _ in .respond(.json(body)) }
        let list = try await api.titleFamily(kind: "movie", tmdbId: 9001)
        #expect(list.map(\.name) == ["Anna", "Boris", "Kid"])
        #expect(list.allSatisfy { $0.itemId == 0 && $0.addonId == "alpha" })
        let seen = try #require(stub.requests.first)
        #expect(seen.method == "GET" && seen.path == "/api/title/movie/9001/family")
        // only a started, unfinished place an addon has is one to continue from
        #expect(list.map(\.continuesTitle) == [true, false, false])
        #expect(!FamilyMember(userId: 5, name: "E", itemId: 0, positionMs: 60_000).continuesTitle)
    }

    @Test func anOlderCoreOrATitleOverTheLimitListsNobody() async throws {
        for status in [404, 405, 400] {
            let (api, _) = client { _ in .respond(.json(#"{"error":"Не найдено"}"#, status: status)) }
            #expect(try await api.titleFamily(kind: "series", tmdbId: 9002).isEmpty, "\(status)")
        }
        let (kid, _) = client { _ in .respond(.json(#"{"members":[]}"#)) }
        #expect(try await kid.titleFamily(kind: "series", tmdbId: 9002).isEmpty)
        // a server that does not answer is an error, not «nobody»
        let (down, _) = client { _ in .respond(.json(#"{"error":"boom"}"#, status: 502)) }
        await #expect(throws: (any Error).self) { _ = try await down.titleFamily(kind: "movie", tmdbId: 9001) }
    }

    @Test func nothingButAMovieOrASeriesReachesAURL() async throws {
        let (api, stub) = client { _ in .respond(.json(Self.answer)) }
        #expect(try await api.titleFamily(kind: "album", tmdbId: 9001).isEmpty)
        #expect(try await api.titleFamily(kind: "movie", tmdbId: 0).isEmpty)
        await #expect(throws: (any Error).self) { try await api.adoptTitle(kind: "../x", tmdbId: 1, userId: 2, addonId: "alpha") }
        #expect(stub.requests.isEmpty)
    }

    @Test func adoptTakesTheirPlaceWithTheAddonThatHasIt() async throws {
        let (api, stub) = client { _ in .respond(.json("", status: 204)) }
        try await api.adoptTitle(kind: "series", tmdbId: 9002, userId: 2, addonId: "alpha")
        let seen = try #require(stub.requests.first)
        #expect(stub.requests.count == 1 && seen.method == "POST" && seen.path == "/api/title/series/9002/adopt")
        let body = try #require(seen.body.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] })
        #expect(body.count == 2 && body["userId"] as? Int == 2 && body["addonId"] as? String == "alpha")
    }

    @Test func anAddonsRefusalKeepsItsWords() async throws {
        let (api, _) = client { _ in .respond(.json(#"{"error":"Серия недоступна"}"#, status: 409)) }
        do {
            try await api.adoptTitle(kind: "series", tmdbId: 9002, userId: 2, addonId: "alpha")
            Issue.record("a refusal is an error")
        } catch let error as APIError {
            #expect(error.message == "Серия недоступна")
        }
    }

    /// A member with no place any more (404: finished, or went elsewhere) is no error for a card's start: the run goes on
    /// from this profile's own record. A refusal (409) stops it.
    @Test func takePlaceOfAGoneMemberGoesOnButARefusalStops() async throws {
        let start = OnlineStart(addonId: "alpha", target: WayTarget(kind: "series", tmdbId: 9002), adoptFrom: 2)
        let (gone, _) = client { _ in .respond(.json(#"{"error":"Не найдено"}"#, status: 404)) }
        try await gone.takePlace(of: start)
        let (refused, _) = client { _ in .respond(.json(#"{"error":"Нет"}"#, status: 409)) }
        await #expect(throws: (any Error).self) { try await refused.takePlace(of: start) }
        // no member: nothing is asked
        let (none, stub) = client { _ in .respond(.json("", status: 204)) }
        try await none.takePlace(of: OnlineStart(addonId: "alpha", target: start.target))
        #expect(stub.requests.isEmpty)
    }
}
