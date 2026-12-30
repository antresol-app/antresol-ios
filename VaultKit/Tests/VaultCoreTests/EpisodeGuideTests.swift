import Foundation
import Testing
@testable import VaultCore

/// The answer of GET /api/tracking/series/{tmdbId}/episodes as
/// internal/api/tracking_handlers.go trackingEpisodes writes it: S1E1–E2 in
/// the library (items 11, 12), S1E3 aired with other sources only, S1E4
/// with none, S1E5 still to air, and a special only the library has.
private let guideJSON = #"""
{"title":{"kind":"series","tmdbId":1399,"name":"Fixture Show","poster":"/api/images/4/poster","status":"Returning Series","itemId":4},
 "episodes":[
  {"season":1,"number":1,"name":"Pilot","airDate":"2026-10-01","watched":true,"new":false,
   "sources":[{"kind":"library","ref":"item:11","quality":"1080p","labels":[],"firstSeen":"2026-10-02T10:00:00Z","meta":{"itemId":11,"fileId":21}}]},
  {"season":1,"number":2,"name":"Episode 2","airDate":"2026-10-08","watched":false,"positionSec":600,"new":false,
   "sources":[{"kind":"library","ref":"item:12","labels":[],"firstSeen":"2026-10-09T10:00:00Z","meta":{"itemId":12}},
              {"kind":"x-other","ref":"x","provider":"p","labels":["RU"],"firstSeen":"2026-10-09T10:00:00Z","meta":{"providerId":"p","voice":"v"}}]},
  {"season":1,"number":3,"name":"Third","airDate":"2026-10-15","watched":false,"new":true,
   "sources":[{"kind":"x-other","ref":"t","labels":[],"firstSeen":"2026-10-16T10:00:00Z","meta":{"sourceId":"s"}}]},
  {"season":1,"number":4,"name":"","airDate":"2026-11-14","watched":false,"new":false,"sources":[]},
  {"season":1,"number":5,"name":"Finale","airDate":"2026-11-21","watched":false,"new":false,"sources":[]},
  {"season":0,"number":1,"name":"Special","airDate":"","watched":false,"new":false,
   "sources":[{"kind":"library","ref":"item:30","labels":[],"firstSeen":"2026-10-02T10:00:00Z","meta":{"itemId":30}}]}
 ]}
"""#

private func ep(_ id: Int64, season: Int, number: Int, watched: Bool = false) -> Episode {
    Episode(card: Card(id: id, kind: "episode", title: "Episode \(number)"), seasonNo: season, episodeNo: number, watched: watched)
}

private let library = [
    Season(id: 5, number: 1, title: "Season 1", episodes: [ep(11, season: 1, number: 1, watched: true), ep(12, season: 1, number: 2)]),
    Season(id: 6, number: 0, title: "Specials", episodes: [ep(30, season: 0, number: 1)]),
]

private func guide() throws -> TitleEpisodes {
    try APIClient.decoder.decode(TitleEpisodes.self, from: Data(guideJSON.utf8))
}

/// A client on a unique stub host (Bearer "tok").
private func client(_ handler: @escaping @Sendable (Stub.Seen) -> Stub.Outcome) -> APIClient {
    let host = Stub.host()
    let base = URL(string: "http://\(host):8420")!
    Stub.register(Stub(handler), host: host)
    let resolver = AddressResolver(addresses: [base], probe: { _ in nil })
    return APIClient(resolver: resolver, token: "tok", session: Stub.session(), plainSession: Stub.session())
}

@Suite struct EpisodeGuideTests {
    @Test func decodesTheAnswerKeepingOnlyLibraryCopies() throws {
        let g = try guide()
        #expect(g.itemId == 4)
        #expect(g.episodes.count == 6)
        let first = g.episodes[0]
        #expect(first.season == 1 && first.number == 1 && first.name == "Pilot" && first.airDate == "2026-10-01" && first.watched)
        #expect(first.library == [TitleEpisodes.LibraryCopy(itemId: 11, fileId: 21)])
        #expect(g.episodes[1].positionSec == 600)
        #expect(g.episodes[1].library == [TitleEpisodes.LibraryCopy(itemId: 12)])
        #expect(g.episodes[2].library.isEmpty)
        #expect(g.episodes[5].airDate.isEmpty)
    }

    @Test func decodesSparseRows() throws {
        let g = try APIClient.decoder.decode(TitleEpisodes.self, from: Data(#"{"episodes":[{"season":2,"number":1}]}"#.utf8))
        #expect(g.itemId == nil)
        #expect(g.episodes == [TitleEpisodes.Entry(season: 2, number: 1)])
        #expect(g.episodes[0].new == false)
    }

    // The server sends each episode's own picture (`still`, an absolute URL); a row without
    // one (or with a malformed one) has none.
    @Test func decodesTheEpisodeStill() throws {
        let json = #"{"episodes":[{"season":1,"number":1,"still":"https://image.example/w300/a.jpg"},{"season":1,"number":2},{"season":1,"number":3,"still":7}]}"#
        let g = try APIClient.decoder.decode(TitleEpisodes.self, from: Data(json.utf8))
        #expect(g.episodes.map(\.still) == ["https://image.example/w300/a.jpg", "", ""])
        let seasons = EpisodeGuide.seasons(guide: g, library: [], today: "2026-11-21")
        #expect(seasons[0].episodes.map(\.still) == ["https://image.example/w300/a.jpg", "", ""])
    }

    @Test func decodesTheNewFlag() throws {
        let g = try APIClient.decoder.decode(TitleEpisodes.self, from: Data(#"{"episodes":[{"season":1,"number":1,"new":true},{"season":1,"number":2}]}"#.utf8))
        #expect(g.episodes.map(\.new) == [true, false])
    }

    @Test func states() throws {
        let seasons = EpisodeGuide.seasons(guide: try guide(), library: library, today: "2026-11-14")
        #expect(seasons.map(\.number) == [1, 0])
        #expect(seasons[0].season?.id == 5 && seasons[1].season?.id == 6)
        let s1 = seasons[0].episodes
        #expect(s1.map(\.number) == [1, 2, 3, 4, 5])
        #expect(s1.map(\.state) == [.inLibrary, .inLibrary, .missing, .missing, .upcoming])
        // a library row plays its item and keeps the library's tile
        #expect(s1[0].itemId == 11 && s1[0].episode?.id == 11 && s1[0].playable && s1[0].watched)
        #expect(s1[1].itemId == 12 && s1[1].positionSec == 600)
        // aired today, or aired without a copy: shown, not playable
        #expect(s1[2].itemId == nil && !s1[2].playable)
        #expect(!s1[3].playable)
        #expect(!s1[4].playable && s1[4].airDate == "2026-11-21")
        #expect(seasons[1].episodes.map(\.state) == [.inLibrary])
        #expect(EpisodeGuide.hasGaps(seasons))
    }

    @Test func upcomingDependsOnToday() throws {
        let later = EpisodeGuide.seasons(guide: try guide(), library: library, today: "2026-11-21")
        #expect(later[0].episodes[4].state == .missing)
    }

    @Test func fallbackIsTheLibraryList() throws {
        let plain = EpisodeGuide.seasons(library: library)
        #expect(plain.map(\.number) == [1, 0])
        #expect(plain[0].episodes.map(\.state) == [.inLibrary, .inLibrary])
        #expect(plain[0].episodes.map(\.itemId) == [11, 12])
        #expect(!EpisodeGuide.hasGaps(plain))
        #expect(EpisodeGuide.seasons(guide: nil, library: library, today: "2026-11-14") == plain)
        #expect(EpisodeGuide.seasons(guide: TitleEpisodes(episodes: []), library: library, today: "2026-11-14") == plain)
    }

    /// The guide's sources lag behind a scan: a library episode it has no
    /// copy for still plays, in its place, and one it lacks is added.
    @Test func libraryEpisodesTheGuideMissesStay() throws {
        let g = TitleEpisodes(itemId: 4, episodes: [
            TitleEpisodes.Entry(season: 1, number: 1, name: "Pilot", airDate: "2026-10-01"),
            TitleEpisodes.Entry(season: 1, number: 3, name: "Third", airDate: "2026-10-15"),
        ])
        let seasons = EpisodeGuide.seasons(guide: g, library: library, today: "2026-11-14")
        let s1 = try #require(seasons.first { $0.number == 1 }).episodes
        #expect(s1.map(\.number) == [1, 2, 3])
        #expect(s1.map(\.state) == [.inLibrary, .inLibrary, .missing])
        #expect(s1[0].name == "Pilot" && s1[0].itemId == 11 && s1[0].watched)
        #expect(s1[1].itemId == 12)
        #expect(seasons.first { $0.number == 0 }?.episodes.map(\.itemId) == [30])
    }

    /// A season the library has none of: shown, with no library season (no season download).
    @Test func seasonOnlyTheGuideHas() throws {
        let g = TitleEpisodes(episodes: [TitleEpisodes.Entry(season: 2, number: 1, airDate: "2026-12-01")])
        let seasons = EpisodeGuide.seasons(guide: g, library: library, today: "2026-11-14")
        #expect(seasons.map(\.number) == [1, 2, 0])
        let s2 = try #require(seasons.first { $0.number == 2 })
        #expect(s2.season == nil && s2.episodes.map(\.state) == [.upcoming])
    }

    @Test func dates() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/Moscow")!
        let now = Date(timeIntervalSince1970: 1_794_000_000) // 2026-11-07 ~ 00:20 Moscow
        #expect(EpisodeGuide.today(now, calendar: cal) == "2026-11-07")
        let d = EpisodeGuide.date("2026-11-21", calendar: cal)
        #expect(d.map { cal.dateComponents([.year, .month, .day], from: $0) } == DateComponents(year: 2026, month: 11, day: 21))
        #expect(EpisodeGuide.date("", calendar: cal) == nil)
    }

    @Test func endpointAndFallbacks() async throws {
        let api = client { req in
            switch req.path {
            case "/api/tracking/series/1399/episodes": .respond(.json(guideJSON))
            case "/api/tracking/series/2/episodes": .respond(.json(#"{"error":"Не найдено"}"#, status: 404))
            case "/api/tracking/series/3/episodes": .respond(.json("{}", status: 405))
            default: .respond(.json(#"{"error":"boom"}"#, status: 500))
            }
        }
        #expect(try await api.seriesEpisodes(tmdbId: 1399)?.episodes.count == 6)
        #expect(try await api.seriesEpisodes(tmdbId: 2) == nil)
        #expect(try await api.seriesEpisodes(tmdbId: 3) == nil)
        await #expect(throws: APIError.self) { try await api.seriesEpisodes(tmdbId: 4) }
    }
}
