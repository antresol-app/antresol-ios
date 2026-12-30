import SwiftUI
import VaultCore

/// The empty state's words (web MusicHome.tsx).
enum MusicHomeText {
    static func emptyMessage(isKid: Bool) -> String {
        isKid ? L10n.musicEmptyKid : L10n.musicEmptyHint
    }

    /// «Все альбомы», «Артисты», «Песни», «Плейлисты», «Избранное» (computed: the words follow the interface language).
    static var links: [(title: String, route: Route, symbol: String)] {
        [
            (L10n.playlists, .playlists, "music.note.list"), (L10n.sectionArtists, .artists, "music.mic"),
            (L10n.allAlbums, .albums, "square.stack"), (L10n.sectionSongs, .songs, "music.note"),
            (L10n.favorites, .favorites, "heart"),
        ]
    }
}

/// «Музыка» (web MusicHome.tsx): «Перемешать все», the library links,
/// «Жанры» and the shelves of square tiles from `/api/music/home`.
struct MusicHomeView: View {
    @Bindable var model: AppModel
    @State private var loader = PageLoader<MusicHome>()
    /// `/api/music/genres`; a failed load leaves the row hidden (web).
    @State private var genres: [GenreDTO] = []
    @State private var shuffling = false

    var body: some View {
        PageStateView(loader: loader, errorTitle: L10n.musicLoadFailed, systemImage: "icloud.slash", retry: reload) { home in
            content(home.shelves.filter { !$0.cards.isEmpty })
        }
        .navigationTitle(L10n.tabMusic)
        .task { if loader.value == nil { await load() } }
        .reloadOnLibraryChange(model) { await load(quiet: true) }
    }

    @ViewBuilder private func content(_ shelves: [Shelf]) -> some View {
        if shelves.isEmpty {
            EmptyTabPage(tab: L10n.tabMusic, systemImage: "music.note", title: L10n.musicEmpty,
                         message: MusicHomeText.emptyMessage(isKid: model.me?.isKid ?? false)) { await load(quiet: true) }
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: Tokens.Spacing.s8) {
                    TabTitle(title: L10n.tabMusic)
                    VStack(alignment: .leading, spacing: Tokens.Spacing.s3) {
                        links
                        ShuffleAllButton(busy: shuffling) { shuffle(.all) }
                            .padding(.horizontal, Tokens.Spacing.gutter)
                    }
                    ForEach(shelves.filter { $0.id == "recent-albums" }) { shelf in
                        ShelfGrid(shelf: shelf) { model.open(Route.of($0)) }
                    }
                    GenreRow(genres: genres) { shuffle(.genre($0)) }
                    ForEach(shelves.filter { $0.id != "recent-albums" }) { shelf in
                        ShelfView(shelf: shelf) { model.open(Route.of($0)) }
                    }
                }
                .padding(.top, Tokens.Spacing.s2)
                .padding(.bottom, Tokens.Spacing.s10)
            }
            .scrollIndicators(.hidden)
            .refreshable { await load(quiet: true) }
        }
    }

    /// Apple Music's library list: accent symbol, title, chevron.
    private var links: some View {
        VStack(spacing: 0) {
            ForEach(MusicHomeText.links, id: \.title) { link in
                ListRow(title: link.title, compact: true, separatorInset: Tokens.Spacing.s10,
                        action: { model.open(link.route) }) {
                    Image(systemName: link.symbol)
                        .font(Tokens.Typography.icon)
                        .foregroundStyle(Tokens.Colors.accent)
                        .frame(width: Tokens.Spacing.s6)
                } accessory: {
                    Image(systemName: "chevron.right")
                        .font(Tokens.Typography.caption.weight(.semibold))
                        .foregroundStyle(Tokens.Colors.label3)
                }
            }
        }
        .padding(.horizontal, Tokens.Spacing.gutter)
    }

    private func reload() { Task { await load() } }

    private func shuffle(_ source: ShuffleSource) {
        guard !shuffling else { return }
        shuffling = true
        Task {
            await model.shuffle(source)
            shuffling = false
        }
    }

    private func loadGenres() async {
        guard let api = model.api else { return }
        do {
            genres = try await api.genres()
        } catch {
            // the row stays as it was (hidden on a first failure)
        }
    }

    /// The home, then «Жанры» (web: loaded with the home).
    private func load(quiet: Bool = false) async {
        await loader.load(model: model, quiet: quiet, notFound: L10n.musicLoadFailed, fallback: L10n.musicLoadFailed) { try await $0.musicHome() }
        await loadGenres()
    }
}

/// «Перемешать все» (web MusicHome.tsx: a secondary button with the
/// shuffle icon): the music home's header and the offline home's music.
struct ShuffleAllButton: View {
    var busy = false
    var action: () -> Void

    var body: some View {
        ChipButton(L10n.shuffleAll, systemImage: "shuffle", busy: busy, action: action)
            .accessibilityLabel(L10n.shuffleAll)
    }
}
