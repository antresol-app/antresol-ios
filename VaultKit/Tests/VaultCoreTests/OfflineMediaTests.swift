import Foundation
import Testing
@testable import VaultCore

@Suite struct OfflineMediaTests {
    struct Setup {
        let root = OfflineFixtures.root()
        let account = OfflineFixtures.account()
        let tokens = MemoryTokenStore()
        let library: OfflineLibrary
        var media: OfflineMedia { OfflineMedia(library: library, tokens: tokens) }

        init(token: Bool = true) throws {
            library = OfflineLibrary(root: root, account: account)
            if token { try tokens.save("tok", for: account) }
        }

        /// Adds an entry and finishes `files` of its assets (index → (bytes, content type)).
        func add(_ key: DownloadKey, _ assets: [Asset], files: [Int: (Data, String?)]) async throws {
            await library.upsert(OfflineFixtures.entry(key, assets: assets))
            for (i, f) in files.sorted(by: { $0.key < $1.key }) {
                try await OfflineFixtures.finish(library, key, i, f.0, type: f.1, root: root)
            }
        }
    }

    private func albumAssets(_ album: AlbumDetail) -> [Asset] {
        [OfflineFixtures.asset("detail", path: "/api/music/albums/\(album.card.id)"), OfflineFixtures.asset("cover", path: "/api/images/x")]
            + album.tracks.map { OfflineFixtures.asset("track-\($0.id)", path: "/api/tracks/\($0.id)/stream", fileId: $0.fileId) }
    }

    @Test func partialNeverDone() async throws {
        let s = try Setup()
        let albumJSON = try fixture("album")
        let album = try APIClient.decoder.decode(AlbumDetail.self, from: albumJSON)
        let key = DownloadKey(kind: .album, id: album.card.id)
        let assets = Array(albumAssets(album).prefix(3)) // detail, cover, track 10
        try await s.add(key, assets, files: [0: (albumJSON, "application/json"), 2: (Data("aac".utf8), "audio/aac")])
        // 2 of 3 assets finished
        #expect(await s.library.entry(key)?.state != .done)
        #expect(await s.media.localAudio(trackId: album.tracks[0].id) == nil)
        #expect(await s.media.album(id: album.card.id) == nil)
        #expect(await s.media.localCover(key: key.description) == nil)
    }

    @Test func signedOutOfflineIsLocked() async throws {
        let s = try Setup(token: false)
        let key = DownloadKey(kind: .book, id: 15)
        try await s.add(key, [OfflineFixtures.asset("book", path: "/api/stream/11", fileId: 11)], files: [0: (Data("%PDF".utf8), "application/pdf")])
        #expect(await s.library.entry(key)?.state == .done)
        #expect(await s.media.entries().isEmpty)
        await #expect(throws: APIError.self) { try await s.media.data(fileId: 11) }
        try s.tokens.save("tok", for: s.account)
        #expect(await s.media.entries().map(\.key) == [key])
        #expect(try await s.media.data(fileId: 11) == Data("%PDF".utf8))
    }

    @Test func offlineComicPageLookup() async throws {
        let s = try Setup()
        let key = DownloadKey(kind: .comic, id: 17)
        let pages = #"{"count":2,"direction":"rtl","sizes":[[400,600],[400,600]]}"#
        try await s.add(key, [OfflineFixtures.asset("vol-18/pages", path: "/api/comics/14/pages", fileId: 14),
                              OfflineFixtures.asset("vol-18/pages-archive", path: "/api/comics/14/pages.zip", unzip: true, fileId: 14)],
                        files: [0: (Data(pages.utf8), "application/json")])
        // the volume's pages, as the unzip leaves them
        let dir = s.library.entryDirectory(key).appending(path: "vol-18")
        try Data("jpg-1".utf8).write(to: dir.appending(path: "page-0001.jpg"))
        try Data("webp-2".utf8).write(to: dir.appending(path: "page-0002.webp"))
        var entry = try #require(await s.library.entry(key))
        entry.assets[1].finished = true
        entry.assets[1].localPath = "vol-18"
        entry.state = .done
        await s.library.upsert(entry)
        #expect(await s.library.entry(key)?.state == .done)
        // n is 0-based, like /api/comics/{fileId}/page/{n} and BookSource
        #expect(try await s.media.comicPage(fileId: 14, n: 1) == Data("webp-2".utf8))
        #expect(try await s.media.comicPage(fileId: 14, n: 0) == Data("jpg-1".utf8))
        await #expect(throws: APIError.self) { try await s.media.comicPage(fileId: 14, n: 2) }
        #expect(try await s.media.comicPages(fileId: 14).count == 2)
        await #expect(throws: APIError.self) { try await s.media.comicPage(fileId: 99, n: 0) }
    }

    /// core-offline-4: a volume of a saved comic series keeps its own
    /// resume point (the reader records progress under the volume id).
    @Test func comicVolumeKeepsLocalProgress() async throws {
        let s = try Setup()
        let key = DownloadKey(kind: .comic, id: 17)
        try await s.add(key, [OfflineFixtures.asset("vol-18/detail", path: "/api/books/18"),
                              OfflineFixtures.asset("vol-19/detail", path: "/api/books/19")],
                        files: [0: (Data("{}".utf8), "application/json"), 1: (Data("{}".utf8), "application/json")])
        #expect(await s.library.entry(key)?.state == .done)
        let t = Date(timeIntervalSince1970: 5000)
        let page80 = LocalProgress(positionMs: nil, durationMs: nil, locator: "page:80", fraction: 0.8, at: t)
        await s.library.recordLocalProgress(page80, itemId: 18)
        // an older write does not step it back
        await s.library.recordLocalProgress(LocalProgress(positionMs: nil, durationMs: nil, locator: "page:3", fraction: 0.03,
                                                          at: t.addingTimeInterval(-60)), itemId: 18)
        #expect(await s.media.localProgress(bookId: 18) == page80)
        #expect(await s.media.localProgress(bookId: 19) == nil)
        #expect(await s.library.entry(key)?.localProgress == nil) // the series itself is not moved
        // kept across a relaunch
        let again = OfflineMedia(library: OfflineLibrary(root: s.root, account: s.account), tokens: s.tokens)
        #expect(await again.localProgress(bookId: 18) == page80)
    }

    @Test func offlinePlaybackUsesLocalFile() async throws {
        let s = try Setup()
        // a done movie: detail + video-1
        let movieJSON = try fixture("item-movie")
        let movie = try APIClient.decoder.decode(ItemDetail.self, from: movieJSON)
        let movieKey = DownloadKey(kind: .movie, id: movie.id)
        try await s.add(movieKey, [OfflineFixtures.asset("detail", path: "/api/items/\(movie.id)"),
                                   OfflineFixtures.asset("video-1", path: "/api/device-copies/abc/file", fileId: movie.files[0].id)],
                        files: [0: (movieJSON, "application/json"), 1: (Data("mp4".utf8), "video/mp4")])
        let video = try #require(await s.media.localVideo(itemId: movie.id))
        #expect(video.parts.map(\.lastPathComponent) == ["video-1.mp4"])
        #expect(video.partDurationsMs == [movie.files[0].durationMs ?? 0])
        #expect(await s.media.item(id: movie.id)?.title == movie.title) // no network request

        // a done album: detail, cover, 3 tracks
        let albumJSON = try fixture("album")
        let album = try APIClient.decoder.decode(AlbumDetail.self, from: albumJSON)
        let albumKey = DownloadKey(kind: .album, id: album.card.id)
        var files: [Int: (Data, String?)] = [0: (albumJSON, "application/json"), 1: (Data("jpg".utf8), "image/jpeg")]
        for i in album.tracks.indices { files[2 + i] = (Data("track \(i)".utf8), "audio/aac") }
        try await s.add(albumKey, albumAssets(album), files: files)
        let track = try #require(await s.media.localAudio(trackId: album.tracks[1].id))
        #expect(track.lastPathComponent == "track-\(album.tracks[1].id).aac")
        #expect(try Data(contentsOf: track) == Data("track 1".utf8))
        #expect(await s.media.localCover(key: "album:\(album.card.id)")?.lastPathComponent == "cover.jpg")
        #expect(await s.media.album(id: album.card.id)?.tracks.count == 3)
        #expect(await s.media.localAudio(trackId: 999) == nil)
    }

    @Test func localFirstBookSource() async throws {
        let s = try Setup()
        let key = DownloadKey(kind: .book, id: 15)
        try await s.add(key, [OfflineFixtures.asset("book", path: "/api/stream/11", fileId: 11)], files: [0: (Data("local".utf8), "application/pdf")])
        let h = StubClient { _ in .respond(.data(Data("remote".utf8))) }
        let source = LocalFirstBookSource(local: s.media, remote: ServerBookSource(api: h.client))
        #expect(try await source.data(fileId: 11) == Data("local".utf8))
        #expect(h.stub.requests.isEmpty)
        #expect(try await source.data(fileId: 12) == Data("remote".utf8))
    }

    @Test func localFirstPDFFileIsTheSavedCopy() async throws {
        let s = try Setup()
        let key = DownloadKey(kind: .book, id: 15)
        try await s.add(key, [OfflineFixtures.asset("book", path: "/api/stream/11", fileId: 11)], files: [0: (Data("%PDF-local".utf8), "application/pdf")])
        let h = StubClient { _ in .respond(.data(Data("%PDF-remote".utf8))) }
        let source = LocalFirstBookSource(local: s.media, remote: ServerBookSource(api: h.client))
        // the saved file itself, not a temporary copy the reader would delete
        let saved = try await source.file(fileId: 11) { _ in }
        #expect(!saved.temporary)
        #expect(try Data(contentsOf: saved.url) == Data("%PDF-local".utf8))
        #expect(saved.url.path(percentEncoded: false).hasPrefix(s.library.entryDirectory(key).path(percentEncoded: false)))
        #expect(h.stub.requests.isEmpty)
        // not saved: streamed from the server to a temporary file
        let streamed = try await source.file(fileId: 12) { _ in }
        #expect(streamed.temporary)
        #expect(try Data(contentsOf: streamed.url) == Data("%PDF-remote".utf8))
        streamed.discard()
    }
    @Test func localAudioFindsSavedSong() async throws {
        let s = try Setup()
        let song = DownloadPlanTests.song42()
        let songJSON = try APIClient.encoder.encode(song)
        let songKey = DownloadKey(kind: .track, id: 42)
        try await s.add(songKey, [OfflineFixtures.asset("detail", path: "/api/music/tracks/42"), OfflineFixtures.asset("cover", path: "/api/images/x"),
                                  OfflineFixtures.asset("track-42", path: "/api/tracks/42/stream", fileId: 6)],
                        files: [0: (songJSON, "application/json"), 1: (Data("jpg".utf8), "image/jpeg"), 2: (Data("song".utf8), "audio/mp4")])
        let url = try #require(await s.media.localAudio(trackId: 42))
        #expect(url.lastPathComponent == "track-42.m4a")
        #expect(try Data(contentsOf: url) == Data("song".utf8))
        #expect(await s.media.track(id: 42) == song) // from detail.json, no request
        #expect(await s.media.localCover(key: "track:42")?.lastPathComponent == "cover.jpg")
        #expect(await s.media.track(id: 43) == nil)

        // a saved album's songs are still found
        let albumJSON = try fixture("album")
        let album = try APIClient.decoder.decode(AlbumDetail.self, from: albumJSON)
        var files: [Int: (Data, String?)] = [0: (albumJSON, "application/json"), 1: (Data("jpg".utf8), "image/jpeg")]
        for i in album.tracks.indices { files[2 + i] = (Data("track \(i)".utf8), "audio/aac") }
        try await s.add(DownloadKey(kind: .album, id: album.card.id), albumAssets(album), files: files)
        #expect(await s.media.localAudio(trackId: album.tracks[0].id)?.lastPathComponent == "track-\(album.tracks[0].id).aac")
        #expect(await s.media.localAudio(trackId: 42) == url)

        // a song still being saved does not play from the device
        try await s.add(DownloadKey(kind: .track, id: 77), [OfflineFixtures.asset("detail", path: "/api/music/tracks/77"),
                                                          OfflineFixtures.asset("track-77", path: "/api/tracks/77/stream")],
                        files: [0: (songJSON, "application/json")])
        #expect(await s.media.localAudio(trackId: 77) == nil)
        #expect(await s.media.track(id: 77) == nil)

        // a whole queue in one lookup: the same files, nothing for the rest
        let ids = [42, album.tracks[0].id, 77, 999, 42]
        var one: [Int64: URL] = [:]
        for id in ids { one[id] = await s.media.localAudio(trackId: id) }
        #expect(await s.media.localAudio(trackIds: ids) == one)
        #expect(one.count == 2)
    }
}
