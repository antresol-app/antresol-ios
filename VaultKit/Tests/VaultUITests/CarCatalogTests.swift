import Foundation
import Testing
import VaultCore
@testable import VaultUI

@MainActor
@Suite(.serialized, .mediaCenter) struct CarCatalogTests {
    private let defaults = UserDefaults(suiteName: UUID().uuidString)!
    private let tokens = MemoryTokenStore()
    private let root = FileManager.default.temporaryDirectory.appending(path: "vault-car-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let support = FileManager.default.temporaryDirectory.appending(path: "vault-tests-\(UUID().uuidString)")

    private func card(_ id: Int64, _ kind: String, _ title: String, progress: Double = 0) -> Card {
        var c = Card(id: id, kind: kind, title: title)
        c.progress = progress
        return c
    }

    private func json(_ value: some Encodable) throws -> Data { try APIClient.encoder.encode(value) }

    private func albumDetail() throws -> AlbumDetail {
        try APIClient.decoder.decode(AlbumDetail.self, from: FakeServer.capture("album"))
    }

    private func book(progress: BookProgress? = nil) -> BookDetail {
        var b = AudioPlayerTests.book()
        b.progress = progress
        return b
    }

    /// A server with one of each thing the car lists, books to read and comics among them.
    func server() throws -> FakeServer {
        let server = FakeServer()
        server.route("GET /api/books/home", body: try json(BooksHome(shelves: [
            Shelf(id: "reading", title: "Reading", cards: [card(17, "comic", "Comic", progress: 0.5), card(30, "audiobook", "Book", progress: 0.4),
                                                        card(13, "book", "Paper", progress: 0.2)]),
            Shelf(id: "recent", title: "Recent", cards: [card(13, "book", "Paper")]),
        ])))
        server.route("GET /api/music/home", body: try json(MusicHome(shelves: [
            Shelf(id: "recent-albums", title: "New", cards: [card(9, "album", "Fixture Album"), card(20, "album", "Rock")]),
            Shelf(id: "recently-played", title: "Played", cards: [card(20, "album", "Rock")]),
            Shelf(id: "artists", title: "Artists", cards: [card(8, "artist", "Fixture Artist")]),
        ])))
        server.route("GET /api/music/playlists", body: Data(#"{"items":[{"id":5,"name":"Road","trackCount":2}]}"#.utf8))
        server.route("GET /api/books", body: try json(BooksPage(items: [card(30, "audiobook", "Book")], total: 1)))
        server.route("GET /api/music/albums", body: try json(ItemsPage(items: [card(9, "album", "Fixture Album")], total: 1)))
        server.route("GET /api/music/albums/9", body: FakeServer.capture("album"))
        server.route("GET /api/books/30", body: try json(book()))
        server.route("GET /api/music/songs", body: try json(SongsPage(items: try albumDetail().tracks, total: 3)))
        return server
    }

    func signedIn(_ server: FakeServer) async throws -> AppModel {
        let m = AppModel(defaults: defaults, tokens: tokens, session: FakeServer.session(), plainSession: FakeServer.session(),
                         supportDirectory: support)
        m.pathWatch = { _ in {} }
        await m.connect(address: server.base)
        let admin = try #require(try APIClient.decoder.decode([ProfileSummary].self, from: FakeServer.capture("profiles")).first { $0.hasPassword })
        await m.signIn(admin, password: "fixture-admin", deviceName: "iPhone")
        #expect(m.phase == .main)
        server.route("POST /api/auth/media-key", body: Data(#"{"key":"mk-test","expiresAt":"2099-01-01T00:00:00Z"}"#.utf8))
        for id in 10...12 { server.route("GET /api/tracks/\(id)/stream", status: 206, headers: ["Accept-Ranges": "bytes"], body: Data("ab".utf8)) }
        for id in [21, 22] { server.route("GET /api/audio/\(id)", status: 206, headers: ["Accept-Ranges": "bytes"], body: Data("ab".utf8)) }
        m.audio.makeEngine = { FakeAudioEngine() }
        return m
    }

    private func engine() -> DownloadEngine {
        let store = AccountStore(defaults: defaults)
        return DownloadEngine(transport: NullTransport(), libraries: OfflineLibraries(root: root), tokens: tokens,
                              accounts: { store.accounts }, defaults: defaults)
    }

    /// A finished save with its `detail.json`, as the engine leaves it.
    private func save(_ key: DownloadKey, detail: Data, title: String, engine: DownloadEngine, account: ServerAccount) async throws {
        let library = engine.libraries.library(for: account)
        let asset = Asset(remotePath: "/api/x/\(key.id)", localBase: "detail")
        await library.upsert(OfflineEntry(key: key, title: title, subtitle: "", poster: nil, savedAt: Date(), bytes: 0, state: .downloading,
                                          assets: [AssetState(asset: asset)], error: nil, localProgress: nil))
        let temp = root.appending(path: "seed-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try detail.write(to: temp)
        try await library.adoptIncoming(temp, for: TransferID(account: account.storageKey, key: key, asset: 0, path: asset.localBase),
                                        contentType: "application/json")
        #expect(await library.entry(key)?.state == .done)
    }

    /// Signed in with the album (9) and the audiobook (30) saved.
    func withSaves(_ server: FakeServer) async throws -> AppModel {
        let m = try await signedIn(server)
        let e = engine()
        let account = try #require(m.account)
        try await save(DownloadKey(kind: .album, id: 9), detail: FakeServer.capture("album"), title: "Fixture Album", engine: e, account: account)
        try await save(DownloadKey(kind: .audiobook, id: 30),
                       detail: try json(book(progress: BookProgress(fraction: 0.5, positionMs: 2_700_000, durationMs: 5_400_000))),
                       title: "Book", engine: e, account: account)
        m.attach(e)
        return m
    }

    private static let every: [CarDestination] = [
        .home, .library, .books, .playlists, .artists, .albums, .songs, .genres, .favorites, .downloads, .recentAlbums, .recentBooks,
        .savedBooks, .allBooks, .album(9), .album(20), .artist(8), .playlist(5), .book(30),
    ]

    @Test func homeShowsBooksInProgressFirstAsShelves() async throws {
        let m = try await signedIn(try server())
        let page = await CarCatalog(model: m).page(.home, limit: 100)
        #expect(page.title == L10n.tabHome)
        #expect(page.sections.map(\.title) == [L10n.resume, nil, L10n.carRecentlyPlayed, L10n.sortRecent, L10n.playlists])
        #expect(page.sections.map(\.style) == [.shelf, .rows, .shelf, .shelf, .shelf])
        #expect(page.sections.map(\.more) == [nil, nil, nil, .recentAlbums, .playlists])
        #expect(page.sections[0].rows.map(\.id) == ["book:30"])
        #expect(page.sections[0].rows[0].progress == 0.4)
        #expect(page.sections[0].rows[0].action == .play(AudioRequest(.audiobook(bookId: 30, fromMs: nil))))
        #expect(page.sections[1].rows.map(\.action) == [.shuffle(.all)])
        #expect(page.sections[3].rows.map(\.action) == [.open(.album(9)), .open(.album(20))])
    }

    @Test func booksToReadAndComicsNeverAppear() async throws {
        let m = try await signedIn(try server())
        for destination in [CarDestination.home, .books, .allBooks, .recentBooks] {
            let ids = await CarCatalog(model: m).page(destination, limit: 100).rows.map(\.id)
            #expect(!ids.contains("book:13") && !ids.contains("book:17"), "\(destination)")
        }
        let books = await CarCatalog(model: m).page(.books, limit: 100)
        #expect(books.sections.map(\.title) == [L10n.resume, L10n.sortRecent, nil])
        #expect(books.sections[1].more == .recentBooks)
        #expect(books.sections[2].rows.map(\.action) == [.open(.allBooks), .open(.savedBooks)])
    }

    @Test func anAlbumPlaysAllItsSongsFromTheTappedOne() async throws {
        let m = try await signedIn(try server())
        let page = await CarCatalog(model: m).page(.album(9), limit: 100)
        // one cover over and over says nothing: only the shuffle has a picture
        #expect(page.rows.dropFirst().allSatisfy { $0.art == CarArt() })
        let tracks = try albumDetail().tracks
        #expect(page.title == "Fixture Album")
        let rows = try #require(page.sections.last).rows
        #expect(rows.map(\.title) == tracks.map(\.title))
        #expect(rows[1].action == .play(AudioRequest(.tracks(tracks, startIndex: 1))))
        #expect(page.sections.first?.rows.map(\.id) == ["shuffle"])
    }

    @Test func aBookPageHasResumeThenChaptersWithTheTimeLeft() async throws {
        let server = try server()
        server.route("GET /api/books/30", body: try json(book(progress: BookProgress(fraction: 0.5, positionMs: 2_700_000, durationMs: 5_400_000))))
        let m = try await signedIn(server)
        let page = await CarCatalog(model: m).page(.book(30), limit: 100)
        #expect(page.sections.map(\.title) == [nil, L10n.chapters])
        let resume = try #require(page.rows.first)
        #expect(resume.title == L10n.resume)
        #expect(resume.subtitle == L10n.timeLeft(L10n.humanMinutes(45)))
        #expect(resume.progress == 0.5)
        #expect(page.sections[1].rows.map(\.title) == ["One", "Two", "Three"])
        #expect(page.sections[1].rows.map(\.progress) == [nil, 0.5, nil])
        #expect(page.sections[1].rows[2].action == .chapter(bookId: 30, startMs: 3_600_000))
    }

    @Test func favouritesAskForStarredSongs() async throws {
        let server = try server()
        let m = try await signedIn(server)
        _ = await CarCatalog(model: m).page(.favorites, limit: 100)
        #expect(server.requests.contains { $0.path == "/api/music/songs" && $0.value("starred") == "1" })
    }

    @Test func theLimitCountsAllSectionsAndAShelfIsOneRow() async throws {
        let m = try await signedIn(try server())
        let car = CarCatalog(model: m)
        let album = await car.page(.album(9), limit: 2)
        #expect(album.rows.count == 2) // shuffle and one song
        let home = await car.page(.home, limit: 3)
        #expect(home.sections.map(\.title) == [L10n.resume, nil, L10n.carRecentlyPlayed])
        // the song cut off the screen is still in the queue
        let tracks = try albumDetail().tracks
        #expect(album.rows[1].action == .play(AudioRequest(.tracks(tracks, startIndex: 0))))
    }

    @Test func withoutTheServerEveryPageListsOnlyWhatIsSaved() async throws {
        let server = try server()
        let m = try await withSaves(server)
        server.offline.withLock { $0 = true }
        await m.launch()
        #expect(m.serverUnavailable)
        let car = CarCatalog(model: m)
        let allowed: Set<String> = ["album:9", "artist:8", "book:30", "shuffle", "resume", "search"]
        for destination in Self.every {
            let page = await car.page(destination, limit: 100)
            for row in page.rows {
                let kind = row.id.split(separator: ":")[0]
                #expect(allowed.contains(row.id) || ["track", "open", "chapter", "genre"].contains(kind), "\(destination): \(row.id)")
            }
            #expect(!page.sections.isEmpty || page.message == L10n.nothingSaved, "\(destination)")
        }
        let home = await car.page(.home, limit: 100)
        #expect(home.sections.map(\.title) == [L10n.resume, nil, L10n.sortRecent])
        #expect(await car.page(.library, limit: 100).rows.contains { $0.action == .open(.playlists) } == false)
        #expect(await car.page(.library, limit: 100).rows.first?.action == .search)
        #expect(await car.page(.album(20), limit: 100).rows.isEmpty)
    }

    @Test func aFailedRequestShowsTheSavedContent() async throws {
        let server = try server()
        let m = try await withSaves(server)
        server.error("GET /api/music/albums", status: 502, message: "bad gateway")
        let page = await CarCatalog(model: m).page(.albums, limit: 100)
        #expect(page.rows.map(\.id) == ["album:9"])
        #expect(page.message == nil)
    }

    @Test func signedOutSaysSoWithoutSendingAnyoneToThePhone() async throws {
        let m = AppModel(defaults: defaults, tokens: tokens, session: FakeServer.session(), plainSession: FakeServer.session(),
                         supportDirectory: support)
        for destination in Self.every {
            let page = await CarCatalog(model: m).page(destination, limit: 100)
            #expect(page.sections.isEmpty)
            #expect(page.message == L10n.carSignedOut)
        }
        for text in [L10n.carSignedOut, L10n.english[L10n.carSignedOut] ?? ""] {
            #expect(!text.localizedCaseInsensitiveContains("iPhone") && !text.localizedCaseInsensitiveContains("телефон"))
        }
    }

    @Test func searchGroupsWhatIsFound() async throws {
        let server = try server()
        server.route("GET /api/search", body: try json(SearchResult(albums: [card(9, "album", "Road album")],
                                                                     audiobooks: [card(30, "audiobook", "Road book")])))
        let m = try await signedIn(server)
        let page = await CarCatalog(model: m).search("road", limit: 100)
        #expect(page.rows.map(\.id) == ["album:9", "playlist:5", "book:30"])
    }

    @Test func aTapPlaysAndALaterTapWins() async throws {
        let m = try await signedIn(try server())
        let car = CarCatalog(model: m)
        let tracks = try albumDetail().tracks
        // two `async let`s may start in either order: the second tap comes after the first has reached the player
        let first = Task { await car.perform(.play(AudioRequest(.tracks(tracks, startIndex: 0)))) }
        while m.audioTask == nil { await Task.yield() }
        #expect(await car.perform(.play(AudioRequest(.tracks(tracks, startIndex: 2)))))
        _ = await first.value
        #expect(m.audio.currentTrack?.id == tracks[2].id)
        let row = CarRow(id: "x", title: "", trackId: tracks[2].id, action: .open(.home))
        #expect(car.isPlaying(row))
    }

    @Test func aChapterOfTheLoadedBookIsASeek() async throws {
        let server = try server()
        let m = try await signedIn(server)
        let car = CarCatalog(model: m)
        #expect(await car.perform(.chapter(bookId: 30, startMs: 1_800_000)))
        await m.audio.settle()
        #expect(m.audio.time == 1800)
        #expect(await car.perform(.chapter(bookId: 30, startMs: 3_600_000)))
        await m.audio.settle()
        #expect(m.audio.time == 3600)
        #expect(server.requests.filter { $0.path == "/api/books/30" }.count == 1)
        let page = await car.page(.book(30), limit: 100)
        #expect(page.rows.filter { car.isPlaying($0) }.map(\.title) == ["Three"])
    }
}
