import SwiftUI
import Testing
import VaultCore
@testable import VaultUI

/// The music and audiobook leaf composites on demo data. Menus (speed,
/// sleep, the song's «Ещё») are platform views, so the snapshots pass
/// their plain labels instead.
@MainActor
@Suite(.serialized) struct MusicSnapshotTests {
    private func album() throws -> AlbumDetail { try DemoData.decode(AlbumDetail.self, "music-albums-9") }
    private func book() throws -> BookDetail {
        try DemoData.decode(BookDetail.self, "books-\(try #require(DemoData.firstAudiobook()))")
    }

    /// «Перемешать все» and «Жанры»: the captured genres plus a few more, so
    /// the row runs past the edge.
    @Test func genreRow() throws {
        struct Body: Decodable { var genres: [GenreDTO] }
        let captured = try DemoData.decode(Body.self, "music-genres").genres
        #expect(!captured.isEmpty)
        let more = ["Джаз", "Электроника", "Классика", "Хип-хоп", "Инди", "Метал"].map { GenreDTO(name: $0, albums: 1, songs: 1) }
        let view = VStack(alignment: .leading, spacing: 16) {
            ShuffleAllButton {}
                .padding(.horizontal, Tokens.Spacing.gutter)
            SectionHeader(L10n.genres)
                .padding(.horizontal, Tokens.Spacing.gutter)
            // the row's leaf (its ScrollView does not render here)
            GenreChips(tiles: GenreRow.tiles(captured + more)) { _ in }
                .fixedSize()
                .frame(width: 390, alignment: .leading)
                .clipped()
        }
        .padding(.vertical, 16)
        try SnapshotSupport.snapshot("music-genres", view, width: 390)
    }

    @Test func miniPlayer() throws {
        let t = try #require(try album().tracks.first)
        let state = MiniPlayerState(title: t.title, subtitle: t.artist, cover: t.cover, book: false, playing: true, progress: 0.35)
        let view = MiniPlayer(state: state, actions: .init())
            .padding(16)
        try SnapshotSupport.snapshot("mini-player", view, width: 390)
    }

    /// In the tab bar's accessory above the tab bar: cover, title and artist, play and next.
    @Test func miniPlayerAccessory() throws {
        let t = try #require(try album().tracks.first)
        let state = MiniPlayerState(title: t.title, subtitle: t.artist, cover: t.cover, book: false, playing: true, progress: 0.35)
        let view = MiniPlayer(state: state, actions: .init(), chrome: false)
            .frame(height: 48)
        try SnapshotSupport.snapshot("mini-player-accessory", view, width: 358)
    }

    /// Collapsed into the scrolled tab bar: cover, title and artist fading out, play alone.
    @Test func miniPlayerInline() throws {
        let t = try #require(try album().tracks.first)
        // a long artist runs out under the soft edge
        let state = MiniPlayerState(title: t.title, subtitle: "\(t.artist) and the Neighbourhood Orchestra", cover: t.cover,
                                    book: false, playing: true, progress: 0.35)
        let view = MiniPlayer(state: state, actions: .init(), chrome: false, inline: true)
            .frame(height: 48)
        try SnapshotSupport.snapshot("mini-player-inline", view, width: 220)
    }

    /// The AirPlay button's place (a representable never goes in a snapshot).
    static var routeStandIn: some View {
        Image(systemName: "airplay.audio")
            .font(.title3)
            .foregroundStyle(Color.white.opacity(0.85))
            .frame(width: 44, height: 44)
    }

    @Test func nowPlayingPanel() throws {
        let t = try #require(try album().tracks.dropFirst().first)
        let state = NowPlayingState(title: t.title, subtitle: t.artist, cover: t.cover, book: false, playing: true, duration: 245,
                                    lossless: t.lossless)
        let view = NowPlayingPanel(state: state, actions: NowPlayingActions(time: { 72 })) {
            NowPlayingMusicTools(song: t, model: nil, queueOpen: false, onQueue: {}) { Self.routeStandIn }
        }
        .frame(height: 760)
        try SnapshotSupport.snapshot("now-playing-panel", view, width: 390)
    }

    @Test func nowPlayingBookPanel() throws {
        let b = try book()
        let state = NowPlayingState(title: b.card.title, subtitle: b.authors.joined(separator: ", "), caption: b.chapters[1].title,
                                    cuts: [0.25, 0.5, 0.75], cover: b.card.poster, book: true, playing: false,
                                    duration: 16)
        let view = NowPlayingPanel(state: state, actions: NowPlayingActions(time: { 5 }),
                                   speed: AnyView(SpeedLabel(rate: 1.5, tone: .player)),
                                   sleep: AnyView(SleepLabel(remaining: 760, tone: .player))) {
            HStack {
                PlayerToolGlyph(systemImage: "bookmark")
                Spacer()
                Self.routeStandIn
                Spacer()
                PlayerToolGlyph(systemImage: "list.bullet", on: true)
            }
        }
        .frame(height: 760)
        try SnapshotSupport.snapshot("now-playing-book-panel", view, width: 390)
        #expect(L10n.rateLabel(1.5) == "1,5×")
        #expect(SleepLabel.text(760) == "12:40")
    }

    @Test func trackRow() throws {
        let a = try album()
        let view = VStack(spacing: 0) {
            ForEach(Array(a.tracks.enumerated()), id: \.offset) { i, t in
                TrackRow(track: t, number: t.trackNo, variant: .album, albumArtist: a.artist.name, current: i == 1, playing: true,
                         onPlay: {}) {
                    SongMenuLabel()
                }
            }
            TrackRow(track: a.tracks[0], number: 1, variant: .songs(.artist), albumArtist: "", current: false, playing: false, onPlay: {}) {
                SongMenuLabel()
            }
        }
        .padding(16)
        try SnapshotSupport.snapshot("track-row", view, width: 390)
    }

    /// «Избранное» with nothing starred.
    @Test func favoritesEmpty() throws {
        // ContentUnavailableView brings its own top inset; the snapshot starts at its symbol
        let view = FavoritesEmpty()
            .padding(.top, -Tokens.Spacing.s8)
        try SnapshotSupport.snapshot("music-favorites-empty", view, width: 390)
    }

    @Test func chapterRow() throws {
        let b = try book()
        let view = VStack(spacing: 0) {
            ForEach(Array(b.chapters.enumerated()), id: \.offset) { i, c in
                ChapterRow(title: c.title, number: i + 1, current: i == 1, playing: i == 1, heard: i == 0, action: {}) {
                    Text(L10n.clock(BookChapterText.length(c)))
                }
            }
        }
        .padding(16)
        try SnapshotSupport.snapshot("chapter-row", view, width: 390)
    }
}
