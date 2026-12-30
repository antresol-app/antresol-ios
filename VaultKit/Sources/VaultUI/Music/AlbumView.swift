import SwiftUI
import VaultCore

/// The album page's lines (web Album.tsx albumMeta / albumFooter).
enum AlbumText {
    /// «Рок · 1988 · Lossless». A year outside 1000…2999 is a broken tag
    /// (a «1» from a track-number field), not a year: it is left out.
    static func meta(_ a: AlbumDetail) -> String {
        MetaLine.text(metaParts(a))
    }

    static func metaParts(_ a: AlbumDetail) -> [String] {
        let quality = a.quality.components(separatedBy: " · ").first ?? ""
        return [a.genres.first ?? "", plausibleYear(a.year).map(String.init) ?? "", quality]
    }

    /// The year when it can be one.
    static func plausibleYear(_ year: Int) -> Int? {
        (1000...2999).contains(year) ? year : nil
    }

    /// «12 песен, 46 мин» (at least «1 мин» when there is any length).
    static func footer(_ a: AlbumDetail) -> String {
        footer(count: a.tracks.count, durationMs: a.durationMs > 0 ? a.durationMs : a.tracks.reduce(0) { $0 + $1.durationMs })
    }

    static func footer(count: Int, durationMs ms: Int64) -> String {
        var minutes = L10n.humanMinutes(Double(ms) / 60_000)
        if minutes.isEmpty && ms > 0 { minutes = L10n.humanMinutes(1) }
        return [L10n.songsCount(count), minutes].filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

/// Large square art with the music-note fallback.
struct MusicArt: View {
    var ref: String?
    var systemImage = "music.note"
    var round = false
    var aspect: CGFloat = 1
    var radius = Tokens.Radius.thumb

    var body: some View {
        let shape = ArtShape(round: round, radius: radius)
        Color.clear
            .aspectRatio(aspect, contentMode: .fit)
            .overlay {
                RemoteImage(ref: ref) {
                    ZStack {
                        Tokens.Colors.bgElevated
                        Image(systemName: systemImage).font(Tokens.Typography.heroSymbol).foregroundStyle(Tokens.Colors.label3)
                    }
                }
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(Tokens.Colors.hairline, lineWidth: Tokens.Stroke.hairline))
            .accessibilityHidden(true)
    }
}

/// The header of a music page: art beside the text on iPad and Mac, above it on iPhone.
struct MusicHeader<Info: View>: View {
    var ref: String?
    var systemImage = "music.note"
    var round = false
    /// An artist's wide header image (full width on a phone).
    var hero = false
    /// The art's width on a phone.
    var artWidth: CGFloat = Tokens.Control.headerArt
    /// The title block and the actions; told how to align (centre on a phone).
    @ViewBuilder var info: (_ alignment: HorizontalAlignment) -> Info
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    private var wide: Bool { sizeClass == .regular }
    #else
    private let wide = true
    #endif
    static var wideArt: CGFloat { Tokens.Control.headerArtWide }

    var body: some View {
        if wide {
            HStack(alignment: .bottom, spacing: Tokens.Spacing.s8) {
                MusicArt(ref: ref, systemImage: systemImage, round: round).frame(width: Self.wideArt)
                VStack(alignment: .leading, spacing: Tokens.Spacing.s4) { info(.leading) }
                Spacer(minLength: 0)
            }
        } else {
            VStack(spacing: Tokens.Spacing.s5) {
                if hero {
                    MusicArt(ref: ref, systemImage: systemImage, aspect: 4.0 / 3.0, radius: 0)
                        .padding(.horizontal, -Tokens.Spacing.gutter)
                } else {
                    MusicArt(ref: ref, systemImage: systemImage, round: round).frame(maxWidth: artWidth)
                }
                VStack(spacing: Tokens.Spacing.s4) { info(.center) }
            }
            .frame(maxWidth: .infinity)
        }
    }
}

/// An album (web Album.tsx): art, title, artist, «Рок · 1988 · Lossless»,
/// «Слушать» / «Перемешать» / «На это устройство», the tracks (with «Диск N»
/// when there are several discs) and «12 песен, 46 мин».
struct AlbumView: View {
    var albumId: Int64
    @Bindable var model: AppModel
    @State private var loader = PageLoader<AlbumDetail>()

    var body: some View {
        PageStateView(loader: loader, errorTitle: L10n.albumOpenFailed, systemImage: "music.note", retry: reload) { album in
            content(album)
        }
        .task(id: albumId) { await load() }
        .reloadOnLibraryChange(model) { await load(quiet: true) }
        .inlineTitle()
        .toolbar {
            if let a = loader.value, !a.tracks.isEmpty, model.api != nil {
                ToolbarItem(placement: .primaryAction) {
                    // the whole album into a playlist (one song: its «Ещё»)
                    ToolbarButton(systemImage: "text.badge.plus", label: L10n.addToPlaylistMenu) {
                        model.playlistAsk = PlaylistAsk(trackIds: a.tracks.map(\.id))
                    }
                    .disabled(model.serverUnavailable)
                }
            }
        }
    }

    private func content(_ a: AlbumDetail) -> some View {
        let empty = a.tracks.isEmpty
        let discs = Array(Set(a.tracks.map { max($0.discNo, 1) })).sorted()
        let nowId = model.audio.content == .music ? model.audio.currentTrack?.id : nil
        return ScrollView {
            VStack(alignment: .leading, spacing: Tokens.Spacing.s6) {
                MusicHeader(ref: a.card.poster.isEmpty ? nil : a.card.poster) { alignment in
                    PageTitleBlock(title: a.card.title, subtitle: a.artist.name,
                                   subtitleAction: a.artist.id > 0 ? { model.open(.artist(a.artist.id)) } : nil,
                                   lines: [AlbumText.meta(a)], alignment: alignment)
                    ListenShuffleButtons(disabled: empty, onListen: { play(a.tracks, at: 0, shuffle: false) },
                                         onShuffle: { play(a.tracks, at: Int.random(in: 0..<max(a.tracks.count, 1)), shuffle: true) })
                }
                VStack(alignment: .leading, spacing: Tokens.Spacing.s4) {
                    ForEach(discs, id: \.self) { disc in
                        VStack(alignment: .leading, spacing: 0) {
                            if discs.count > 1 {
                                SectionHeader(L10n.disc(disc), style: .subsection)
                                    .padding(.bottom, Tokens.Spacing.s2)
                            }
                            ForEach(Array(a.tracks.enumerated()).filter { max($0.element.discNo, 1) == disc }, id: \.element.id) { i, t in
                                TrackRow(track: t, number: t.trackNo > 0 ? t.trackNo : i + 1, variant: .album, albumArtist: a.artist.name,
                                         current: nowId == t.id, playing: model.audio.isPlaying, menu: SongMenuContext(model: model, hide: .album),
                                         onPlay: { play(a.tracks, at: i, shuffle: false) }) {
                                    SongMenu(song: t, hide: .album, model: model)
                                }
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: Tokens.Spacing.s0_5) {
                        if let y = AlbumText.plausibleYear(a.year) {
                            Text(String(y))
                        }
                        Text(AlbumText.footer(a))
                    }
                    .font(Tokens.Typography.caption)
                    .foregroundStyle(Tokens.Colors.label2)
                    .padding(.top, Tokens.Spacing.s2)
                }
            }
            .frame(maxWidth: Tokens.Control.readableWidth, alignment: .leading)
            .padding(.horizontal, Tokens.Spacing.gutter)
            .padding(.vertical, Tokens.Spacing.s4)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .scrollEdgeEffectStyle(.soft, for: .top)
        .saveToolbarItem(model: model, request: .album(a))
    }

    private func play(_ tracks: [TrackDTO], at i: Int, shuffle: Bool) {
        guard !tracks.isEmpty else { return }
        model.perform(.playAudio(AudioRequest(.tracks(tracks, startIndex: i), shuffle: shuffle)))
    }

    private func reload() { Task { await load() } }

    private func load(quiet: Bool = false) async {
        let id = albumId
        await loader.load(model: model, quiet: quiet, notFound: L10n.albumNotFound, fallback: L10n.albumOpenFailed) { try await $0.album(id: id) }
    }
}
