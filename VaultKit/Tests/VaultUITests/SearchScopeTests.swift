import Foundation
import Testing
import VaultCore
@testable import VaultUI

@MainActor
@Suite struct SearchScopeTests {
    @Test func scopeFollowsTheSection() {
        #expect(SearchScope(tab: .video) == .all)
        #expect(SearchScope(tab: .music) == .music)
        #expect(SearchScope(tab: .books) == .books)
        #expect(SearchScope(tab: .home) == .all)
    }

    @Test func narrowsTheAnswer() {
        let r = SearchResult(library: [Card(id: 1, kind: "movie", title: "A"), Card(id: 2, kind: "series", title: "B")],
                             albums: [Card(id: 3, kind: "album", title: "C")],
                             audiobooks: [Card(id: 4, kind: "audiobook", title: "D")])
        #expect(SearchScope.movies.narrow(r).library.map(\.id) == [1])
        #expect(SearchScope.series.narrow(r).library.map(\.id) == [2])
        #expect(SearchScope.music.narrow(r).albums.count == 1 && SearchScope.music.narrow(r).library.isEmpty)
        #expect(SearchScope.books.narrow(r).audiobooks.count == 1)
        #expect(SearchScope.all.narrow(r) == r)
    }

    @Test func recentSearchesDedupeAndCap() {
        var list: [String] = []
        for q in ["a1", "b2", "A1", "x"] { list = RecentSearches.adding(q, to: list) }
        #expect(list == ["A1", "b2"])
        #expect(RecentSearches.adding("  дюна ", to: ["b2"]) == ["дюна", "b2"])
    }

    @Test func cardDecodesBadges() throws {
        let json = #"{"id":1,"kind":"album","title":"T","subtitle":"","poster":"","backdrop":"","logo":"","progress":0,"onServer":true,"badges":["FLAC 24/96"]}"#
        let c = try JSONDecoder().decode(Card.self, from: Data(json.utf8))
        #expect(c.badges == ["FLAC 24/96"])
        let old = try JSONDecoder().decode(Card.self, from: Data(#"{"id":1,"kind":"movie","title":"T"}"#.utf8))
        #expect(old.badges.isEmpty)
    }
}
