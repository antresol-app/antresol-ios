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

@Suite struct LibraryDecodingTests {
    @Test func decodeHome() throws {
        let home = try APIClient.decoder.decode(Home.self, from: try fixture("home"))
        #expect(!home.hero.isEmpty)
        #expect(home.hero.allSatisfy { !$0.backdrop.isEmpty })
        #expect(home.shelves.map(\.id).prefix(2) == ["continue", "recently-played"])
        let filled = home.shelves.filter { !$0.cards.isEmpty }
        #expect(filled.count >= 3)
        let cont = try #require(home.shelves.first { $0.id == "continue" })
        #expect(cont.cards.contains { $0.progress > 0 })
        #expect(home.shelves.allSatisfy { !$0.title.isEmpty })
    }

    @Test func decodeItemsPage() throws {
        let page = try APIClient.decoder.decode(ItemsPage.self, from: try fixture("items-movies"))
        #expect(page.total == 3)
        #expect(page.items.count == 3)
        #expect(page.items.allSatisfy { $0.kind == "movie" && $0.year != nil })
    }

    @Test func decodeItemMovie() throws {
        let item = try APIClient.decoder.decode(ItemDetail.self, from: try fixture("item-movie"))
        #expect(item.title == "Fixture One")
        #expect(item.kind == "movie")
        #expect(!item.overview.isEmpty)
        #expect(item.progress > 0)
        #expect(item.actions.play)
        #expect(item.actions.toDevice)
        let file = try #require(item.files.first)
        #expect(file.durationMs ?? 0 > 0)
        #expect(file.audio.count == 1)
        #expect(file.subs.contains { $0.external && $0.lang == "ru" && $0.url != nil })
        #expect(item.seasons.isEmpty)
        #expect(item.next == nil)
    }

    @Test func decodeItemSeries() throws {
        let item = try APIClient.decoder.decode(ItemDetail.self, from: try fixture("item-series"))
        #expect(item.title == "Fixture Show")
        #expect(item.kind == "series")
        let season = try #require(item.seasons.first)
        #expect(season.number == 1)
        #expect(season.episodes.count == 2)
        #expect(season.episodes[0].watched)
        #expect(season.episodes[0].seriesId == item.id)
        let next = try #require(item.next)
        #expect(next.seasonNo == 1)
        #expect(next.episodeNo == 2)
        #expect(next.durationMs ?? 0 > 0)
    }

    @Test func decodeSearch() throws {
        let result = try APIClient.decoder.decode(SearchResult.self, from: try fixture("search"))
        #expect(result.library.count >= 1)
        #expect(result.albums.contains { $0.title == "Fixture Album" })
        #expect(!result.isEmpty)
    }

    @Test func decodeTrackDTO() throws {
        let json = #"{"id":1,"title":"One","artist":"A","artistId":2,"albumId":3,"album":"B","discNo":1,"trackNo":1,"durationMs":5000,"fileId":4,"lossless":false,"hasLyrics":false,"cover":"","starred":false,"cue":false}"#
        let t = try APIClient.decoder.decode(TrackDTO.self, from: Data(json.utf8))
        #expect(t.fileId == 4)
        #expect(t.cover == nil)
    }

    @Test func nullArraysDecodeEmpty() throws {
        // Go writes a nil slice as null
        let json = #"{"library":null,"artists":[],"albums":null,"songs":null,"books":[],"audiobooks":[],"comics":null}"#
        let r = try APIClient.decoder.decode(SearchResult.self, from: Data(json.utf8))
        #expect(r.isEmpty)
    }

    @Test func libraryEndpoints() async throws {
        let home = try fixture("home"), items = try fixture("items-movies"), item = try fixture("item-movie"), search = try fixture("search")
        let (api, stub) = client { req in
            switch (req.method, req.path) {
            case ("GET", "/api/home"): .respond(.data(home))
            case ("GET", "/api/items"): .respond(.data(items))
            case ("GET", "/api/items/1"): .respond(.data(item))
            case ("GET", "/api/search"): .respond(.data(search))
            case ("POST", "/api/watchlist/1"), ("DELETE", "/api/watchlist/1"), ("POST", "/api/items/1/watched"): .respond(.init(status: 204))
            default: .respond(.json(#"{"error":"Не найдено"}"#, status: 404))
            }
        }
        _ = try await api.home()
        let page = try await api.items(kind: "movie", sort: .title, limit: 100, offset: 100)
        #expect(page.total == 3)
        _ = try await api.item(id: 1)
        _ = try await api.search("Fixture Альбом")
        try await api.setWatchlist(id: 1, on: true)
        try await api.setWatchlist(id: 1, on: false)
        try await api.setWatched(id: 1, watched: true)

        let seen = stub.requests
        let q = try #require(seen.first { $0.path == "/api/items" }).url
        let comps = URLComponents(url: q, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(comps.first { $0.name == "kind" }?.value == "movie")
        #expect(comps.first { $0.name == "sort" }?.value == "title")
        #expect(comps.first { $0.name == "limit" }?.value == "100")
        #expect(comps.first { $0.name == "offset" }?.value == "100")
        let s = try #require(seen.first { $0.path == "/api/search" }).url
        #expect(URLComponents(url: s, resolvingAgainstBaseURL: false)?.queryItems?.first?.value == "Fixture Альбом")
        #expect(seen.contains { $0.method == "POST" && $0.path == "/api/watchlist/1" })
        #expect(seen.contains { $0.method == "DELETE" && $0.path == "/api/watchlist/1" })
        let watched = try #require(seen.first { $0.path == "/api/items/1/watched" })
        #expect(watched.header("Content-Type") == "application/json")
        let body = try #require(watched.body)
        // no time: the server stamps the mark with its own now
        #expect((try JSONSerialization.jsonObject(with: body) as? [String: Bool]) == ["watched": true])
        #expect(seen.allSatisfy { $0.header("Authorization") == "Bearer tok" })
    }

    /// `/api/items/{id}/related` of a full server: the app keeps the
    /// library's cards (a TMDB title it lacks has id 0, onServer false),
    /// and a collection that is only the title itself is no row.
    @Test func decodeRelated() throws {
        let json = #"""
        {"similar":[{"id":7,"kind":"movie","title":"Pulp","subtitle":"","poster":"","backdrop":"","logo":"","progress":0,"onServer":true,"watched":true},
                    {"id":0,"kind":"movie","title":"Star Wars","subtitle":"","year":1977,"poster":"https://image.test/sw.jpg","backdrop":"","logo":"","progress":0,"onServer":false,"tmdbKind":"movie","tmdbId":11}],
         "collection":{"id":2344,"name":"Матрица","parts":[
           {"id":5,"kind":"movie","title":"Матрица","subtitle":"","progress":0,"onServer":true},
           {"id":0,"kind":"movie","title":"Революция","subtitle":"","progress":0,"onServer":false,"tmdbId":605}]}}
        """#
        let rows = try APIClient.decoder.decode(RelatedRows.self, from: Data(json.utf8))
        #expect(rows.similar.count == 2 && rows.similar[0].watched && !rows.similar[1].onServer)
        #expect(rows.collection?.parts.count == 2)
        let shown = rows.libraryOnly(itemId: 5)
        #expect(shown.similar.map(\.id) == [7])
        #expect(shown.collection == nil)
        // a part besides the title keeps the row
        var more = rows
        more.collection?.parts.append(Card(id: 6, kind: "movie", title: "Перезагрузка", watched: true))
        #expect(more.libraryOnly(itemId: 5).collection?.parts.map(\.id) == [5, 6])
        // empty and older servers' cards
        let empty = try APIClient.decoder.decode(RelatedRows.self, from: Data(#"{"similar":[],"collection":null}"#.utf8))
        #expect(empty.similar.isEmpty && empty.collection == nil)
        let old = try APIClient.decoder.decode(Card.self, from: Data(#"{"id":1,"kind":"movie","title":"X"}"#.utf8))
        #expect(old.onServer && !old.watched && old.inLibrary)
    }

    /// A title page off the library draws the title's `logo` when the server sends one, else its words.
    @Test func titlePageKeepsItsLogoWhenThereIsOne() throws {
        let with = try APIClient.decoder.decode(TitleInfo.self, from: Data(#"{"tmdbId":9,"kind":"movie","title":"A","logo":"/api/images/tmdb/l.png"}"#.utf8))
        #expect(with.logo == "/api/images/tmdb/l.png")
        #expect(ItemDetail(title: with).card.logo == "/api/images/tmdb/l.png")
        for json in [#"{"tmdbId":9,"kind":"movie","title":"A"}"#, #"{"tmdbId":9,"kind":"movie","title":"A","logo":null}"#] {
            let none = try APIClient.decoder.decode(TitleInfo.self, from: Data(json.utf8))
            #expect(none.logo.isEmpty && ItemDetail(title: none).card.logo.isEmpty)
        }
    }
}
