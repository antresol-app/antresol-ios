import SwiftUI
import VaultCore

/// An artist (web Artist.tsx): a round avatar, the name, «N альбомов»,
/// «Слушать» (the top songs) / «Перемешать» (the whole catalogue),
/// «Популярные песни» (up to 10),
/// then the shelves «Альбомы» and «Встречается в».
struct ArtistView: View {
    var artistId: Int64
    @Bindable var model: AppModel
    @State private var loader = PageLoader<ArtistDetail>()

    var body: some View {
        PageStateView(loader: loader, errorTitle: L10n.artistOpenFailed, systemImage: "person", retry: reload) { artist in
            content(artist)
        }
        .task(id: artistId) { await load() }
        .reloadOnLibraryChange(model) { await load(quiet: true) }
        .inlineTitle()
    }

    private func content(_ d: ArtistDetail) -> some View {
        let top = d.topTracks
        let nowId = model.audio.content == .music ? model.audio.currentTrack?.id : nil
        return ScrollView {
            VStack(alignment: .leading, spacing: Tokens.Spacing.s8) {
                MusicHeader(ref: d.card.poster.isEmpty ? nil : d.card.poster, systemImage: "person", hero: true) { alignment in
                    PageTitleBlock(title: d.card.title, lines: d.albums.isEmpty ? [] : [L10n.albumsCount(d.albums.count)], alignment: alignment)
                    // «Слушать»: the top songs; «Перемешать»: the whole catalogue from the server (web Artist.tsx)
                    ListenShuffleButtons(disabled: top.isEmpty && d.albums.isEmpty, onListen: { play(top, at: 0, shuffle: false) },
                                         onShuffle: { Task { await model.shuffle(.artist(d.card.id)) } })
                }
                .padding(.horizontal, Tokens.Spacing.gutter)
                if !top.isEmpty {
                    VStack(alignment: .leading, spacing: Tokens.Spacing.s3) {
                        SectionHeader(L10n.popularSongs)
                        VStack(spacing: 0) {
                            ForEach(Array(top.prefix(10).enumerated()), id: \.offset) { i, t in
                                TrackRow(track: t, number: i + 1, variant: .songs(.album), albumArtist: d.card.title, current: nowId == t.id,
                                         playing: model.audio.isPlaying, menu: SongMenuContext(model: model, hide: t.artistId == d.card.id ? .artist : .none),
                                         onPlay: { play(top, at: i, shuffle: false) }) {
                                    SongMenu(song: t, hide: t.artistId == d.card.id ? .artist : .none, model: model)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: Tokens.Control.readableWidth, alignment: .leading)
                    .padding(.horizontal, Tokens.Spacing.gutter)
                }
                if !d.albums.isEmpty {
                    ShelfView(shelf: Shelf(id: "albums", title: L10n.sectionAlbums, cards: d.albums)) { model.open(Route.of($0)) }
                }
                if !d.appearsOn.isEmpty {
                    ShelfView(shelf: Shelf(id: "appears-on", title: L10n.appearsOn, cards: d.appearsOn)) { model.open(Route.of($0)) }
                }
            }
            .padding(.vertical, Tokens.Spacing.s4)
        }
        .scrollIndicators(.hidden)
        .scrollEdgeEffectStyle(.soft, for: .top)
    }

    private func play(_ tracks: [TrackDTO], at i: Int, shuffle: Bool) {
        guard !tracks.isEmpty else { return }
        model.perform(.playAudio(AudioRequest(.tracks(tracks, startIndex: i), shuffle: shuffle)))
    }

    private func reload() { Task { await load() } }

    private func load(quiet: Bool = false) async {
        let id = artistId
        await loader.load(model: model, quiet: quiet, notFound: L10n.artistNotFound, fallback: L10n.artistOpenFailed) { try await $0.artist(id: id) }
    }
}
