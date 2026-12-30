import Foundation
import Testing
import VaultCore
@testable import VaultUI

@MainActor
@Suite(.serialized) struct MusicModelTests {
    private func tracks(_ n: Int) -> [TrackDTO] {
        (0..<n).map { TrackDTO(id: Int64($0 + 1), title: "T\($0)", durationMs: 1000) }
    }

    @Test func albumMetaLine() {
        let card = Card(id: 1, kind: "album", title: "Album")
        var a = AlbumDetail(card: card, artist: ArtistRef(id: 2, name: "Artist"), year: 1988, genres: ["Рок", "Поп"],
                            durationMs: 46 * 60_000, quality: "Lossless · FLAC", tracks: tracks(12))
        #expect(AlbumText.meta(a) == "Рок · 1988 · Lossless")
        #expect(AlbumText.footer(a) == "12 песен, 46 мин")
        a.tracks = tracks(1)
        a.durationMs = 30_000
        #expect(AlbumText.footer(a) == "1 песня, 1 мин")
        a.tracks = tracks(3)
        a.durationMs = 0
        // no album length: the tracks' sum (3 s → at least «1 мин»)
        #expect(AlbumText.footer(a) == "3 песни, 1 мин")
        a.tracks = a.tracks.map { var t = $0; t.durationMs = 0; return t }
        #expect(AlbumText.footer(a) == "3 песни")
        #expect(L10n.songsCount(1) == "1 песня")
        #expect(L10n.songsCount(3) == "3 песни")
        #expect(L10n.songsCount(12) == "12 песен")
        // no genre, no year: only the quality's first word
        a.genres = []
        a.year = 0
        a.quality = "AAC 64 кбит/с"
        #expect(AlbumText.meta(a) == "AAC 64 кбит/с")
    }

    private func book(progress: BookProgress?) -> BookDetail {
        BookDetail(card: Card(id: 7, kind: "audiobook", title: "Book"), kind: "audiobook",
                   files: [BookFile(id: 1, format: "M4B", size: 1, durationMs: 36_000_000)],
                   progress: progress, durationMs: 36_000_000)
    }

    @Test func audiobookPrimaryLabel() {
        // nothing heard yet
        #expect(AudiobookText.primaryLabel(book(progress: nil), live: nil) == "Слушать")
        // 10 h book at 4 h 48 min: 5 h 12 min left
        let at = Int64((4 * 60 + 48) * 60_000)
        #expect(AudiobookText.primaryLabel(book(progress: BookProgress(fraction: 0.48, positionMs: at, durationMs: 36_000_000)), live: nil)
            == "Продолжить · осталось 5 ч 12 мин")
        // heard to the end
        let done = BookProgress(fraction: 1, positionMs: 35_990_000, durationMs: 36_000_000, finished: true)
        #expect(AudiobookText.primaryLabel(book(progress: done), live: nil) == "Начать сначала")
        // loaded in the player: the live position wins, and playing shows «Пауза»
        #expect(AudiobookText.primaryLabel(book(progress: done), live: .init(playing: false, positionMs: at)) == "Продолжить · осталось 5 ч 12 мин")
        #expect(AudiobookText.primaryLabel(book(progress: nil), live: .init(playing: true, positionMs: at)) == "Пауза")
        // within the last minute: at least «1 мин»
        #expect(AudiobookText.primaryLabel(book(progress: nil), live: .init(playing: false, positionMs: 35_970_000)) == "Продолжить · осталось 1 мин")
    }

    @Test func kidEmptyMusicText() {
        #expect(L10n.musicEmpty == "Здесь появится ваша музыка")
        #expect(MusicHomeText.emptyMessage(isKid: true) == "Попросите взрослого добавить музыку.")
        #expect(MusicHomeText.emptyMessage(isKid: false) == "Положите альбомы в папку «Музыка» на сервере")
    }

    @Test func demoMusicRoutes() {
        for r in ["music-home", "album", "artist", "now-playing", "now-playing-book", "audiobook", "queue"] {
            #expect(DemoMode.routes.contains(r))
        }
        #expect(DemoData.firstAlbum() == 9)
        #expect(DemoData.firstAudiobook() == 16)
    }
}

/// The song menu and the player's screen state play real queues, and a
/// play attaches the shared `MPRemoteCommandCenter`. They run inside
/// NowPlayingTests (serialized), so they never switch the commands while
/// `nowPlayingBookCommands` reads them.
extension NowPlayingTests {
    /// A signed-in model on a fake server that streams the album's tracks.
    private func musicModel(_ server: FakeServer) async throws -> AppModel {
        let m = try await AudioPlayerTests().signedIn(server)
        server.route("POST /api/music/star/12", status: 204, body: Data())
        m.audio.makeEngine = { FakeAudioEngine() }
        return m
    }

    @Test func songMenuActions() async throws {
        let album = try APIClient.decoder.decode(AlbumDetail.self, from: FakeServer.capture("album")).tracks
        let three = try #require(album.first { $0.id == 12 })

        // the items, in the web's order; «В избранное» follows the star
        #expect(!three.starred)
        #expect(SongMenuAction.actions(for: three) == [.playNext, .append, .addToPlaylist, .star(false), .artist, .album])
        #expect(SongMenuAction.actions(for: three).map(\.title)
            == ["Воспроизвести следующим", "В конец очереди", "Добавить в плейлист…", "В избранное", "Перейти к артисту", "Перейти к альбому"])
        var starred = three
        starred.starred = true
        #expect(SongMenuAction.actions(for: starred, hide: .album).map(\.title)
            == ["Воспроизвести следующим", "В конец очереди", "Добавить в плейлист…", "Убрать из избранного", "Перейти к артисту"])
        // the device save follows the star (callers pass the song's SongSaveState)
        #expect(SongMenuAction.actions(for: three, save: SongSaveState.notSaved)
            == [.playNext, .append, .addToPlaylist, .star(false), .save, .artist, .album])
        #expect(SongMenuAction.actions(for: three, save: SongSaveState.notSaved).map(\.title)[4] == "Сохранить на устройство")
        #expect(SongMenuAction.actions(for: three, save: .inSavedAlbum) == SongMenuAction.actions(for: three))

        let server = FakeServer()
        let m = try await musicModel(server)
        m.perform(.playAudio(AudioRequest(.tracks(Array(album.prefix(2)), startIndex: 0))))
        await m.audioTask?.value
        await m.audio.settle()
        #expect(m.audio.queue.items.map(\.trackId) == [10, 11])

        // «Воспроизвести следующим» → AudioPlayer.playNext: right after the current track
        await SongMenuAction.playNext.perform(song: three, model: m)
        #expect(m.audio.queue.items.map(\.trackId) == [10, 12, 11])
        #expect(m.audio.queue.index == 0)
        // «В конец очереди» → append
        await SongMenuAction.append.perform(song: three, model: m)
        #expect(m.audio.queue.items.map(\.trackId) == [10, 12, 11, 12])
        // «Перейти к альбому» pushes the album
        m.select(.music)
        await SongMenuAction.album.perform(song: three, model: m)
        #expect(m.paths[.music] == [.album(9)])
        // «В избранное» writes the star, and every menu of the song follows it
        await SongMenuAction.star(three.starred).perform(song: three, model: m)
        #expect(server.requests.contains { $0.method == "POST" && $0.path == "/api/music/star/12" })
        #expect(SongMenuAction.actions(for: m.shown(three)).contains(.star(true)))
        // «Добавить в плейлист…» asks for the sheet
        await SongMenuAction.addToPlaylist.perform(song: three, model: m)
        #expect(m.playlistAsk?.trackIds == [12])
        // offline: the star stays, with the app's words
        m.isOffline = true
        let problem = await SongMenuAction.star(true).perform(song: m.shown(three), model: m)
        #expect(problem == "Не удалось изменить «Избранное». Проверьте связь с сервером.")
        #expect(m.shown(three).starred)
    }

    @Test func songMenuOnEverySurface() async throws {
        let album = try APIClient.decoder.decode(AlbumDetail.self, from: FakeServer.capture("album")).tracks
        let server = FakeServer()
        let m = try await musicModel(server)
        let song = album[2]
        // nothing saved: every surface offers «Сохранить на устройство» after the star
        let want = SongMenuAction.actions(for: song, save: SongSaveState.of(trackId: song.id, center: m.downloadCenter))
        #expect(want == [.playNext, .append, .addToPlaylist, .star(false), .save, .artist, .album])
        #expect(SearchSongRow(song: song, model: m).menuItems == want)
        #expect(QueueRow(track: song, model: m).menuItems == want)
        #expect(NowPlayingMusicTools(song: song, model: m, queueOpen: false, onQueue: {}).menuItems == want)
        // nothing playing: no menu in the player's row
        #expect(NowPlayingMusicTools(song: nil, model: m, queueOpen: false, onQueue: {}).menuItems.isEmpty)
        // a star from any of them shows in all
        await SongMenuAction.star(false).perform(song: song, model: m)
        let starred = SongMenuAction.actions(for: m.shown(song), save: SongSaveState.notSaved)
        #expect(starred.contains(.star(true)))
        #expect(SearchSongRow(song: song, model: m).menuItems == starred)
        #expect(QueueRow(track: song, model: m).menuItems == starred)
        #expect(NowPlayingMusicTools(song: song, model: m, queueOpen: false, onQueue: {}).menuItems == starred)
    }

    @Test func playNextWithNothingPlayingStarts() async throws {
        let album = try APIClient.decoder.decode(AlbumDetail.self, from: FakeServer.capture("album")).tracks
        let server = FakeServer()
        let m = try await musicModel(server)
        #expect(m.audio.content == nil)
        await SongMenuAction.playNext.perform(song: album[2], model: m)
        await m.audioTask?.value
        await m.audio.settle()
        #expect(m.audio.queue.items.map(\.trackId) == [12])
        #expect(m.audio.content == .music)
    }

    @Test func nowPlayingStateFollowsPlayer() async throws {
        let album = try APIClient.decoder.decode(AlbumDetail.self, from: FakeServer.capture("album")).tracks
        let server = FakeServer()
        let m = try await musicModel(server)
        #expect(NowPlayingState(m.audio) == nil)
        m.perform(.playAudio(AudioRequest(.tracks(album, startIndex: 1))))
        await m.audioTask?.value
        await m.audio.settle()
        let s = try #require(NowPlayingState(m.audio))
        #expect(s.title == "Two")
        #expect(s.subtitle == "Fixture Artist")
        #expect(!s.book)
        #expect(s.lossless)
        #expect(m.audio.queue.repeatMode == .off)
        m.audio.cycleRepeat()
        #expect(m.audio.queue.repeatMode == .all)
        m.audio.cycleRepeat()
        #expect(m.audio.queue.repeatMode == .one)
        let mini = try #require(MiniPlayerState(m.audio))
        #expect(mini.title == "Two")
        #expect(QueueText.upcoming(m.audio).map(\.track.id) == [12])
        // a tap in «Очередь» plays that song; the order stays
        m.audio.pause()
        await m.audio.jump(to: 0)
        await m.audio.settle()
        #expect(m.audio.queue.index == 0)
        #expect(m.audio.queue.items.map(\.trackId) == [10, 11, 12])
        #expect(m.audio.isPlaying)
        #expect(QueueText.upcoming(m.audio).map(\.track.id) == [11, 12])
    }
}

// MARK: - shuffle

extension MusicModelTests {
    @Test func genreRowTiles() {
        let genres = (1...20).map { GenreDTO(name: "Жанр \($0)", albums: 1, songs: $0) }
        let tiles = GenreRow.tiles(genres)
        // every genre, no cap
        #expect(tiles.count == 20)
        #expect(tiles.map(\.name) == genres.map(\.name))
        #expect(GenreRow.tiles([GenreDTO(name: "Рок", albums: 1, songs: 3)]).first?.label == "Перемешать «Рок»")
        #expect(GenreRow.tiles([]).isEmpty)
    }

    @Test func shuffleStrings() {
        #expect(L10n.genres == "Жанры")
        #expect(L10n.shuffleAll == "Перемешать все")
        #expect(L10n.shuffleFailed == "Не удалось перемешать песни. Проверьте связь с сервером.")
    }
}

extension NowPlayingTests {
    private func shuffleModel(_ server: FakeServer) async throws -> AppModel {
        let m = try await AudioPlayerTests().signedIn(server)
        m.audio.makeEngine = { FakeAudioEngine() }
        let tracks = try APIClient.decoder.decode(ShuffleBody.self, from: FakeServer.capture("music-shuffle")).tracks
        for t in tracks { server.route("GET /api/tracks/\(t.id)/stream", status: 206, headers: ["Accept-Ranges": "bytes"], body: Data("ab".utf8)) }
        return m
    }

    private struct ShuffleBody: Decodable { var tracks: [TrackDTO] }

    @Test func shufflePlaysOnline() async throws {
        let server = FakeServer()
        server.route("GET /api/music/shuffle", body: FakeServer.capture("music-shuffle"))
        let m = try await shuffleModel(server)
        let want = try APIClient.decoder.decode(ShuffleBody.self, from: FakeServer.capture("music-shuffle")).tracks
        await m.shuffle(.genre("Рок"))
        await m.audioTask?.value
        await m.audio.settle()
        let asked = server.requests.filter { $0.path == "/api/music/shuffle" }
        #expect(asked.count == 1)
        #expect(asked.first?.value("source") == "genre")
        #expect(asked.first?.value("genre") == "Рок")
        #expect(want.count == 3)
        #expect(Set(m.audio.queue.items.map(\.trackId)) == Set(want.map(\.id)))
        #expect(m.audio.queue.items.count == 3)
        #expect(m.audio.queue.isShuffled)
        #expect(m.audio.content == .music)
        #expect(m.audio.error == nil)
    }

    @Test func shuffleFailureShowsError() async throws {
        let server = FakeServer()
        server.error("GET /api/music/shuffle", status: 503, message: "Сервер перегружен")
        let m = try await shuffleModel(server)
        await m.shuffle(.all)
        #expect(m.audio.toast == "Сервер перегружен")
        #expect(m.audio.content == nil)
        // the network is gone while online: nothing saved to fall back to
        server.failure.withLock { $0 = .cannotConnectToHost }
        await m.shuffle(.artist(8))
        #expect(m.audio.toast == L10n.shuffleFailed)
        #expect(m.audio.content == nil)
    }

    /// A signed-in model with album 9 saved on the device (genre «Рок»):
    /// its page and its three tracks.
    private func savedAlbumModel(_ server: FakeServer) async throws -> AppModel {
        let m = try await shuffleModel(server)
        let account = try #require(m.account)
        let root = FileManager.default.temporaryDirectory.appending(path: "vault-shuffle-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let engine = DownloadEngine(transport: NullTransport(), libraries: OfflineLibraries(root: root), tokens: MemoryTokenStore(),
                                    accounts: { [account] }, defaults: defaults)
        let json = Data(String(decoding: FakeServer.capture("album"), as: UTF8.self)
            .replacingOccurrences(of: #""genres": []"#, with: #""genres": ["Рок"]"#).utf8)
        let album = try APIClient.decoder.decode(AlbumDetail.self, from: json)
        #expect(album.genres == ["Рок"])
        let key = DownloadKey(kind: .album, id: album.card.id)
        let assets = [Asset(remotePath: "/api/music/albums/\(album.card.id)", localBase: "detail")]
            + album.tracks.map { Asset(remotePath: "/api/tracks/\($0.id)/stream", localBase: "track-\($0.id)", fileId: $0.fileId) }
        let library = engine.libraries.library(for: account)
        await library.upsert(OfflineEntry(key: key, title: album.card.title, subtitle: "", poster: nil, savedAt: Date(), bytes: 0,
                                          state: .downloading, assets: assets.map { AssetState(asset: $0) }, error: nil, localProgress: nil))
        for (i, asset) in assets.enumerated() {
            let temp = root.appending(path: "seed-\(UUID().uuidString)")
            try (i == 0 ? json : Data("aac \(i)".utf8)).write(to: temp)
            try await library.adoptIncoming(temp, for: TransferID(account: account.storageKey, key: key, asset: i, path: asset.localBase),
                                            contentType: i == 0 ? "application/json" : "audio/aac")
        }
        #expect(await library.entry(key)?.state == .done)
        m.attach(engine)
        await m.downloadCenter.refresh()
        #expect(m.downloadCenter.saved.count == 1)
        return m
    }

    @Test func offlineShuffleSavedTracks() async throws {
        let server = FakeServer()
        let m = try await savedAlbumModel(server)
        let saved = try APIClient.decoder.decode(AlbumDetail.self, from: FakeServer.capture("album")).tracks.map(\.id)
        server.offline.withLock { $0 = true }
        m.isOffline = true
        let before = server.requests.count

        await m.shuffle(.all)
        await m.audioTask?.value
        await m.audio.settle()
        #expect(Set(m.audio.queue.items.map(\.trackId)) == Set(saved))
        #expect(m.audio.queue.items.count == 3)
        #expect(m.audio.queue.isShuffled)
        #expect(m.audio.error == nil)
        // offline: no shuffle request went out
        #expect(!server.requests.dropFirst(before).contains { $0.path == "/api/music/shuffle" })

        // a genre: the saved albums that have it, case-insensitively
        m.audio.stop()
        await m.shuffle(.genre("рок"))
        await m.audioTask?.value
        await m.audio.settle()
        #expect(Set(m.audio.queue.items.map(\.trackId)) == Set(saved))
        #expect(m.audio.queue.isShuffled)

        // the album artist (8) has them; another artist has nothing saved
        #expect(await m.downloadCenter.savedTracks(for: .artist(8)).map(\.id).sorted() == saved.sorted())
        #expect(await m.downloadCenter.savedTracks(for: .genre("Джаз")).isEmpty)
        await m.shuffle(.artist(999))
        #expect(m.audio.toast == L10n.shuffleFailed)
    }

    @Test func offlineShuffleStartsAtARandomSong() async throws {
        let server = FakeServer()
        let m = try await savedAlbumModel(server)
        let saved = try APIClient.decoder.decode(AlbumDetail.self, from: FakeServer.capture("album")).tracks.map(\.id)
        server.offline.withLock { $0 = true }
        m.isOffline = true
        var firsts: [Int64] = []
        for seed: UInt64 in [0, 1, 2, 4] {
            m.shuffleSeed = { seed }
            await m.shuffle(.all)
            await m.audioTask?.value
            await m.audio.settle()
            #expect(m.audio.queue.isShuffled)
            #expect(Set(m.audio.queue.items.map(\.trackId)) == Set(saved))
            firsts.append(try #require(m.audio.queue.items.first?.trackId))
            m.audio.stop()
        }
        // album order is 10, 11, 12: the seed picks the first song
        #expect(firsts == [saved[0], saved[1], saved[2], saved[1]])
        // a real run is not stuck on one song
        m.shuffleSeed = { UInt64.random(in: 0...UInt64.max) }
        var seen = Set<Int64>()
        for _ in 0..<30 {
            await m.shuffle(.all)
            await m.audioTask?.value
            if let id = m.audio.queue.items.first?.trackId { seen.insert(id) }
            m.audio.stop()
        }
        #expect(seen.count > 1)
    }

    @Test func onlineShuffleFallsBackToSavedWhenTheServerIsGone() async throws {
        let server = FakeServer()
        let m = try await savedAlbumModel(server)
        server.failure.withLock { $0 = .cannotConnectToHost }
        await m.shuffle(.all)
        await m.audioTask?.value
        await m.audio.settle()
        #expect(m.audio.queue.items.count == 3)
        #expect(m.audio.queue.isShuffled)
        #expect(m.isOffline)
    }
}

// MARK: - favourites and playlists

extension MusicModelTests {
    private func song(_ id: Int64, _ title: String, starred: Bool = true) -> TrackDTO {
        TrackDTO(id: id, title: title, artist: "Fixture Artist", artistId: 8, albumId: 9, album: "Fixture Album", durationMs: 5000,
                 starred: starred)
    }

    private func json(_ value: some Encodable) throws -> Data { try APIClient.encoder.encode(value) }

    @Test func addToPlaylistAppends() async throws {
        let server = FakeServer()
        let m = try await AudioPlayerTests().signedIn(server)
        let road = PlaylistDTO(id: 5, name: "Дорога", trackCount: 3)
        server.route("GET /api/music/playlists", body: try json(["items": [road, PlaylistDTO(id: 6, name: "Утро")]]))
        server.route("PATCH /api/music/playlists/5", body: try json(PlaylistDTO(id: 5, name: "Дорога", trackCount: 4)))
        let sheet = AddToPlaylistModel(api: try #require(m.api), trackIds: [42])
        await sheet.load()
        #expect(sheet.playlists.map(\.name) == ["Дорога", "Утро"])
        #expect(sheet.loadError == nil)
        // a tap on «Дорога»: PATCH {"append":[42]}, then the toast
        let toast = await sheet.add(to: road)
        #expect(toast == "Добавлено в «Дорога»")
        let patch = try #require(server.requests.last)
        #expect(patch.method == "PATCH")
        #expect(patch.path == "/api/music/playlists/5")
        #expect(patch.json?["append"] as? [Int] == [42])
        #expect(sheet.error == nil)
        // the server refuses with no words: the web's text, no toast
        server.route("PATCH /api/music/playlists/5", status: 500, body: Data())
        #expect(await sheet.add(to: road) == nil)
        #expect(sheet.error == "Не удалось добавить песню")
        #expect(!sheet.busy)
        // the server's own words win
        server.error("PATCH /api/music/playlists/5", status: 400, message: "Слишком много песен")
        #expect(await sheet.add(to: road) == nil)
        #expect(sheet.error == "Слишком много песен")
        // the list fails to load
        server.route("GET /api/music/playlists", status: 500, body: Data())
        let failed = AddToPlaylistModel(api: try #require(m.api), trackIds: [42])
        await failed.load()
        #expect(failed.loadError == "Не удалось загрузить плейлисты")
    }

    @Test func addToPlaylistCreates() async throws {
        let server = FakeServer()
        let m = try await AudioPlayerTests().signedIn(server)
        server.route("POST /api/music/playlists", body: try json(PlaylistDTO(id: 7, name: "Вечер", trackCount: 1)))
        let sheet = AddToPlaylistModel(api: try #require(m.api), trackIds: [42])
        let before = server.requests.count
        // a blank name: the hint, no request
        #expect(await sheet.create(name: "   ") == nil)
        #expect(sheet.error == "Введите название плейлиста")
        #expect(server.requests.count == before)
        // «Вечер» (trimmed): POST {"name":"Вечер","trackIds":[42]}
        #expect(await sheet.create(name: " Вечер ") == "Добавлено в «Вечер»")
        let post = try #require(server.requests.last)
        #expect(post.method == "POST")
        #expect(post.path == "/api/music/playlists")
        #expect(post.json?["name"] as? String == "Вечер")
        #expect(post.json?["trackIds"] as? [Int] == [42])
        #expect(sheet.error == nil)
        // an empty answer (demo mode): the typed name
        server.route("POST /api/music/playlists", status: 204, body: Data())
        #expect(await sheet.create(name: "Ночь") == "Добавлено в «Ночь»")
        // a failure
        server.route("POST /api/music/playlists", status: 500, body: Data())
        #expect(await sheet.create(name: "Ночь") == nil)
        #expect(sheet.error == "Не удалось создать плейлист")
    }

    @Test func favoritesRemovesOnUnstar() async throws {
        let server = FakeServer()
        let m = try await AudioPlayerTests().signedIn(server)
        let t1 = song(1, "One"), t3 = song(3, "Three")
        server.route("GET /api/music/songs", body: try json(SongsPage(items: [t1, t3], total: 2)))
        server.route("DELETE /api/music/star/1", status: 204, body: Data())
        server.route("POST /api/music/star/1", status: 204, body: Data())
        let list = PagedList<TrackDTO>()
        await list.load(model: m, fallback: L10n.songsLoadFailed, FavoritesView.fetch)
        #expect(server.requests.last?.value("starred") == "1")
        #expect(FavoritesView.visible(list.items, model: m).map(\.id) == [1, 3])
        // «Убрать из избранного» on t1: its row goes
        #expect(await SongMenuAction.star(true).perform(song: t1, model: m) == nil)
        #expect(server.requests.contains { $0.method == "DELETE" && $0.path == "/api/music/star/1" })
        #expect(FavoritesView.visible(list.items, model: m).map(\.id) == [3])
        // starred again (from another screen): back in the list
        #expect(await SongMenuAction.star(false).perform(song: m.shown(t1), model: m) == nil)
        #expect(FavoritesView.visible(list.items, model: m).map(\.id) == [1, 3])
        // a refused unstar puts the row back
        server.route("DELETE /api/music/star/3", status: 500, body: Data())
        #expect(await SongMenuAction.star(true).perform(song: t3, model: m) == "Не удалось изменить «Избранное». Проверьте связь с сервером.")
        #expect(FavoritesView.visible(list.items, model: m).map(\.id) == [1, 3])
    }

    @Test func musicLinksIncludeFavorites() {
        #expect(MusicHomeText.links.map(\.title) == ["Плейлисты", "Артисты", "Все альбомы", "Песни", "Избранное"])
        #expect(MusicHomeText.links.last?.route == .favorites)
    }

    @Test func favoritesStrings() {
        let own = [L10n.addToFavorites, L10n.removeFromFavorites, L10n.favorites, L10n.favoritesEmpty, L10n.favoritesFailed]
        #expect(own == ["В избранное", "Убрать из избранного", "Избранное", "Здесь появятся избранные песни",
                        "Не удалось изменить «Избранное». Проверьте связь с сервером."])
        let sheet = [L10n.addToPlaylistMenu, L10n.addToPlaylist, L10n.newPlaylistMenu, L10n.newPlaylist, L10n.playlistName, L10n.create,
                     L10n.cancel, L10n.addSongFailed, L10n.createPlaylistFailed, L10n.playlistsLoadFailed, L10n.enterPlaylistName]
        #expect(sheet == ["Добавить в плейлист…", "Добавить в плейлист", "Новый плейлист…", "Новый плейлист", "Название", "Создать",
                          "Отменить", "Не удалось добавить песню", "Не удалось создать плейлист", "Не удалось загрузить плейлисты",
                          "Введите название плейлиста"])
        #expect(L10n.addedTo("Дорога") == "Добавлено в «Дорога»")
    }

    @Test func demoFavoritesRoutes() {
        for r in ["favorites", "add-to-playlist", "search-songs"] { #expect(DemoMode.routes.contains(r)) }
    }
}

// MARK: - a single song on the device

extension NowPlayingTests {
    /// Fixture Album's artist, a song that is not on the album's page.
    static let song42 = TrackDTO(id: 42, title: "Forty-two", artist: "Fixture Artist", artistId: 8, albumId: 9, album: "Fixture Album",
                                 durationMs: 5000, fileId: 42, cover: "/api/images/local/9/poster")

    /// A signed-in model with an engine and nothing saved.
    private func engineModel(_ server: FakeServer) async throws -> (AppModel, OfflineLibrary, URL) {
        let m = try await shuffleModel(server)
        let account = try #require(m.account)
        let root = FileManager.default.temporaryDirectory.appending(path: "vault-song \(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let engine = DownloadEngine(transport: NullTransport(), libraries: OfflineLibraries(root: root), tokens: MemoryTokenStore(),
                                    accounts: { [account] }, defaults: UserDefaults(suiteName: UUID().uuidString)!,
                                    session: FakeServer.session(), plainSession: FakeServer.session())
        m.attach(engine)
        return (m, engine.libraries.library(for: account), root)
    }

    /// Saves `key` as the engine leaves it: `detail.json`, then one audio file per `songs` id.
    /// `done: false` leaves the songs unfinished (still saving).
    private func seed(_ library: OfflineLibrary, _ key: DownloadKey, detail: Data, songs: [Int64], root: URL, done: Bool = true) async throws {
        let account = library.account
        let assets = [Asset(remotePath: DownloadPlan.detailPath(key), localBase: "detail")]
            + songs.map { Asset(remotePath: "/api/tracks/\($0)/stream", localBase: "track-\($0)", fileId: $0) }
        await library.upsert(OfflineEntry(key: key, title: "Saved", subtitle: "", poster: nil, savedAt: Date(), bytes: 0, state: .downloading,
                                          assets: assets.map { AssetState(asset: $0) }, error: nil, localProgress: nil))
        for (i, asset) in assets.enumerated() where i == 0 || done {
            let temp = root.appending(path: "seed-\(UUID().uuidString)")
            try (i == 0 ? detail : Data("aac \(i)".utf8)).write(to: temp)
            try await library.adoptIncoming(temp, for: TransferID(account: account.storageKey, key: key, asset: i, path: asset.localBase),
                                            contentType: i == 0 ? "application/json" : "audio/aac")
        }
        #expect(await library.entry(key)?.state == (done ? .done : .downloading))
    }

    private func albumJSON() -> Data {
        Data(String(decoding: FakeServer.capture("album"), as: UTF8.self)
            .replacingOccurrences(of: #""genres": []"#, with: #""genres": ["Рок"]"#).utf8)
    }

    @Test func songMenuSaveStates() async throws {
        let server = FakeServer()
        let (m, library, root) = try await engineModel(server)
        let center = m.downloadCenter
        let song = Self.song42
        let key = DownloadKey(kind: .track, id: 42)
        await center.refresh()
        #expect(SongSaveState.of(trackId: 42, center: center) == .notSaved)
        #expect(SongMenuAction.actions(for: song, save: .notSaved).contains(.save))
        #expect(SongMenuAction.save.title == "Сохранить на устройство")
        #expect(DownloadRequest.track(song) == DownloadRequest(key: key, title: "Forty-two", subtitle: "Fixture Artist",
                                                              poster: "/api/images/local/9/poster"))

        // saving → «Отменить сохранение»
        try await seed(library, key, detail: try APIClient.encoder.encode(song), songs: [42], root: root, done: false)
        await center.refresh()
        #expect(SongSaveState.of(trackId: 42, center: center) == .saving)
        let saving = SongMenuAction.actions(for: song, save: SongSaveState.of(trackId: 42, center: center))
        #expect(saving == [.playNext, .append, .addToPlaylist, .star(false), .cancelSave, .artist, .album])
        #expect(SongMenuAction.cancelSave.title == "Отменить сохранение")

        // saved → «Удалить с устройства»
        await library.remove(key)
        try await seed(library, key, detail: try APIClient.encoder.encode(song), songs: [42], root: root)
        await center.refresh()
        #expect(SongSaveState.of(trackId: 42, center: center) == .saved)
        #expect(SongMenuAction.actions(for: song, save: .saved).contains(.removeSaved))
        #expect(SongMenuAction.removeSaved.title == "Удалить с устройства")
        await SongMenuAction.removeSaved.perform(song: song, model: m)
        await center.lastAction?.value
        #expect(await library.entry(key) == nil)
        #expect(SongSaveState.of(trackId: 42, center: center) == .notSaved)

        // a song of a saved album only: no save item
        try await seed(library, DownloadKey(kind: .album, id: 9), detail: albumJSON(), songs: [10, 11, 12], root: root)
        await center.refresh()
        #expect(SongSaveState.of(trackId: 11, center: center) == .inSavedAlbum)
        let album = try APIClient.decoder.decode(AlbumDetail.self, from: FakeServer.capture("album")).tracks
        let eleven = try #require(album.first { $0.id == 11 })
        #expect(SongMenuAction.actions(for: eleven, save: .inSavedAlbum) == [.playNext, .append, .addToPlaylist, .star(false), .artist, .album])
        #expect(SongSaveState.of(trackId: 42, center: center) == .notSaved)

        // offline: saving needs the server; cancelling and removing do not
        #expect(SongMenuAction.save.disabled(offline: true))
        #expect(!SongMenuAction.save.disabled(offline: false))
        #expect(!SongMenuAction.cancelSave.disabled(offline: true))
        #expect(!SongMenuAction.removeSaved.disabled(offline: true))

        // «Сохранить на устройство» goes to the engine as `track:42`
        server.route("GET /api/music/tracks/42", body: try APIClient.encoder.encode(song))
        await SongMenuAction.save.perform(song: song, model: m)
        await center.lastAction?.value
        #expect(server.requests.contains { $0.path == "/api/music/tracks/42" })
        #expect(await library.entry(key)?.assets.map(\.asset.localBase) == ["detail", "cover", "track-42"])
        #expect(SongSaveState.of(trackId: 42, center: center) == .saving)
        center.cancel(key)
        await center.lastAction?.value
    }

    @Test func offlineShuffleIncludesSavedSongs() async throws {
        let server = FakeServer()
        let (m, library, root) = try await engineModel(server)
        try await seed(library, DownloadKey(kind: .track, id: 42), detail: try APIClient.encoder.encode(Self.song42), songs: [42], root: root)
        await m.downloadCenter.refresh()
        server.offline.withLock { $0 = true }
        m.isOffline = true

        await m.shuffle(.all)
        await m.audioTask?.value
        await m.audio.settle()
        #expect(m.audio.queue.items.map(\.trackId) == [42])
        #expect(m.audio.error == nil)
        m.audio.stop()
        await m.shuffle(.artist(8))
        await m.audioTask?.value
        await m.audio.settle()
        #expect(m.audio.queue.items.map(\.trackId) == [42])
        m.audio.stop()

        // with its album saved too, the song is in the list once
        try await seed(library, DownloadKey(kind: .album, id: 9), detail: albumJSON(), songs: [10, 11, 12], root: root)
        await m.downloadCenter.refresh()
        #expect(await m.downloadCenter.savedTracks(for: .all).map(\.id).sorted() == [10, 11, 12, 42])
        var both = Self.song42
        both.id = 10
        try await seed(library, DownloadKey(kind: .track, id: 10), detail: try APIClient.encoder.encode(both), songs: [10], root: root)
        await m.downloadCenter.refresh()
        #expect(await m.downloadCenter.savedTracks(for: .all).map(\.id).sorted() == [10, 11, 12, 42])
    }

    @Test func offlineGenreShuffleSkipsSingleSongs() async throws {
        let server = FakeServer()
        let (m, library, root) = try await engineModel(server)
        try await seed(library, DownloadKey(kind: .track, id: 42), detail: try APIClient.encoder.encode(Self.song42), songs: [42], root: root)
        await m.downloadCenter.refresh()
        server.offline.withLock { $0 = true }
        m.isOffline = true
        #expect(await m.downloadCenter.savedTracks(for: .genre("Рок")).isEmpty)
        await m.shuffle(.genre("Рок"))
        #expect(m.audio.toast == L10n.shuffleFailed)
        #expect(m.audio.content == nil)
    }
}

/// Final review fixes: the song menu from the player, a blocked profile,
/// the toast beside the player's error, late star answers, stale sheets.
extension NowPlayingTests {
    @Test func goToFromThePlayerCollapsesIt() async throws {
        let server = FakeServer()
        let m = try await AudioPlayerTests().signedIn(server)
        let song = try #require(try AudioPlayerTests().album().first { $0.id == 12 })
        m.select(.music)
        // iPad / Mac: the player collapses, a wide queue column stays
        m.nowPlayingOpen = true
        m.queueOpen = true
        await SongMenuAction.album.perform(song: song, model: m)
        #expect(!m.nowPlayingOpen)
        #expect(m.queueOpen)
        #expect(m.paths[.music] == [.album(9)])
        // iPhone: the queue swap goes too, so the next open shows the cover
        m.setCompactWidth(true)
        m.nowPlayingOpen = true
        await SongMenuAction.artist.perform(song: song, model: m)
        #expect(!m.nowPlayingOpen)
        #expect(!m.queueOpen)
        #expect(m.paths[.music]?.last == .artist(song.artistId))
    }

    @Test func blockedProfileSongMenuIsReadOnly() async throws {
        let server = FakeServer()
        let m = try await AudioPlayerTests().signedIn(server)
        let song = try #require(try AudioPlayerTests().album().first { $0.id == 12 })
        m.playlistAsk = PlaylistAsk(trackIds: [12])
        m.phase = .blocked("Только дома")
        #expect(!m.isOffline)
        #expect(m.serverUnavailable)
        // an ask left from the main screen does not pop up when it comes back
        #expect(m.playlistAsk == nil)
        // the menu's server items are off, the saved-song ones are not
        for action in SongMenuAction.actions(for: song, save: .notSaved) {
            #expect(action.disabled(offline: m.serverUnavailable) == action.needsServer, "\(action)")
        }
        // and a star is refused without a request
        let problem = await SongMenuAction.star(false).perform(song: song, model: m)
        #expect(problem == L10n.favoritesFailed)
        #expect(!server.requests.contains { $0.path.hasPrefix("/api/music/star") })
        #expect(!m.shown(song).starred)
    }

    @Test func toastKeepsThePlayersError() async throws {
        let server = FakeServer()
        let m = try await AudioPlayerTests().signedIn(server)
        let engine = FakeAudioEngine()
        let p = AudioPlayerTests().player(m, engine)
        await AudioPlayerTests().play(m, try AudioPlayerTests().album())
        // three failures in a row: music stops with the player's error
        for _ in 1...3 {
            engine.becomeReady()
            engine.fail()
            await p.settle()
            engine.becomeReady()
            engine.fail()
            await p.settle()
        }
        #expect(p.error == L10n.musicStopped)
        // a failed star or shuffle shows its own toast; the player's error stays
        p.showError("Сервер перегружен")
        #expect(p.toast == "Сервер перегружен")
        #expect(p.error == L10n.musicStopped)
    }

    @Test func lateStarRefreshDoesNotUndoAToggle() async throws {
        let server = FakeServer()
        let m = try await AudioPlayerTests().signedIn(server)
        server.route("POST /api/music/star/12", status: 204, body: Data())
        let song = try #require(try AudioPlayerTests().album().first { $0.id == 12 })
        #expect(!song.starred)
        // the server's answer (not starred) comes late
        let body = try APIClient.encoder.encode(song)
        server.respond { seen in
            seen.path == "/api/music/tracks/12" ? ((200, ["Content-Type": "application/json"], body), 0.5) : nil
        }
        let refresh = Task { await m.refreshStar(of: 12) }
        try await Task.sleep(for: .milliseconds(100))
        await SongMenuAction.star(false).perform(song: song, model: m)
        #expect(m.shown(song).starred)
        await refresh.value
        #expect(server.requests.contains { $0.path == "/api/music/tracks/12" })
        #expect(m.shown(song).starred) // the toggle wins
        // with no toggle in between, the answer is taken
        server.respond(nil)
        server.route("GET /api/music/tracks/12", body: body)
        await m.refreshStar(of: 12)
        #expect(!m.shown(song).starred)
    }

    @Test func closingAnOldPlaylistSheetKeepsANewOne() {
        let m = AppModel(defaults: UserDefaults(suiteName: UUID().uuidString)!, tokens: MemoryTokenStore(),
                         session: FakeServer.session(), plainSession: FakeServer.session(),
                         supportDirectory: FileManager.default.temporaryDirectory.appending(path: "vault-tests-\(UUID().uuidString)"))
        let old = PlaylistAsk(trackIds: [1])
        let new = PlaylistAsk(trackIds: [2])
        m.playlistAsk = new
        m.endPlaylistAsk(old.id) // the first sheet's request finished late
        #expect(m.playlistAsk == new)
        m.endPlaylistAsk(new.id)
        #expect(m.playlistAsk == nil)
    }

    /// A 401 is the server's message in the player (a 4 s toast) plus an
    /// `/api/me` check; only its 401 signs the profile out.
    @Test func shuffleAfterA401ChecksTheSession() async throws {
        let server = FakeServer()
        server.error("GET /api/music/shuffle", status: 401, message: "Войдите снова")
        let m = try await AudioPlayerTests().signedIn(server)
        server.error("GET /api/me", status: 401, message: "Войдите снова")
        await m.shuffle(.all)
        await m.sessionCheck?.value
        #expect(m.phase == .profiles)
        #expect(m.audio.toast == "Войдите снова")
        #expect(m.audio.error == nil)
    }
}

// MARK: - queue and playlist editing

extension MusicModelTests {
    @Test func queueHistoryMoveAndClear() async throws {
        let album = try APIClient.decoder.decode(AlbumDetail.self, from: FakeServer.capture("album")).tracks
        let server = FakeServer()
        let m = try await AudioPlayerTests().signedIn(server)
        m.audio.makeEngine = { FakeAudioEngine() }
        m.perform(.playAudio(AudioRequest(.tracks(album, startIndex: 1))))
        await m.audioTask?.value
        await m.audio.settle()
        #expect(QueueText.history(m.audio).map(\.track.id) == [10])
        // a List drag inside «Далее» maps onto the queue (after the current one)
        let down = QueueText.queueMove(source: 0, destination: 2, base: 2)
        #expect(down.from == 2 && down.to == 3)
        let up = QueueText.queueMove(source: 1, destination: 0, base: 2)
        #expect(up.from == 3 && up.to == 2)
        #expect(QueueText.upcoming(m.audio).map(\.track.id) == [12])
        m.audio.clearUpcoming()
        #expect(QueueText.upcoming(m.audio).isEmpty)
        #expect(m.audio.queue.items.map(\.trackId) == [10, 11])
        #expect(m.audio.queue.index == 1)
    }

    /// A queue row is its song, not its place: a removed row is the one that goes, and a song that is in the
    /// queue twice has one row in «История» and another in «Далее».
    @Test func queueRowsKeepTheirIdentity() async throws {
        let album = try APIClient.decoder.decode(AlbumDetail.self, from: FakeServer.capture("album")).tracks
        let server = FakeServer()
        let m = try await AudioPlayerTests().signedIn(server)
        m.audio.makeEngine = { FakeAudioEngine() }
        m.perform(.playAudio(AudioRequest(.tracks(album + album.prefix(1), startIndex: 1))))
        await m.audioTask?.value
        await m.audio.settle()
        #expect(QueueText.history(m.audio).map(\.id) == ["10-0"])
        #expect(QueueText.upcoming(m.audio).map(\.id) == ["12-0", "10-1"])
        await m.audio.remove(at: 2)
        #expect(QueueText.upcoming(m.audio).map(\.id) == ["10-1"])
        #expect(QueueText.upcoming(m.audio).map(\.index) == [2])
    }

    @Test func playlistPositionsFollowEdits() throws {
        let json = #"{"playlist":{"id":7,"name":"Дорога","trackCount":3,"durationMs":0,"covers":[]},"tracks":[{"id":1,"idx":0},{"id":2,"idx":2},{"id":3,"idx":3}]}"#
        var d = try APIClient.decoder.decode(PlaylistDetail.self, from: Data(json.utf8))
        #expect(d.positions == [0, 2, 3])
        // move the first song to the end: the old positions in the new order (web Playlist.tsx)
        #expect(d.move(fromOffsets: IndexSet(integer: 0), toOffset: 3) == [2, 3, 0])
        #expect(d.tracks.map(\.id) == [2, 3, 1])
        #expect(d.positions == [0, 2, 3])
        d.remove(at: 1)
        #expect(d.tracks.map(\.id) == [2, 1])
        #expect(d.positions == [0, 2])
        // in the list and in its editor a row's identity is the song and its occurrence, not its place: the rows below a removed one keep theirs
        #expect(PlaylistView.rows(d.tracks).map(\.id) == ["2-0", "1-0"])
        #expect(PlaylistView.rows(d.tracks + d.tracks).map(\.id) == ["2-0", "1-0", "2-1", "1-1"])
        #expect(PlaylistView.rows(d.tracks).map(\.index) == [0, 1])
    }

    @Test func trackMenusSplitByKind() {
        let audio = [AudioTrack(index: 1, codec: "eac3", lang: "rus", title: "Дубляж", channels: 6),
                     AudioTrack(index: 2, codec: "aac", lang: "eng", title: "", channels: 2)]
        let m = TracksModel(audio: audio, audioIndex: 2, subtitles: [], subIndex: -1, quality: "auto", qualityInfo: nil)
        #expect(m.audio.map(\.title) == ["Русский", "Английский"])
        #expect(m.audio.first?.detail == "Дубляж · 5.1")
        #expect(!m.hasSubtitles)
        let local = TracksModel(localSubtitles: ["English"], subIndex: 0, localAudio: ["Русский", "English"], audioIndex: 1)
        #expect(local.audio.map(\.checked) == [false, true])
        #expect(local.subtitles.contains { $0.checked && $0.id >= 0 } && local.qualities.isEmpty)
    }

    @Test func lrcLyrics() {
        let lines = LRC.parse("[ar:X]\n[00:01.50]One\n[00:03.00][00:10.00]Two\n[offset:+500]") ?? []
        #expect(lines.map(\.text) == ["One", "Two", "Two"])
        #expect(lines.first?.time == 1.0)
        #expect(LRC.current(lines, at: 0.5) == nil)
        #expect(LRC.current(lines, at: 3) == 1)
        #expect(LRC.parse("just words") == nil)
    }

    @Test func lyricsGapsAndActiveRow() {
        let lines = LRC.parse("[00:08.00]One\n[00:12.00]\n[00:20.00]Two") ?? []
        let rows = LyricsRow.rows(lines)
        #expect(rows.count == 4)  // intro dots, One, dots, Two
        #expect(LyricsRow.activeId(rows, lines: lines, now: nil, time: 2) == 0)
        #expect(LyricsRow.activeId(rows, lines: lines, now: 0, time: 9) == 1)
        #expect(LyricsRow.activeId(rows, lines: lines, now: 1, time: 15) == 2)
        #expect(LyricsRow.activeId(rows, lines: lines, now: 2, time: 21) == 3)
        #expect([2, 9, 15, 21].map { LyricsRow.activeId(rows, lines: lines, at: $0) } == [0, 1, 2, 3])
    }

    /// A scroll by hand stops the following; the song goes on, and the list comes back to the row sung by then, once.
    @Test func lyricsComeBackToTheRowSungAfterAScroll() async throws {
        let follow = LyricsFollow()
        follow.moved(to: 3)
        var landed: [Int?] = []
        follow.hold()
        #expect(follow.paused)
        follow.release(pause: .milliseconds(60)) { landed.append($0) }
        // a second scroll before the pause is over: one return, after the last
        follow.hold()
        follow.release(pause: .milliseconds(60)) { landed.append($0) }
        #expect(follow.paused)
        follow.moved(to: 5)
        for _ in 0..<200 where follow.paused { try await Task.sleep(for: .milliseconds(10)) }
        #expect(landed == [5])
        #expect(!follow.paused)

        // the screen went away under the pause: nothing more is scrolled
        follow.release(pause: .milliseconds(20)) { landed.append($0) }
        follow.stop()
        try await Task.sleep(for: .milliseconds(60))
        #expect(landed == [5])
    }

    /// Lyrics opened in the middle of a song stand at the row at once; only the rows after it are scrolled to.
    @Test func lyricsOpenAtTheRowWithoutAScroll() {
        let follow = LyricsFollow()
        follow.place(at: 3)
        #expect(follow.active == 3)
        #expect(!follow.scrolls(to: 3))
        follow.moved(to: 4)
        #expect(follow.scrolls(to: 4))
        // a seek back to the row it was opened at is a move like any other
        follow.moved(to: 3)
        #expect(follow.scrolls(to: 3))
        follow.hold()
        #expect(!follow.scrolls(to: 5))

        // opened before the first line: that line is scrolled to
        let early = LyricsFollow()
        early.place(at: nil)
        early.moved(to: 0)
        #expect(early.scrolls(to: 0))

        // the song moved on before the opening was reported
        let late = LyricsFollow()
        late.place(at: 3)
        late.moved(to: 4)
        #expect(late.scrolls(to: 4))
    }

    @Test func lrcTrackOffset() {
        // [offset:+500] shows the lines sooner; the track's offset is added on top
        let lines = LRC.parse("[offset:+500]\n[00:00.20]Intro\n[00:02.00]One") ?? []
        #expect(lines.map(\.time) == [0, 1.5])
        let later = LRC.shifted(lines, offsetMs: 1250)
        #expect(later.map(\.time) == [1.25, 2.75])
        #expect(LRC.shifted(lines, offsetMs: -1000).map(\.time) == [0, 0.5])
        #expect(LRC.shifted(lines, offsetMs: 0) == lines)
        #expect(LRC.current(lines, at: 2) == 1)
        #expect(LRC.current(lines, at: 2, offsetMs: 1250) == 0)
        #expect(LRC.current(later, at: 2) == LRC.current(lines, at: 2, offsetMs: 1250))
        #expect(LRC.clampOffset(260) == 260 && LRC.clampOffset(-1900) == -1900)
        #expect(LRC.clampOffset(25_000) == 10_000 && LRC.clampOffset(-25_000) == -10_000)
    }

    @Test func lyricsOffsetEditor() {
        var e = LyricsOffsetEditor(stored: 500)
        #expect(e.value == 500 && !e.pending)
        let up = (e.step(1), e.step(1))
        #expect(up == (true, true))
        #expect(e.value == 1000 && e.pending)
        // the save of 1000 comes back while another press is waiting: the press stays
        let down = e.step(-1)
        #expect(down)
        e.stored(1000, sent: 1000)
        #expect(e.value == 750 && e.saved == 1000 && e.pending)
        // a failed save goes back to what the server has
        e.failed(sent: 750)
        #expect(e.value == 1000 && !e.pending)
        let reset = (e.reset(), e.reset())
        #expect(reset == (true, false) && e.value == 0)
        var top = LyricsOffsetEditor(stored: 10_000)
        let past = top.step(1)
        #expect(!past && top.value == 10_000)
        #expect(LyricsOffsetEditor(stored: 30_000).value == 10_000)
        // a stored value off the step is kept as it is; a press steps from it
        var odd = LyricsOffsetEditor(stored: 1900)
        #expect(odd.value == 1900 && !odd.pending)
        let stepped = odd.step(-1)
        #expect(stepped && odd.value == 1650)
    }

    @Test func lyricsOffsetStrings() {
        #expect(L10n.lyricsOffsetValue(500) == "Текст: +0,50 с")
        #expect(L10n.lyricsOffsetValue(-1250) == "Текст: -1,25 с")
        #expect(L10n.offsetSeconds(0) == "0,00")
        #expect(L10n.lyricsEarlierAria(250) == "Текст раньше на 0,25 с")
        #expect(L10n.lyricsLaterAria(250) == "Текст позже на 0,25 с")
    }
}
