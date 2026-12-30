import Foundation
import Testing
@testable import VaultCore

@Suite struct DownloadPlanTests {
    private func decode<T: Decodable>(_ name: String) throws -> T {
        try APIClient.decoder.decode(T.self, from: try fixture(name))
    }

    private func query(_ asset: Asset, _ name: String) -> String? {
        asset.query.first { $0.name == name }?.value
    }

    private func request(_ kind: DownloadKey.Kind, _ id: Int64, quality: String? = nil) -> DownloadRequest {
        DownloadRequest(key: DownloadKey(kind: kind, id: id), title: "T", subtitle: "S", poster: nil, quality: quality)
    }

    @Test func downloadKeyText() throws {
        let key = DownloadKey(kind: .album, id: 12)
        #expect(key.description == "album:12")
        #expect(DownloadKey("audiobook:7") == DownloadKey(kind: .audiobook, id: 7))
        #expect(DownloadKey("film:7") == nil)
        #expect(DownloadKey("movie:x") == nil)
        let data = try JSONEncoder().encode(key)
        #expect(String(decoding: data, as: UTF8.self) == #""album:12""#)
        #expect(try JSONDecoder().decode(DownloadKey.self, from: data) == key)
    }

    @Test func planAlbum() throws {
        var album: AlbumDetail = try decode("album")
        album.tracks[2].cue = true
        let assets = DownloadPlan.make(for: request(.album, album.card.id), detail: .album(album))
        #expect(assets[0].remotePath == "/api/music/albums/\(album.card.id)")
        #expect(assets[0].localBase == "detail")
        #expect(assets.contains { $0.localBase == "cover" && $0.remotePath == "/api/images/local/9/poster" })
        let tracks = assets.filter { $0.localBase.hasPrefix("track-") }
        #expect(tracks.count == 3)
        for (asset, track) in zip(tracks, album.tracks) {
            #expect(asset.remotePath == "/api/tracks/\(track.id)/stream")
            #expect(asset.localBase == "track-\(track.id)")
            #expect(query(asset, "accept") == "aac,alac,mp3,flac")
            #expect(query(asset, "maxBitRate") == "0")
        }
        // One is AAC, Two is FLAC (lossless, accepted): neither is transcoded; the CUE slice is
        #expect(album.tracks[1].lossless)
        #expect(tracks[0].transcodes == false && tracks[0].resumable)
        #expect(tracks[1].transcodes == false && tracks[1].resumable)
        #expect(tracks[2].transcodes && !tracks[2].resumable)
    }

    @Test func planBook() throws {
        let book: BookDetail = try decode("book")
        let assets = DownloadPlan.make(for: request(.book, book.card.id), detail: .book(book))
        #expect(assets.map(\.localBase) == ["detail", "book"]) // the PDF has no poster
        #expect(assets[0].remotePath == "/api/books/\(book.card.id)")
        #expect(assets[1].remotePath == "/api/stream/\(book.readFileId)")
        #expect(assets[1].fileId == book.readFileId)
        #expect(assets[1].expectedBytes == 1101)
        #expect(assets[1].resumable)
    }

    @Test func planAudiobook() throws {
        let book: BookDetail = try decode("audiobook")
        #expect(book.files.count == 2)
        let assets = DownloadPlan.make(for: request(.audiobook, book.card.id), detail: .book(book))
        #expect(assets.count == 4)
        #expect(assets[0].remotePath == "/api/books/\(book.card.id)")
        #expect(assets[1].localBase == "cover")
        #expect(assets[2].remotePath == "/api/audio/\(book.files[0].id)")
        #expect(assets[3].remotePath == "/api/audio/\(book.files[1].id)")
        #expect(assets[2].localBase == "part-1")
        #expect(assets[3].localBase == "part-2")
        #expect(query(assets[2], "maxBitRate") == "0")
        #expect(assets[2].fileId == book.files[0].id)
        #expect(!assets[2].transcodes) // M4B is AAC
    }

    @Test func planComicZip() throws {
        let series = BookDetail(card: Card(id: 17, kind: "comic", title: "Manga", poster: "/api/images/m.jpg"), kind: "comic",
                                volumes: [VolumeCard(card: Card(id: 18, kind: "comic_volume", title: "1"), pages: 3, fileId: 14),
                                          VolumeCard(card: Card(id: 19, kind: "comic_volume", title: "2"), pages: 4, fileId: 15)])
        let assets = DownloadPlan.make(for: request(.comic, 17), detail: .book(series))
        let zips = assets.filter(\.unzip)
        #expect(zips.count == 2)
        #expect(zips.map(\.remotePath) == ["/api/comics/14/pages.zip", "/api/comics/15/pages.zip"])
        #expect(zips.allSatisfy { $0.resumable && !$0.transcodes })
        #expect(assets.contains { $0.remotePath == "/api/books/18" && $0.localBase == "vol-18/detail" })
        #expect(assets.contains { $0.remotePath == "/api/comics/15/pages" && $0.localBase == "vol-19/pages" })
        #expect(zips[0].localBase.hasPrefix("vol-18/"))
    }

    @Test func planMovieAfterCopyReady() throws {
        let movie: ItemDetail = try decode("item-movie")
        let file = try #require(movie.files.first)
        let before = DownloadPlan.make(for: request(.movie, movie.id, quality: "480"), detail: .video(movie, copies: [:]))
        #expect(!before.contains { $0.localBase.hasPrefix("video-") })
        #expect(before.map(\.localBase) == ["detail", "cover"])
        let ready = CopyStatus(id: "f1a6b247d0182bd1", state: .ready, progress: 1, size: 315_893, fileId: file.id)
        let after = DownloadPlan.make(for: request(.movie, movie.id, quality: "480"), detail: .video(movie, copies: [file.id: ready]))
        let video = try #require(after.first { $0.localBase == "video-1" })
        #expect(video.remotePath == "/api/device-copies/f1a6b247d0182bd1/file")
        #expect(video.expectedBytes == 315_893)
        #expect(video.resumable && !video.transcodes)
        #expect(video.fileId == file.id)
    }

    @Test func planMultiPartMovie() throws {
        let files = [MediaFile(id: 31, name: "Film cd1.mkv", size: 10), MediaFile(id: 32, name: "Film cd2.mkv", size: 20)]
        let movie = ItemDetail(card: Card(id: 30, kind: "movie", title: "Film"), files: files)
        let one = CopyStatus(id: "aaaaaaaaaaaaaaaa", state: .ready, progress: 1, size: 100, fileId: 31)
        let two = CopyStatus(id: "bbbbbbbbbbbbbbbb", state: .ready, progress: 1, size: 200, fileId: 32)
        let half = DownloadPlan.make(for: request(.movie, 30), detail: .video(movie, copies: [31: one]))
        #expect(half.filter { $0.localBase.hasPrefix("video-") }.map(\.localBase) == ["video-1"])
        let both = DownloadPlan.make(for: request(.movie, 30), detail: .video(movie, copies: [31: one, 32: two]))
        let videos = both.filter { $0.localBase.hasPrefix("video-") }
        #expect(videos.map(\.localBase) == ["video-1", "video-2"])
        #expect(videos.map(\.remotePath) == ["/api/device-copies/aaaaaaaaaaaaaaaa/file", "/api/device-copies/bbbbbbbbbbbbbbbb/file"])
    }

    @Test func fileNamesByContentType() {
        let cases: [(String?, String, String)] = [
            ("audio/aac", "/api/tracks/1/stream", "aac"), ("audio/flac", "/x", "flac"), ("audio/mpeg", "/x", "mp3"),
            ("audio/mp4", "/x", "m4a"), ("video/mp4", "/x", "mp4"), ("application/epub+zip", "/x", "epub"),
            ("application/pdf", "/x", "pdf"), ("image/jpeg", "/x", "jpg"), ("image/png", "/x", "png"),
            ("image/webp", "/x", "webp"), ("image/avif", "/x", "avif"), ("application/json; charset=utf-8", "/x", "json"),
            ("application/zip", "/api/comics/1/pages.zip", "zip"), (nil, "/a/b.fb2", "fb2"), ("application/octet-stream", "/a/b", "bin"),
        ]
        for (type, path, ext) in cases {
            #expect(DownloadPlan.fileExtension(contentType: type, remotePath: path) == ext, "\(type ?? "nil")")
        }
    }

    // MARK: a single song

    /// Fixture Album's first song, as `GET /api/music/tracks/42` would give it.
    static func song42(cue: Bool = false, cover: String? = "/api/images/local/9/poster") -> TrackDTO {
        TrackDTO(id: 42, title: "One", artist: "Fixture Artist", artistId: 8, albumId: 9, album: "Fixture Album",
                 durationMs: 5000, fileId: 6, cover: cover, cue: cue)
    }

    @Test func downloadKeyTrack() throws {
        let key = DownloadKey(kind: .track, id: 42)
        #expect(key.description == "track:42")
        #expect(key.directoryName == "track-42")
        #expect(DownloadKey("track:42") == key)
        let data = try JSONEncoder().encode(key)
        #expect(try JSONDecoder().decode(DownloadKey.self, from: data) == key)
    }

    @Test func planTrack() throws {
        let key = DownloadKey(kind: .track, id: 42)
        #expect(DownloadPlan.detailPath(key) == "/api/music/tracks/42")
        let assets = DownloadPlan.make(for: request(.track, 42), detail: .track(Self.song42()))
        #expect(assets.map(\.localBase) == ["detail", "cover", "track-42"])
        #expect(assets[0].remotePath == "/api/music/tracks/42")
        #expect(assets[1].remotePath == "/api/images/local/9/poster")
        let track = assets[2]
        #expect(track.remotePath == "/api/tracks/42/stream")
        #expect(query(track, "maxBitRate") == "0")
        #expect(query(track, "accept") == "aac,alac,mp3,flac")
        #expect(track.resumable && !track.transcodes)
        #expect(track.fileId == 6)
        // a CUE slice is cut on the fly, as in an album
        let cue = DownloadPlan.make(for: request(.track, 42), detail: .track(Self.song42(cue: true)))[2]
        #expect(cue.transcodes && !cue.resumable)
        // no cover: the detail and the song only
        #expect(DownloadPlan.make(for: request(.track, 42), detail: .track(Self.song42(cover: nil))).map(\.localBase) == ["detail", "track-42"])
    }
}
