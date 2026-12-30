import Foundation

/// The saved items of the active profile, as the players, readers and
/// offline screens use them: local files and the stored detail JSON, with no
/// network request. Only `done` entries count, and only while the profile's
/// token is in the `TokenStore` (signed out, its downloads are locked). A
/// held entry (`OfflineEntry.missing`) is not there for any of them.
public struct OfflineMedia: LocalMedia, BookSource {
    public let library: OfflineLibrary
    public let tokens: TokenStore

    public init(library: OfflineLibrary, tokens: TokenStore) {
        self.library = library
        self.tokens = tokens
    }

    private var unlocked: Bool {
        ((try? tokens.token(for: library.account)) ?? nil) != nil
    }

    // MARK: entries and metadata

    /// What «На этом устройстве» lists (empty while signed out).
    public func entries() async -> [OfflineEntry] {
        guard unlocked else { return [] }
        return await library.entries().filter { $0.missing == nil }
    }

    /// What the held copies (`OfflineEntry.missing`) take: they are listed nowhere, their files are still here.
    public func heldBytes() async -> Int64 {
        guard unlocked else { return 0 }
        return await library.entries().filter { $0.missing != nil }.reduce(0) { $0 + $1.bytes }
    }

    /// A finished entry, while unlocked.
    public func doneEntry(_ key: DownloadKey) async -> OfflineEntry? {
        guard unlocked, let e = await library.entry(key), e.state == .done, e.missing == nil else { return nil }
        return e
    }

    /// The saved page of a movie or an episode.
    public func item(id: Int64) async -> ItemDetail? {
        for kind in [DownloadKey.Kind.movie, .episode] {
            if let item: ItemDetail = await detail(DownloadKey(kind: kind, id: id)) { return item }
        }
        return nil
    }

    public func album(id: Int64) async -> AlbumDetail? {
        await detail(DownloadKey(kind: .album, id: id))
    }

    /// A song saved on its own (`track:<id>`), as its page was then.
    public func track(id: Int64) async -> TrackDTO? {
        await detail(DownloadKey(kind: .track, id: id))
    }

    /// A saved book, audiobook or comic series, or a volume of a saved series.
    public func book(id: Int64) async -> BookDetail? {
        for kind in [DownloadKey.Kind.book, .audiobook, .comic] {
            if let book: BookDetail = await detail(DownloadKey(kind: kind, id: id)) { return book }
        }
        for e in await doneEntries(.comic) {
            if let url = await file(e, { $0.localBase == "vol-\(id)/detail" }),
               let book = decode(BookDetail.self, url) {
                return book
            }
        }
        return nil
    }

    /// This device's resume point of a saved book, audiobook or comic, or of
    /// a volume of a saved comic series.
    public func localProgress(bookId id: Int64) async -> LocalProgress? {
        for kind in [DownloadKey.Kind.book, .audiobook, .comic] {
            if let p = await doneEntry(DownloadKey(kind: kind, id: id))?.localProgress { return p }
        }
        for e in await doneEntries(.comic) {
            if let p = e.volumeProgress?[id] { return p }
        }
        return nil
    }

    // MARK: LocalMedia

    public func localVideo(itemId: Int64) async -> LocalVideo? {
        for kind in [DownloadKey.Kind.movie, .episode] {
            guard let e = await doneEntry(DownloadKey(kind: kind, id: itemId)) else { continue }
            var parts: [URL] = []
            var n = 1
            while let url = await file(e, { $0.localBase == "video-\(n)" }) {
                parts.append(url)
                n += 1
            }
            guard !parts.isEmpty else { return nil }
            let item: ItemDetail? = await detail(e.key)
            let files = item.map(DownloadPlan.videoParts) ?? []
            let durations = parts.indices.map { files.indices.contains($0) ? files[$0].durationMs ?? 0 : 0 }
            let ids = files.count == parts.count ? files.map(\.id) : []
            let segments = ids.map { e.playback?.segments[$0] ?? [] }
            return LocalVideo(parts: parts, partDurationsMs: durations, fileIds: ids, segments: segments)
        }
        return nil
    }

    public func savedItem(id: Int64) async -> ItemDetail? {
        await item(id: id)
    }

    /// The next episode as the series gave it when last asked, else (never
    /// asked) the next number in the same season; only when that one is
    /// saved and done. A gap (the next one not saved) shows nothing: the
    /// player does not jump over an episode.
    public func savedNextEpisode(after itemId: Int64) async -> Episode? {
        guard let e = await doneEntry(DownloadKey(kind: .episode, id: itemId)) else { return nil }
        if let p = e.playback, p.nextKnown {
            guard let next = p.next, await doneEntry(DownloadKey(kind: .episode, id: next.id)) != nil else { return nil }
            return next
        }
        guard let g = e.group else { return nil }
        for other in await doneEntries(.episode) {
            guard let og = other.group, og.seriesId == g.seriesId, og.season == g.season, og.episode == g.episode + 1 else { continue }
            let detail: ItemDetail? = await detail(other.key)
            let card = detail?.card ?? Card(id: other.key.id, kind: "episode", title: other.title)
            return Episode(card: card, seasonNo: og.season, episodeNo: og.episode, durationMs: detail?.files.first?.durationMs)
        }
        return nil
    }

    public func refreshSaved(itemId: Int64, api: APIClient) async -> LocalVideo? {
        guard unlocked else { return nil }
        let keys = [DownloadKey(kind: .movie, id: itemId), DownloadKey(kind: .episode, id: itemId)]
        try? await SavedPlaybackRefresh(library: library).refresh(api, keys: keys, olderThan: SavedPlaybackRefresh.playInterval)
        return await localVideo(itemId: itemId)
    }

    /// The song's file: from a saved album, or saved on its own.
    public func localAudio(trackId: Int64) async -> URL? {
        for e in await doneEntries(.album) + doneEntries(.track) {
            if let url = await file(e, { $0.localBase == "track-\(trackId)" }) { return url }
        }
        return nil
    }

    /// One read of the manifest (and one of the token) for the whole queue.
    public func localAudio(trackIds: [Int64]) async -> [Int64: URL] {
        guard !trackIds.isEmpty else { return [:] }
        let wanted = Dictionary(trackIds.map { ("track-\($0)", $0) }, uniquingKeysWith: { a, _ in a })
        let done = await entries().filter { $0.state == .done }
        var found: [Int64: URL] = [:]
        for kind in [DownloadKey.Kind.album, .track] {
            for e in done where e.key.kind == kind {
                var seen: Set<Int64> = []
                for (i, a) in e.assets.enumerated() {
                    // the entry's first asset of the song, as `localAudio(trackId:)` takes it
                    guard let id = wanted[a.asset.localBase], seen.insert(id).inserted, found[id] == nil else { continue }
                    found[id] = await library.fileURL(e.key, asset: i)
                }
            }
        }
        return found
    }

    public func localAudiobookPart(fileId: Int64) async -> URL? {
        for e in await doneEntries(.audiobook) {
            if let url = await file(e, { $0.localBase.hasPrefix("part-") && $0.fileId == fileId }) {
                return url
            }
        }
        return nil
    }

    public func localCover(key: String) async -> URL? {
        guard let key = DownloadKey(key), let e = await doneEntry(key) else { return nil }
        return await file(e, { $0.localBase == "cover" })
    }

    /// The cover's file as soon as it is on the device, whatever the rest of the
    /// save is doing (the cover is fetched first): «Загрузки» shows it while the
    /// video still downloads, and offline after.
    public func savedCover(_ key: DownloadKey) async -> URL? {
        guard unlocked, let e = await library.entry(key), e.missing == nil else { return nil }
        return await file(e, { $0.localBase == "cover" })
    }

    // MARK: BookSource

    public func data(fileId: Int64) async throws -> Data {
        for e in await doneEntries(.book) {
            if let url = await file(e, { $0.localBase == "book" && $0.fileId == fileId }) {
                return try Data(contentsOf: url)
            }
        }
        throw APIError.notFound(nil)
    }

    /// The saved file itself (a PDF for PDFKit): never a temporary copy.
    public func file(fileId: Int64, progress: @escaping @Sendable (Double) -> Void) async throws -> BookFileCopy {
        for e in await doneEntries(.book) {
            if let url = await file(e, { $0.localBase == "book" && $0.fileId == fileId }) {
                progress(1)
                return BookFileCopy(url: url, temporary: false)
            }
        }
        throw APIError.notFound(nil)
    }

    public func comicPages(fileId: Int64) async throws -> ComicPages {
        guard let (entry, dir) = await volume(fileId: fileId),
              let url = await file(entry, { $0.localBase == "\(dir)/pages" }),
              let pages = decode(ComicPages.self, url)
        else { throw APIError.notFound(nil) }
        return pages
    }

    /// `n` is 0-based, as in `/api/comics/{fileId}/page/{n}`; the zip names
    /// the pages from 1 (`page-0001.<ext>`).
    public func comicPage(fileId: Int64, n: Int) async throws -> Data {
        guard n >= 0, let (entry, dir) = await volume(fileId: fileId) else { throw APIError.notFound(nil) }
        let folder = library.entryDirectory(entry.key).appending(path: dir, directoryHint: .isDirectory)
        let stem = String(format: "page-%04d.", n + 1)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []
        // the first by name of the page's files, without sorting the whole volume per page
        guard let name = names.filter({ $0.hasPrefix(stem) }).min() else { throw APIError.notFound(nil) }
        return try Data(contentsOf: folder.appending(path: name))
    }

    // MARK: private

    private func doneEntries(_ kind: DownloadKey.Kind) async -> [OfflineEntry] {
        await entries().filter { $0.key.kind == kind && $0.state == .done }
    }

    /// The done comic entry and volume directory (`vol-<id>`) whose pages zip is `fileId`.
    private func volume(fileId: Int64) async -> (OfflineEntry, String)? {
        for e in await doneEntries(.comic) {
            if let a = e.assets.first(where: { $0.asset.unzip && $0.asset.fileId == fileId && $0.finished }) {
                return (e, (a.asset.localBase as NSString).deletingLastPathComponent)
            }
        }
        return nil
    }

    /// The saved file of the entry's first asset that matches.
    private func file(_ e: OfflineEntry, _ match: (Asset) -> Bool) async -> URL? {
        guard let i = e.assets.firstIndex(where: { match($0.asset) }) else { return nil }
        return await library.fileURL(e.key, asset: i)
    }

    private func detail<T: Decodable>(_ key: DownloadKey) async -> T? {
        guard let e = await doneEntry(key),
              let url = await file(e, { $0.localBase == "detail" })
        else { return nil }
        return decode(T.self, url)
    }

    private func decode<T: Decodable>(_ type: T.Type, _ url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? APIClient.decoder.decode(T.self, from: data)
    }
}

/// A reader's book source that prefers the saved copy and falls back to the
/// server (`OfflineMedia` first, then `ServerBookSource`).
public struct LocalFirstBookSource: BookSource {
    public let local: OfflineMedia
    public let remote: BookSource

    public init(local: OfflineMedia, remote: BookSource) {
        self.local = local
        self.remote = remote
    }

    public func data(fileId: Int64) async throws -> Data {
        if let d = try? await local.data(fileId: fileId) { return d }
        return try await remote.data(fileId: fileId)
    }

    /// The saved file, else the server's streamed to a temporary file.
    public func file(fileId: Int64, progress: @escaping @Sendable (Double) -> Void) async throws -> BookFileCopy {
        if let f = try? await local.file(fileId: fileId, progress: progress) { return f }
        return try await remote.file(fileId: fileId, progress: progress)
    }

    public func comicPages(fileId: Int64) async throws -> ComicPages {
        if let p = try? await local.comicPages(fileId: fileId) { return p }
        return try await remote.comicPages(fileId: fileId)
    }

    public func comicPage(fileId: Int64, n: Int) async throws -> Data {
        if let d = try? await local.comicPage(fileId: fileId, n: n) { return d }
        return try await remote.comicPage(fileId: fileId, n: n)
    }
}
