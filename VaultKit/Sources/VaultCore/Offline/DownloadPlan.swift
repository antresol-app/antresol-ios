import Foundation

/// One file of a download.
public struct Asset: Codable, Hashable, Sendable {
    /// A server path (`/api/…`, put on the account's active address) or an
    /// absolute URL (a TMDB poster, fetched without credentials).
    public var remotePath: String
    public var query: [URLQueryItem]
    /// The file's path in the entry directory, without the extension (the
    /// extension comes from the response's `Content-Type`).
    public var localBase: String
    public var expectedBytes: Int64?
    /// A file served with `ServeContent` (Range + a stable validator): a
    /// failed transfer continues from its resume data.
    public var resumable: Bool
    /// Made on the fly by the server (no size, no Range): restarted from zero
    /// on failure, and only one runs at a time.
    public var transcodes: Bool
    /// A store-only zip (comic pages) expanded into its directory.
    public var unzip: Bool
    /// The server file behind it: a device copy's source (re-prepared when the
    /// copy is gone), an audiobook part, a book file, a comic volume.
    public var fileId: Int64?

    public init(remotePath: String, query: [URLQueryItem] = [], localBase: String, expectedBytes: Int64? = nil,
                resumable: Bool = true, transcodes: Bool = false, unzip: Bool = false, fileId: Int64? = nil) {
        self.remotePath = remotePath
        self.query = query
        self.localBase = localBase
        self.expectedBytes = expectedBytes
        self.resumable = resumable
        self.transcodes = transcodes
        self.unzip = unzip
        self.fileId = fileId
    }

    private enum CodingKeys: String, CodingKey {
        case remotePath, query, localBase, expectedBytes, resumable, transcodes, unzip, fileId
    }

    private struct Item: Codable, Hashable {
        var name: String
        var value: String?
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        remotePath = try c.decode(String.self, forKey: .remotePath)
        query = try (c.decodeIfPresent([Item].self, forKey: .query) ?? []).map { URLQueryItem(name: $0.name, value: $0.value) }
        localBase = try c.decode(String.self, forKey: .localBase)
        expectedBytes = try c.decodeIfPresent(Int64.self, forKey: .expectedBytes)
        resumable = try c.decodeIfPresent(Bool.self, forKey: .resumable) ?? false
        transcodes = try c.decodeIfPresent(Bool.self, forKey: .transcodes) ?? false
        unzip = try c.decodeIfPresent(Bool.self, forKey: .unzip) ?? false
        fileId = try c.decodeIfPresent(Int64.self, forKey: .fileId)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(remotePath, forKey: .remotePath)
        try c.encode(query.map { Item(name: $0.name, value: $0.value) }, forKey: .query)
        try c.encode(localBase, forKey: .localBase)
        try c.encodeIfPresent(expectedBytes, forKey: .expectedBytes)
        try c.encode(resumable, forKey: .resumable)
        try c.encode(transcodes, forKey: .transcodes)
        try c.encode(unzip, forKey: .unzip)
        try c.encodeIfPresent(fileId, forKey: .fileId)
    }
}

/// The details a plan is made from.
public enum DownloadDetail: Sendable {
    /// A movie or an episode, with the device copies that are ready
    /// (by source file id).
    case video(ItemDetail, copies: [Int64: CopyStatus])
    case album(AlbumDetail)
    /// A single song (`GET /api/music/tracks/{id}`).
    case track(TrackDTO)
    /// A book, an audiobook or a comic series (or a single volume).
    case book(BookDetail)
}

/// What to fetch for a download, per kind (the web's `planOf`,
/// web/src/offline/store.ts). The first asset is always the detail JSON
/// (`detail.json`), which the item's pages read offline; the cover is
/// `cover.*`, which `localCover` finds.
public enum DownloadPlan {
    public static func make(for request: DownloadRequest, detail: DownloadDetail) -> [Asset] {
        let key = request.key
        var assets = [Asset(remotePath: detailPath(key), localBase: "detail")]
        switch detail {
        case let .video(item, copies):
            assets += cover(item.poster.isEmpty ? request.poster : item.poster)
            for (n, file) in videoParts(item).enumerated() {
                guard let copy = copies[file.id], copy.state == .ready else { continue }
                assets.append(Asset(remotePath: APIClient.deviceCopyFilePath(id: copy.id), localBase: "video-\(n + 1)",
                                    expectedBytes: copy.size > 0 ? copy.size : nil, fileId: file.id))
            }
        case let .album(album):
            assets += cover(album.card.poster.isEmpty ? request.poster : album.card.poster)
            assets += album.tracks.map(song)
        case let .track(track):
            assets += cover(track.cover ?? request.poster)
            assets.append(song(track))
        case let .book(book):
            assets += cover(book.card.poster.isEmpty ? request.poster : book.card.poster)
            switch key.kind {
            case .audiobook:
                for (n, file) in book.files.enumerated() {
                    let url = AudioURL.audiobookPart(fileId: file.id, download: true)
                    let direct = directAudio.contains(file.format.uppercased())
                    assets.append(Asset(remotePath: url.path, query: url.query, localBase: "part-\(n + 1)",
                                        expectedBytes: direct && file.size > 0 ? file.size : nil,
                                        resumable: direct, transcodes: !direct, fileId: file.id))
                }
            case .comic:
                for volume in comicVolumes(book) {
                    let dir = "vol-\(volume.id)"
                    assets.append(Asset(remotePath: "/api/books/\(volume.id)", localBase: "\(dir)/detail"))
                    assets.append(Asset(remotePath: "/api/comics/\(volume.fileId)/pages", localBase: "\(dir)/pages", fileId: volume.fileId))
                    assets.append(Asset(remotePath: "/api/comics/\(volume.fileId)/pages.zip", localBase: "\(dir)/pages-archive",
                                        unzip: true, fileId: volume.fileId))
                }
            default:
                if book.readFileId != 0 {
                    let size = book.files.first { $0.id == book.readFileId }?.size
                    assets.append(Asset(remotePath: "/api/stream/\(book.readFileId)", localBase: "book",
                                        expectedBytes: size.flatMap { $0 > 0 ? $0 : nil }, fileId: book.readFileId))
                }
            }
        }
        return assets
    }

    /// A song's file, `track-<id>`. TrackDTO carries no codec: the server
    /// cuts a CUE slice on the fly (a transcode); other songs are saved as
    /// the file is (the accept list covers AAC, ALAC, MP3, FLAC).
    private static func song(_ track: TrackDTO) -> Asset {
        let url = AudioURL.track(id: track.id, download: true)
        return Asset(remotePath: url.path, query: url.query, localBase: "track-\(track.id)",
                     resumable: !track.cue, transcodes: track.cue, fileId: track.fileId)
    }

    /// The detail JSON of a key (the item page reads it offline; the
    /// reconciler re-fetches it).
    public static func detailPath(_ key: DownloadKey) -> String {
        switch key.kind {
        case .movie, .episode: "/api/items/\(key.id)"
        case .album: "/api/music/albums/\(key.id)"
        case .track: "/api/music/tracks/\(key.id)"
        case .book, .audiobook, .comic: "/api/books/\(key.id)"
        }
    }

    /// The files of a video that play one after another (the parts of a
    /// multi-part movie, else the first file).
    public static func videoParts(_ item: ItemDetail) -> [MediaFile] {
        PlaybackParts.select(item.files)
    }

    /// A comic series' volumes; a single volume is its own one.
    static func comicVolumes(_ book: BookDetail) -> [(id: Int64, fileId: Int64)] {
        if book.volumes.isEmpty, book.readFileId != 0 { return [(book.card.id, book.readFileId)] }
        return book.volumes.filter { $0.fileId != 0 }.map { ($0.id, $0.fileId) }
    }

    /// Audiobook formats AVPlayer plays as they are (the rest is transcoded).
    private static let directAudio: Set<String> = ["MP3", "M4B", "M4A", "AAC", "FLAC", "ALAC"]

    /// The cover asset of an image reference (an absolute URL stays one).
    private static func cover(_ ref: String?) -> [Asset] {
        guard let ref, !ref.isEmpty else { return [] }
        let lower = ref.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") || ref.hasPrefix("/") {
            return [Asset(remotePath: ref, localBase: "cover")]
        }
        guard let name = ref.addingPercentEncoding(withAllowedCharacters: imageNameAllowed) else { return [] }
        return [Asset(remotePath: "/api/images/\(name)", localBase: "cover")]
    }

    /// encodeURIComponent's unreserved set (the web's `imageUrl`).
    private static let imageNameAllowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.!~*'()")

    private static let extensions: [String: String] = [
        "audio/aac": "aac", "audio/flac": "flac", "audio/mpeg": "mp3", "audio/mp4": "m4a", "video/mp4": "mp4",
        "application/epub+zip": "epub", "application/pdf": "pdf", "image/jpeg": "jpg", "image/png": "png",
        "image/webp": "webp", "image/avif": "avif", "application/json": "json",
    ]

    /// The extension of a saved file: from the response's `Content-Type`,
    /// else from the remote path, else "bin".
    public static func fileExtension(contentType: String?, remotePath: String) -> String {
        if let type = contentType?.split(separator: ";").first?.trimmingCharacters(in: .whitespaces).lowercased(),
           let ext = extensions[type] {
            return ext
        }
        let path = URL(string: remotePath)?.path ?? remotePath
        let ext = (path as NSString).pathExtension.lowercased()
        return ext.isEmpty ? "bin" : ext
    }
}
