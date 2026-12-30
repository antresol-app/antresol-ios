import Foundation
import Testing
@testable import VaultCore

@Suite struct MusicDecodingTests {
    @Test func decodeAlbumArtistPlaylistAudiobook() throws {
        let album = try APIClient.decoder.decode(AlbumDetail.self, from: fixture("album"))
        #expect(album.card.kind == "album")
        #expect(album.card.title == "Fixture Album")
        #expect(album.artist.name == "Fixture Artist")
        #expect(album.artist.id == album.tracks.first?.artistId)
        #expect(album.year == 2020)
        #expect(album.genres.isEmpty)
        #expect(album.trackCount == 3)
        #expect(album.durationMs == 15000)
        #expect(!album.quality.isEmpty)
        #expect(album.tracks.map(\.title) == ["One", "Two", "Three"])
        #expect(album.tracks.map(\.lossless) == [false, true, true])
        #expect(album.tracks.allSatisfy { $0.durationMs == 5000 && $0.fileId > 0 && !$0.cue })
        #expect(!album.starred)

        let artist = try APIClient.decoder.decode(ArtistDetail.self, from: fixture("artist"))
        #expect(artist.card.kind == "artist")
        #expect(artist.albums.map(\.title) == ["Fixture Album"])
        #expect(artist.topTracks.count == 3)
        #expect(artist.appearsOn.isEmpty)

        let playlist = try APIClient.decoder.decode(PlaylistDetail.self, from: fixture("playlist"))
        #expect(playlist.playlist.name == "Fixture Mix")
        #expect(playlist.playlist.trackCount == 3)
        #expect(playlist.playlist.covers.count == 1)
        #expect(playlist.playlist.cover == playlist.playlist.covers.first)
        // Go writes microseconds here: the decoder takes 0–9 digits
        #expect(playlist.playlist.updatedAt != nil)
        #expect(playlist.tracks.map(\.id) == album.tracks.map(\.id))

        let book = try APIClient.decoder.decode(BookDetail.self, from: fixture("audiobook"))
        #expect(book.kind == "audiobook")
        #expect(book.card.title == "Fixture Book")
        #expect(book.authors == ["Fixture Author"])
        #expect(book.narrator.isEmpty)
        #expect(book.series == nil)
        #expect(book.files.map(\.durationMs) == [8000, 8000])
        #expect(book.files.allSatisfy { $0.format == "M4B" && $0.size > 0 })
        #expect(book.durationMs == 16000)
        #expect(book.progress == nil)
        #expect(book.chapters.count == 4)
        #expect(book.chapters[2] == BookChapter(idx: 2, title: "Part 2 Chapter 1", fileId: book.files[1].id, startMs: 8000, endMs: 12000))
        #expect(book.volumes.isEmpty)
        #expect(book.direction.isEmpty)
    }

    @Test func decodeMusicHome() throws {
        let home = try APIClient.decoder.decode(MusicHome.self, from: fixture("music-home"))
        #expect(home.shelves.map(\.id).contains("recent-albums"))
        #expect(home.shelves.first { $0.id == "artists" }?.cards.first?.kind == "artist")
    }

    @Test func shuffleQueryItems() {
        func dict(_ s: ShuffleSource) -> [String: String] {
            Dictionary(uniqueKeysWithValues: s.queryItems.map { ($0.name, $0.value ?? "") })
        }
        #expect(dict(.all) == ["source": "all"])
        #expect(dict(.genre("Рок")) == ["source": "genre", "genre": "Рок"])
        #expect(dict(.artist(8)) == ["source": "artist", "artist": "8"])
    }

    @Test func decodeShuffleAndGenres() async throws {
        let h = StubClient { req in
            switch (req.method, req.path) {
            case ("GET", "/api/music/shuffle"): .respond(.data((try? fixture("music-shuffle")) ?? Data()))
            case ("GET", "/api/music/genres"): .respond(.data((try? fixture("music-genres")) ?? Data()))
            default: .respond(.json("{}", status: 404))
            }
        }
        let tracks = try await h.client.shuffle(.genre("Рок"))
        #expect(tracks.count == 3)
        #expect(Set(tracks.map(\.album)) == ["Fixture Rock"])
        #expect(tracks.allSatisfy { $0.artist == "Fixture Band" && $0.artistId > 0 && $0.fileId > 0 })
        let genres = try await h.client.genres()
        #expect(genres == [GenreDTO(name: "Рок", albums: 1, songs: 3)])
        let reqs = h.stub.requests
        #expect(reqs.map(\.path) == ["/api/music/shuffle", "/api/music/genres"])
        let query = URLComponents(url: reqs[0].url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(query == [URLQueryItem(name: "source", value: "genre"), URLQueryItem(name: "genre", value: "Рок")])
        #expect(reqs[0].url.absoluteString.contains("genre=%D0%A0%D0%BE%D0%BA"))
        // a missing or null list decodes as empty
        let empty = StubClient { _ in .respond(.json(#"{"tracks":null}"#)) }
        #expect(try await empty.client.shuffle(.all).isEmpty)
    }

    @Test func decodeBookProgressAndSeries() throws {
        let json = #"""
        {"card":{"id":3,"kind":"audiobook","title":"B"},"kind":"audiobook","authors":null,"narrator":"N","series":{"name":"S","index":2},
         "files":[],"progress":{"fraction":0.5,"locator":"","positionMs":1000,"durationMs":2000,"finished":false},"chapters":null,"volumes":null}
        """#
        let book = try APIClient.decoder.decode(BookDetail.self, from: Data(json.utf8))
        #expect(book.authors.isEmpty)
        #expect(book.narrator == "N")
        #expect(book.series == BookSeries(name: "S", index: 2))
        #expect(book.progress == BookProgress(fraction: 0.5, locator: nil, positionMs: 1000, durationMs: 2000, finished: false))
        #expect(book.chapters.isEmpty)
    }

    @Test func musicEndpoints() async throws {
        let h = StubClient { req in
            switch (req.method, req.path) {
            case ("GET", "/api/music/albums/9"): .respond(.data((try? fixture("album")) ?? Data()))
            case ("GET", "/api/books/15"): .respond(.data((try? fixture("audiobook")) ?? Data()))
            case ("POST", "/api/music/star/10"), ("DELETE", "/api/music/star/10"): .respond(.data(Data(), status: 204))
            default: .respond(.json("{}", status: 404))
            }
        }
        _ = try await h.client.album(id: 9)
        _ = try await h.client.book(id: 15)
        try await h.client.setStar(id: 10, on: true)
        try await h.client.setStar(id: 10, on: false)
        let reqs = h.stub.requests
        #expect(reqs.map(\.method) == ["GET", "GET", "POST", "DELETE"])
        for r in reqs { #expect(r.header("Authorization") == "Bearer tok") }
    }
}
