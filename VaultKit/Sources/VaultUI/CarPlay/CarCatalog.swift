import Foundation
import VaultCore

/// Builds the car's pages from the app's model. With the server gone (or a
/// request failing) a page lists what is saved on this device.
@MainActor
public struct CarCatalog {
    /// The covers one shelf holds at most (the renderer cuts further to what the car takes).
    static let shelfSize = 12
    /// Songs asked for a queue, however many rows the car shows.
    static let queueSize = 500

    let model: AppModel

    public init(model: AppModel) {
        self.model = model
    }

    /// A profile is signed in (a picker opened over a live session counts).
    var signedIn: Bool {
        guard model.account != nil else { return false }
        switch model.phase {
        case .address, .launching: return false
        case .profiles: return model.switchingFrom != nil
        default: return true
        }
    }

    private var serverGone: Bool {
        if case .failed = model.phase { return true }
        return model.serverUnavailable
    }

    public func page(_ destination: CarDestination, limit: Int) async -> CarPage {
        let title = title(destination)
        guard signedIn else { return CarPage(title: title, message: L10n.carSignedOut) }
        var page: CarPage
        // these two list what is on the device, wherever the server is
        if destination != .downloads, destination != .savedBooks, !serverGone, let api = model.api {
            do {
                page = try await online(destination, api, title: title)
                model.noteOnline()
                if page.sections.isEmpty { page.message = L10n.homeEmpty }
            } catch {
                model.consume(error)
                page = await offline(destination, title: title)
                if page.sections.isEmpty { page.message = L10n.loadFailed }
            }
        } else {
            page = await offline(destination, title: title)
            if page.sections.isEmpty { page.message = L10n.nothingSaved }
        }
        page.sections = Self.cut(page.sections, limit: limit)
        return page
    }

    /// The rows of all sections together are `limit` at most; a shelf is one row of the car.
    static func cut(_ sections: [CarSection], limit: Int) -> [CarSection] {
        var left = limit
        var out: [CarSection] = []
        for var section in sections where !section.rows.isEmpty {
            guard left > 0 else { break }
            if section.style == .shelf {
                section.rows = Array(section.rows.prefix(shelfSize))
                left -= 1
            } else {
                section.rows = Array(section.rows.prefix(left))
                left -= section.rows.count
            }
            out.append(section)
        }
        return out
    }

    func title(_ destination: CarDestination) -> String {
        switch destination {
        case .home: L10n.tabHome
        case .library: L10n.carLibrary
        case .books: L10n.tabBooks
        case .playlists: L10n.playlists
        case .artists: L10n.sectionArtists
        case .albums: L10n.sectionAlbums
        case .songs: L10n.sectionSongs
        case .genres: L10n.genres
        case .favorites: L10n.favorites
        case .downloads: L10n.carDownloaded
        case .recentAlbums, .recentBooks: L10n.sortRecent
        case .savedBooks: L10n.carDownloaded
        case .allBooks: L10n.carAllBooks
        case .album: L10n.kindAlbum
        case .artist: L10n.sectionArtists
        case .playlist: L10n.kindPlaylist
        case .book: L10n.kindAudiobook
        }
    }

    // MARK: rows

    private static func text(_ s: String) -> String? { s.isEmpty ? nil : s }

    private func albumRow(id: Int64, title: String, subtitle: String, cover: String) -> CarRow {
        CarRow(id: "album:\(id)", title: title, subtitle: Self.text(subtitle),
               art: CarArt(key: "album:\(id)", ref: Self.text(cover), symbol: "square.stack"), action: .open(.album(id)))
    }

    private func albumRow(_ card: Card) -> CarRow {
        albumRow(id: card.id, title: card.title, subtitle: card.subtitle, cover: card.poster)
    }

    private func artistRow(id: Int64, name: String, cover: String) -> CarRow {
        CarRow(id: "artist:\(id)", title: name, art: CarArt(ref: Self.text(cover), symbol: "music.mic"), action: .open(.artist(id)))
    }

    private func playlistRow(_ p: PlaylistDTO) -> CarRow {
        CarRow(id: "playlist:\(p.id)", title: p.name, subtitle: L10n.songsCount(p.trackCount),
               art: CarArt(ref: p.cover, symbol: "music.note.list"), action: .open(.playlist(p.id)))
    }

    /// A song that plays `list` from itself.
    private func trackRows(_ list: [TrackDTO], saved singles: Set<Int64> = []) -> [CarRow] {
        list.enumerated().map { i, t in
            CarRow(id: "track:\(t.id):\(i)", title: t.title, subtitle: Self.text(t.artist),
                   art: CarArt(key: singles.contains(t.id) ? "track:\(t.id)" : "album:\(t.albumId)", ref: t.cover, symbol: "music.note"),
                   trackId: t.id, action: .play(AudioRequest(.tracks(list, startIndex: i))))
        }
    }

    /// «Перемешать» over these very songs.
    private func shuffleRows(_ list: [TrackDTO]) -> CarSection {
        guard list.count > 1 else { return CarSection(rows: []) }
        // where it starts is drawn at the tap: the page itself stays the same between reloads
        return CarSection(rows: [CarRow(id: "shuffle", title: L10n.shuffle, art: CarArt(symbol: "shuffle"),
                                        action: .play(AudioRequest(.tracks(list, startIndex: 0), shuffle: true)))])
    }

    private func shuffleRow(_ source: ShuffleSource, title: String) -> CarSection {
        CarSection(rows: [CarRow(id: "shuffle", title: title, art: CarArt(symbol: "shuffle"), action: .shuffle(source))])
    }

    private func songsPage(_ title: String, _ list: [TrackDTO], shuffle: ShuffleSource? = nil, saved singles: Set<Int64> = []) -> CarPage {
        guard !list.isEmpty else { return CarPage(title: title) }
        let first = shuffle.map { shuffleRow($0, title: L10n.shuffle) } ?? shuffleRows(list)
        return CarPage(title: title, sections: [first, CarSection(rows: trackRows(list, saved: singles))])
    }

    /// A book in a list opens its page; in «Продолжить» it plays on (Apple Podcasts).
    private func bookRow(id: Int64, title: String, subtitle: String, cover: String, progress: Double, resume: Bool) -> CarRow {
        CarRow(id: "book:\(id)", title: title, subtitle: Self.text(subtitle),
               art: CarArt(key: "audiobook:\(id)", ref: Self.text(cover), symbol: "headphones"),
               progress: progress > 0 ? min(progress, 1) : nil, bookId: id,
               action: resume ? .play(AudioRequest(.audiobook(bookId: id, fromMs: nil))) : .open(.book(id)))
    }

    private func bookRow(_ card: Card, resume: Bool = false) -> CarRow {
        bookRow(id: card.id, title: card.title, subtitle: card.subtitle, cover: card.poster, progress: card.progress, resume: resume)
    }

    /// Only audiobooks: books to read and comics have no place in the car.
    private func audiobooks(_ cards: [Card]) -> [Card] {
        cards.filter { $0.kind == "audiobook" && $0.id != 0 }
    }

    private func continueSection(_ rows: [CarRow]) -> CarSection {
        CarSection(title: L10n.resume, style: .shelf, rows: rows)
    }

    private func libraryRow(_ destination: CarDestination, _ symbol: String) -> CarRow {
        CarRow(id: "open:\(destination)", title: title(destination), art: CarArt(symbol: symbol), action: .open(destination))
    }

    /// The search is a row: the top bar holds the tabs and what is playing. Audio apps have it from iOS 27.
    private var searchRow: [CarRow] {
        guard #available(iOS 27.0, *) else { return [] }
        return [CarRow(id: "search", title: L10n.tabSearch, art: CarArt(symbol: "magnifyingglass"), action: .search)]
    }

    private var bookLinks: CarSection {
        CarSection(rows: [libraryRow(.allBooks, "books.vertical"), libraryRow(.savedBooks, "arrow.down.circle")])
    }

    // MARK: with the server

    private func online(_ destination: CarDestination, _ api: APIClient, title: String) async throws -> CarPage {
        func page(_ sections: [CarSection]) -> CarPage {
            CarPage(title: title, sections: sections.filter { !$0.rows.isEmpty })
        }
        switch destination {
        case .home:
            async let books = api.booksHome()
            async let music = api.musicHome()
            async let lists = api.playlists()
            let (b, m, p) = try await (books, music, lists)
            func shelf(_ id: String) -> [Card] { m.shelves.first { $0.id == id }?.cards.filter { $0.kind == "album" } ?? [] }
            let recent = shelf("recent-albums")
            return page([
                continueSection(audiobooks(b.shelves.first { $0.id == "reading" }?.cards ?? []).map { bookRow($0, resume: true) }),
                recent.isEmpty ? CarSection(rows: []) : shuffleRow(.all, title: L10n.shuffleAll),
                CarSection(title: L10n.carRecentlyPlayed, style: .shelf, rows: shelf("recently-played").map(albumRow)),
                CarSection(title: L10n.sortRecent, style: .shelf, rows: recent.map(albumRow), more: .recentAlbums),
                CarSection(title: L10n.playlists, style: .shelf, rows: p.map(playlistRow), more: .playlists),
            ])
        case .library:
            return page([CarSection(rows: searchRow + [
                libraryRow(.playlists, "music.note.list"), libraryRow(.artists, "music.mic"), libraryRow(.albums, "square.stack"),
                libraryRow(.songs, "music.note"), libraryRow(.genres, "guitars"), libraryRow(.favorites, "star"),
                libraryRow(.downloads, "arrow.down.circle"),
            ])])
        case .books:
            async let home = api.booksHome()
            async let added = api.books(kind: "audiobook", sort: .added, limit: Self.shelfSize)
            let (h, a) = try await (home, added)
            let recent = audiobooks(a.items)
            guard !recent.isEmpty else { return page([]) }
            return page([
                continueSection(audiobooks(h.shelves.first { $0.id == "reading" }?.cards ?? []).map { bookRow($0, resume: true) }),
                CarSection(title: L10n.sortRecent, style: .shelf, rows: recent.map { bookRow($0) }, more: .recentBooks),
                bookLinks,
            ])
        case .playlists:
            return page([CarSection(rows: try await api.playlists().map(playlistRow))])
        case .artists:
            return page([CarSection(rows: try await api.artists(limit: Self.queueSize).items
                .map { artistRow(id: $0.id, name: $0.title, cover: $0.poster) })])
        case .albums:
            return page([CarSection(rows: try await api.albums(sort: "title", limit: Self.queueSize).items.map(albumRow))])
        case .recentAlbums:
            return page([CarSection(rows: try await api.albums(sort: "added", limit: Self.queueSize).items.map(albumRow))])
        case .songs:
            return songsPage(title, try await api.songs(limit: Self.queueSize).items, shuffle: .all)
        case .genres:
            return page([CarSection(rows: try await api.genres().map(genreRow))])
        case .favorites:
            return songsPage(title, try await api.songs(limit: Self.queueSize, starred: true).items)
        case .allBooks:
            return page([CarSection(rows: audiobooks(try await api.books(kind: "audiobook", sort: .title, limit: Self.queueSize).items)
                .map { bookRow($0) })])
        case .recentBooks:
            return page([CarSection(rows: audiobooks(try await api.books(kind: "audiobook", sort: .added, limit: Self.queueSize).items)
                .map { bookRow($0) })])
        case .album(let id):
            return albumPage(try await api.album(id: id))
        case .artist(let id):
            let artist = try await api.artist(id: id)
            var sections = [
                CarSection(title: L10n.sectionAlbums, rows: artist.albums.map(albumRow)),
                CarSection(title: L10n.popularSongs, rows: trackRows(artist.topTracks)),
            ]
            if !artist.albums.isEmpty { sections.insert(shuffleRow(.artist(id), title: L10n.shuffle), at: 0) }
            return CarPage(title: artist.card.title, sections: sections.filter { !$0.rows.isEmpty })
        case .playlist(let id):
            let playlist = try await api.playlist(id: id)
            return songsPage(playlist.playlist.name, playlist.tracks)
        case .book(let id):
            return bookPage(try await api.book(id: id))
        case .downloads, .savedBooks:
            return page([])
        }
    }

    private func genreRow(_ genre: GenreDTO) -> CarRow {
        CarRow(id: "genre:\(genre.name)", title: genre.name, subtitle: L10n.songsCount(genre.songs), art: CarArt(symbol: "guitars"),
               action: .shuffle(.genre(genre.name)))
    }

    private func albumPage(_ album: AlbumDetail) -> CarPage {
        var page = songsPage(album.card.title, album.tracks)
        // the album's own page: the artist only where a song's differs
        if let tracks = page.sections.indices.last {
            for i in page.sections[tracks].rows.indices where page.sections[tracks].rows[i].subtitle == album.artist.name {
                page.sections[tracks].rows[i].subtitle = nil
            }
            // one cover over and over says nothing
            for i in page.sections[tracks].rows.indices { page.sections[tracks].rows[i].art = CarArt() }
        }
        return page
    }

    // MARK: the book's page

    private func bookPage(_ book: BookDetail) -> CarPage {
        guard book.kind == "audiobook" else { return CarPage(title: book.card.title) }
        let id = book.card.id
        let line = AudiobookTimeline(book: book)
        let total = book.durationMs > 0 ? book.durationMs : line.totalMs
        let live = model.audio.content == .audiobook && model.audio.book?.card.id == id
            ? Int64(model.audio.time * 1000) : nil
        let position = live ?? book.progress?.positionMs ?? 0
        let started: Bool
        let title: String
        if live != nil, position > 0 {
            (title, started) = (L10n.resume, true)
        } else {
            switch line.startAction(progress: book.progress) {
            case .listen: (title, started) = (L10n.listen, false)
            case .restart: (title, started) = (L10n.startOver, false)
            case .resume: (title, started) = (L10n.resume, true)
            }
        }
        let resume = CarRow(
            id: "resume", title: title,
            subtitle: started ? L10n.timeLeft(Self.length(total - position)) : Self.length(total),
            art: CarArt(key: "audiobook:\(id)", ref: Self.text(book.card.poster), symbol: "headphones"),
            progress: started && total > 0 ? min(Double(position) / Double(total), 1) : nil, bookId: id,
            action: .play(AudioRequest(.audiobook(bookId: id, fromMs: nil))))
        let chapters = book.chapters.enumerated().map { i, c in
            let inside = started && position >= c.startMs && position < c.endMs && c.endMs > c.startMs
            return CarRow(id: "chapter:\(i)", title: c.title.isEmpty ? L10n.chapterOf(i + 1, of: book.chapters.count) : c.title,
                          subtitle: Self.length(c.endMs - c.startMs),
                          progress: inside ? Double(position - c.startMs) / Double(c.endMs - c.startMs) : nil, bookId: id,
                          action: .chapter(bookId: id, startMs: c.startMs))
        }
        return CarPage(title: book.card.title, sections: [
            CarSection(rows: [resume]),
            CarSection(title: L10n.chapters, rows: chapters),
        ].filter { !$0.rows.isEmpty })
    }

    /// «5 ч 12 мин» (at least «1 мин»).
    private static func length(_ ms: Int64) -> String {
        L10n.humanMinutes(max(1, Double(ms) / 60_000))
    }

    // MARK: without the server

    /// What this device holds for the profile.
    private struct Saved {
        var albums: [(entry: OfflineEntry, album: AlbumDetail)] = []
        var singles: [TrackDTO] = []
        var books: [(entry: OfflineEntry, book: BookDetail)] = []

        /// Every saved song once, album by album.
        var songs: [TrackDTO] {
            var seen = Set<Int64>()
            return (albums.sorted { $0.album.card.title.localizedStandardCompare($1.album.card.title) == .orderedAscending }
                .flatMap(\.album.tracks) + singles).filter { seen.insert($0.id).inserted }
        }

        var singleIds: Set<Int64> {
            Set(singles.map(\.id)).subtracting(albums.flatMap(\.album.tracks).map(\.id))
        }

        var artists: [ArtistRef] {
            var seen = Set<Int64>()
            return albums.map(\.album.artist).filter { seen.insert($0.id).inserted }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
    }

    private func savedContent() async -> Saved {
        // a launch the car made has not read the library yet
        await model.downloadCenter.refresh()
        var saved = Saved()
        for entry in model.downloadCenter.saved.sorted(by: { $0.savedAt > $1.savedAt }) {
            switch entry.key.kind {
            case .album:
                if let album = await model.savedAlbum(entry.key.id) { saved.albums.append((entry, album)) }
            case .track:
                if let song = await model.offlineMedia()?.track(id: entry.key.id) { saved.singles.append(song) }
            case .audiobook:
                if let book = await model.savedBook(entry.key.id) { saved.books.append((entry, book)) }
            default:
                break
            }
        }
        return saved
    }

    private func savedAlbumRow(_ album: AlbumDetail) -> CarRow {
        albumRow(id: album.card.id, title: album.card.title, subtitle: album.artist.name, cover: album.card.poster)
    }

    private func savedBookRow(_ book: BookDetail, resume: Bool = false) -> CarRow {
        bookRow(id: book.card.id, title: book.card.title, subtitle: book.authors.joined(separator: ", "), cover: book.card.poster,
                progress: book.progress?.fraction ?? 0, resume: resume)
    }

    /// The saved audiobooks under way, the last listened first.
    private func inProgress(_ saved: Saved) -> [CarRow] {
        saved.books
            .filter { ($0.book.progress?.positionMs ?? 0) > 0 && $0.book.progress?.finished != true }
            .sorted { ($0.entry.localProgress?.at ?? .distantPast) > ($1.entry.localProgress?.at ?? .distantPast) }
            .map { savedBookRow($0.book, resume: true) }
    }

    private func byTitle(_ rows: [CarRow]) -> [CarRow] {
        rows.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    private func offline(_ destination: CarDestination, title: String) async -> CarPage {
        let saved = await savedContent()
        func page(_ sections: [CarSection], title: String = title) -> CarPage {
            CarPage(title: title, sections: sections.filter { !$0.rows.isEmpty })
        }
        let recentAlbums = saved.albums.map { savedAlbumRow($0.album) }
        let recentBooks = saved.books.map { savedBookRow($0.book) }
        switch destination {
        case .home:
            let songs = saved.songs
            return page([
                continueSection(inProgress(saved)),
                songs.isEmpty ? CarSection(rows: []) : shuffleRow(.all, title: L10n.shuffleAll),
                CarSection(title: L10n.sortRecent, style: .shelf, rows: recentAlbums, more: .recentAlbums),
            ])
        case .library:
            let songs = saved.songs
            var rows: [CarRow] = []
            if !saved.artists.isEmpty { rows.append(libraryRow(.artists, "music.mic")) }
            if !saved.albums.isEmpty { rows.append(libraryRow(.albums, "square.stack")) }
            if !songs.isEmpty { rows.append(libraryRow(.songs, "music.note")) }
            if saved.albums.contains(where: { !$0.album.genres.isEmpty }) { rows.append(libraryRow(.genres, "guitars")) }
            if songs.contains(where: \.starred) { rows.append(libraryRow(.favorites, "star")) }
            if !songs.isEmpty { rows.append(libraryRow(.downloads, "arrow.down.circle")) }
            return page([CarSection(rows: rows.isEmpty ? [] : searchRow + rows)])
        case .books:
            guard !saved.books.isEmpty else { return page([]) }
            return page([
                continueSection(inProgress(saved)),
                CarSection(title: L10n.sortRecent, style: .shelf, rows: recentBooks, more: .recentBooks),
                bookLinks,
            ])
        case .artists:
            return page([CarSection(rows: saved.artists.map { artistRow(id: $0.id, name: $0.name, cover: "") })])
        case .albums:
            return page([CarSection(rows: byTitle(recentAlbums))])
        case .recentAlbums:
            return page([CarSection(rows: recentAlbums)])
        case .songs:
            return songsPage(title, saved.songs, shuffle: .all, saved: saved.singleIds)
        case .genres:
            var counts: [String: Int] = [:]
            for (_, album) in saved.albums {
                for genre in album.genres { counts[genre, default: 0] += album.tracks.count }
            }
            return page([CarSection(rows: counts.sorted { $0.key < $1.key }
                .map { genreRow(GenreDTO(name: $0.key, albums: 0, songs: $0.value)) })])
        case .favorites:
            return songsPage(title, saved.songs.filter(\.starred), saved: saved.singleIds)
        case .downloads:
            let singles = saved.singles.filter { saved.singleIds.contains($0.id) }
            return page([
                CarSection(title: L10n.sectionAlbums, rows: byTitle(recentAlbums)),
                CarSection(title: L10n.sectionSongs, rows: trackRows(singles, saved: saved.singleIds)),
            ])
        case .savedBooks, .allBooks:
            return page([CarSection(rows: byTitle(recentBooks))])
        case .recentBooks:
            return page([CarSection(rows: recentBooks)])
        case .album(let id):
            guard let album = await model.savedAlbum(id) else { return page([]) }
            return albumPage(album)
        case .artist(let id):
            let albums = saved.albums.filter { $0.album.artist.id == id }
            let songs = saved.songs.filter { $0.artistId == id }
            let name = albums.first?.album.artist.name ?? songs.first?.artist ?? title
            var sections = [
                CarSection(title: L10n.sectionAlbums, rows: albums.map { savedAlbumRow($0.album) }),
                CarSection(title: L10n.sectionSongs, rows: trackRows(songs, saved: saved.singleIds)),
            ]
            if songs.count > 1 { sections.insert(shuffleRow(.artist(id), title: L10n.shuffle), at: 0) }
            return page(sections, title: name)
        case .book(let id):
            guard let book = await model.savedBook(id) else { return page([]) }
            return bookPage(book)
        case .playlists, .playlist:
            return page([])
        }
    }

    // MARK: search

    public func search(_ query: String, limit: Int) async -> CarPage {
        let title = L10n.tabSearch
        guard signedIn else { return CarPage(title: title, message: L10n.carSignedOut) }
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return CarPage(title: title) }
        func matches(_ text: String) -> Bool { text.localizedStandardContains(q) }
        var sections: [CarSection]?
        if !serverGone, let api = model.api {
            do {
                async let found = api.search(q)
                async let lists = api.playlists()
                let (r, p) = try await (found, lists)
                model.noteOnline()
                sections = [
                    CarSection(title: L10n.sectionArtists, rows: r.artists.map { artistRow(id: $0.id, name: $0.title, cover: $0.poster) }),
                    CarSection(title: L10n.sectionAlbums, rows: r.albums.map(albumRow)),
                    CarSection(title: L10n.playlists, rows: p.filter { matches($0.name) }.map(playlistRow)),
                    CarSection(title: L10n.sectionSongs, rows: trackRows(r.songs)),
                    CarSection(title: L10n.sectionAudiobooks, rows: r.audiobooks.map { bookRow($0) }),
                ]
            } catch {
                model.consume(error)
            }
        }
        if sections == nil {
            let saved = await savedContent()
            sections = [
                CarSection(title: L10n.sectionArtists, rows: saved.artists.filter { matches($0.name) }
                    .map { artistRow(id: $0.id, name: $0.name, cover: "") }),
                CarSection(title: L10n.sectionAlbums, rows: saved.albums.filter { matches($0.album.card.title) }
                    .map { savedAlbumRow($0.album) }),
                CarSection(title: L10n.sectionSongs, rows: trackRows(saved.songs.filter { matches($0.title) }, saved: saved.singleIds)),
                CarSection(title: L10n.sectionAudiobooks, rows: saved.books.filter { matches($0.book.card.title) }
                    .map { savedBookRow($0.book) }),
            ]
        }
        let kept = Self.cut(sections ?? [], limit: limit)
        return CarPage(title: title, sections: kept, message: kept.isEmpty ? L10n.nothingFound(q) : nil)
    }

    // MARK: actions

    /// Does what a tap asked for. True when this very request reached the
    /// player (then Now Playing is shown); a later tap wins over an earlier one.
    @discardableResult
    public func perform(_ action: CarAction) async -> Bool {
        let audio = model.audio
        switch action {
        case .open, .search:
            return false
        case .resume:
            guard audio.hasNowPlaying else { return false }
            audio.resume()
            return true
        case .play(var request):
            // the player keeps the first song first: a shuffle draws which one
            if request.shuffle, case let .tracks(list, 0) = request.content, list.count > 1 {
                request.content = .tracks(list, startIndex: Int(model.shuffleSeed() % UInt64(list.count)))
            }
            // the book already in the player plays on from where it is
            if case let .audiobook(id, nil) = request.content, audio.content == .audiobook, audio.book?.card.id == id, audio.error == nil {
                audio.resume()
                return true
            }
            let before = model.audioTask
            model.perform(.playAudio(request))
            return await started(after: before)
        case .shuffle(let source):
            let before = model.audioTask
            await model.shuffle(source)
            return await started(after: before)
        case let .chapter(bookId, startMs):
            if audio.content == .audiobook, audio.book?.card.id == bookId, audio.error == nil {
                await audio.seek(to: Double(startMs) / 1000)
                audio.resume()
                return true
            }
            let before = model.audioTask
            model.perform(.playAudio(AudioRequest(.audiobook(bookId: bookId, fromMs: startMs))))
            return await started(after: before)
        }
    }

    private func started(after before: Task<Void, Never>?) async -> Bool {
        let task = model.audioTask
        guard task != before else { return false }
        await task?.value
        return model.audioTask == task && model.audio.hasNowPlaying && model.audio.error == nil
    }

    /// The row is what the player has now.
    public func isPlaying(_ row: CarRow) -> Bool {
        let audio = model.audio
        switch audio.content {
        case .music?:
            return row.trackId != nil && audio.currentTrack?.id == row.trackId
        case .audiobook?:
            guard row.bookId == audio.book?.card.id, row.bookId != nil else { return false }
            if case let .chapter(_, startMs) = row.action {
                return audio.chapterIndex.flatMap { audio.timeline?.chapters[$0].startMs } == startMs
            }
            return row.id != "resume"
        case nil:
            return false
        }
    }
}

// MARK: - «Play <name>» (Siri)

/// What the request says it is looking for.
public enum MediaKind: Sendable, Equatable {
    case any, song, album, artist, playlist, audiobook
}

extension CarCatalog {
    /// The names a request can match, of one kind.
    private struct Candidate {
        var kind: MediaKind
        var name: String
        var artist: String
        var action: () async -> CarAction?
    }

    /// What «play <name>» asks for: nil when nothing by that name can be played. Without a name, what
    /// was played last, else everything shuffled. With the server gone, only what is saved.
    public func resolve(name: String?, kind: MediaKind, artist: String?) async -> CarAction? {
        guard signedIn else { return nil }
        let asked = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let by = (artist ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if asked.isEmpty {
            // «play <artist>» arrives with the artist alone
            if !by.isEmpty { return await resolve(name: by, kind: .artist, artist: nil) }
            return await resumeLast()
        }
        let candidates = await candidates(asked).filter { c in
            (kind == .any || c.kind == kind) && (by.isEmpty || c.artist.isEmpty || c.artist.localizedStandardContains(by))
        }
        let exact = candidates.filter { $0.name.compare(asked, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
        for match in exact + candidates.filter({ $0.name.localizedStandardContains(asked) }) {
            if let action = await match.action() { return action }
        }
        return nil
    }

    private func resumeLast() async -> CarAction? {
        if model.audio.hasNowPlaying { return .resume }
        switch model.lastPlayed {
        case .book(let id)?:
            return .play(AudioRequest(.audiobook(bookId: id, fromMs: nil)))
        case .album(let id)?:
            if let action = await albumAction(id) { return action }
        case nil:
            break
        }
        return await page(.songs, limit: 1).sections.isEmpty ? nil : .shuffle(.all)
    }

    private func albumAction(_ id: Int64) async -> CarAction? {
        var tracks: [TrackDTO]?
        if !serverGone, let api = model.api { tracks = try? await api.album(id: id).tracks }
        if tracks == nil { tracks = await model.savedAlbum(id)?.tracks }
        guard let tracks, !tracks.isEmpty else { return nil }
        return .play(AudioRequest(.tracks(tracks, startIndex: 0)))
    }

    private func playlistAction(_ id: Int64) async -> CarAction? {
        guard let tracks = try? await model.api?.playlist(id: id).tracks, !tracks.isEmpty else { return nil }
        return .play(AudioRequest(.tracks(tracks, startIndex: 0)))
    }

    /// In the order a bare name is read: a playlist, an artist, an album, a song, an audiobook.
    private func candidates(_ asked: String) async -> [Candidate] {
        if !serverGone, let api = model.api {
            do {
                async let found = api.search(asked)
                async let lists = api.playlists()
                let (r, p) = try await (found, lists)
                model.noteOnline()
                return p.map { list in
                    Candidate(kind: .playlist, name: list.name, artist: "") { await playlistAction(list.id) }
                } + r.artists.map { a in
                    Candidate(kind: .artist, name: a.title, artist: a.title) { .shuffle(.artist(a.id)) }
                } + r.albums.map { a in
                    Candidate(kind: .album, name: a.title, artist: a.subtitle) { await albumAction(a.id) }
                } + r.songs.enumerated().map { i, song in
                    Candidate(kind: .song, name: song.title, artist: song.artist) { .play(AudioRequest(.tracks(r.songs, startIndex: i))) }
                } + r.audiobooks.map { b in
                    Candidate(kind: .audiobook, name: b.title, artist: b.subtitle) {
                        .play(AudioRequest(.audiobook(bookId: b.id, fromMs: nil)))
                    }
                }
            } catch {
                model.consume(error)
            }
        }
        let saved = await savedContent()
        let songs = saved.songs
        return saved.artists.map { a in
            Candidate(kind: .artist, name: a.name, artist: a.name) {
                // offline the artist's saved songs are the queue
                let own = songs.filter { $0.artistId == a.id }
                return own.isEmpty ? nil : .play(AudioRequest(.tracks(own, startIndex: 0), shuffle: true))
            }
        } + saved.albums.map { entry in
            Candidate(kind: .album, name: entry.album.card.title, artist: entry.album.artist.name) {
                .play(AudioRequest(.tracks(entry.album.tracks, startIndex: 0)))
            }
        } + songs.enumerated().map { i, song in
            Candidate(kind: .song, name: song.title, artist: song.artist) { .play(AudioRequest(.tracks(songs, startIndex: i))) }
        } + saved.books.map { entry in
            Candidate(kind: .audiobook, name: entry.book.card.title, artist: entry.book.authors.joined(separator: ", ")) {
                .play(AudioRequest(.audiobook(bookId: entry.book.card.id, fromMs: nil)))
            }
        }
    }
}
