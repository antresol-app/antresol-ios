import Foundation
import Testing
import VaultCore
@testable import VaultUI

@MainActor
@Suite(.serialized, .mediaCenter) struct MediaIntentTests {
    private let car = CarCatalogTests()

    private func server() throws -> FakeServer {
        let server = try car.server()
        func card(_ id: Int64, _ kind: String, _ title: String, _ subtitle: String = "") -> Card {
            var c = Card(id: id, kind: kind, title: title)
            c.subtitle = subtitle
            return c
        }
        server.route("GET /api/search", body: try APIClient.encoder.encode(SearchResult(
            artists: [card(8, "artist", "Fixture Artist")], albums: [card(9, "album", "Fixture Album", "Fixture Artist")],
            audiobooks: [card(30, "audiobook", "Book", "Author")])))
        server.route("GET /api/music/playlists/5", body: try APIClient.encoder.encode(
            PlaylistDetail(playlist: PlaylistDTO(id: 5, name: "Road"), tracks: [TrackDTO(id: 11, title: "Two")])))
        return server
    }

    private func tracks() throws -> [TrackDTO] {
        try APIClient.decoder.decode(AlbumDetail.self, from: FakeServer.capture("album")).tracks
    }

    @Test func namesResolveByWhatTheyAre() async throws {
        let m = try await car.signedIn(try server())
        let catalog = CarCatalog(model: m)
        #expect(await catalog.resolve(name: "fixture album", kind: .any, artist: nil) == .play(AudioRequest(.tracks(try tracks(), startIndex: 0))))
        #expect(await catalog.resolve(name: "Fixture Artist", kind: .artist, artist: nil) == .shuffle(.artist(8)))
        #expect(await catalog.resolve(name: nil, kind: .any, artist: "Fixture Artist") == .shuffle(.artist(8)))
        #expect(await catalog.resolve(name: "ROAD", kind: .playlist, artist: nil)
            == .play(AudioRequest(.tracks([TrackDTO(id: 11, title: "Two")], startIndex: 0))))
        #expect(await catalog.resolve(name: "book", kind: .audiobook, artist: nil)
            == .play(AudioRequest(.audiobook(bookId: 30, fromMs: nil))))
    }

    @Test func nothingByThatNameIsNil() async throws {
        let m = try await car.signedIn(try server())
        #expect(await CarCatalog(model: m).resolve(name: "Zzz", kind: .any, artist: nil) == nil)
        #expect(await CarCatalog(model: m).resolve(name: "Fixture Album", kind: .audiobook, artist: nil) == nil)
    }

    @Test func noNameGoesOnWithWhatPlayedLast() async throws {
        let server = try server()
        let m = try await car.signedIn(server)
        let catalog = CarCatalog(model: m)
        #expect(await catalog.resolve(name: nil, kind: .any, artist: nil) == .shuffle(.all))
        #expect(await catalog.perform(.play(AudioRequest(.audiobook(bookId: 30, fromMs: nil)))))
        #expect(await catalog.resolve(name: nil, kind: .any, artist: nil) == .resume)
        // a fresh process knows what it was from the defaults
        m.audio.stop()
        #expect(await catalog.resolve(name: nil, kind: .any, artist: nil) == .play(AudioRequest(.audiobook(bookId: 30, fromMs: nil))))
    }

    @Test func withoutTheServerTheSavedAreSearched() async throws {
        let server = try server()
        let m = try await car.withSaves(server)
        server.offline.withLock { $0 = true }
        await m.launch()
        let catalog = CarCatalog(model: m)
        #expect(await catalog.resolve(name: "Fixture Album", kind: .any, artist: nil) == .play(AudioRequest(.tracks(try tracks(), startIndex: 0))))
        #expect(await catalog.resolve(name: "Book", kind: .audiobook, artist: nil) == .play(AudioRequest(.audiobook(bookId: 30, fromMs: nil))))
        #expect(await catalog.resolve(name: "Road", kind: .playlist, artist: nil) == nil)
    }
}
