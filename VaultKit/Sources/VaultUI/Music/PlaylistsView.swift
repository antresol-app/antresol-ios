import SwiftUI
import VaultCore

/// «Плейлисты» (web Playlists.tsx): the profile's playlists as square tiles
/// with «N песен». Songs are added from their «Ещё» menu («Добавить в
/// плейлист…», which can create one); «+» makes an empty one, and a
/// playlist's page renames, reorders, removes and deletes.
struct PlaylistsView: View {
    @Bindable var model: AppModel
    @State private var loader = PageLoader<[PlaylistDTO]>()

    /// A playlist as a library card (the first album cover, «3 песни»).
    static func card(_ p: PlaylistDTO) -> Card {
        Card(id: p.id, kind: "playlist", title: p.name, subtitle: L10n.songsCount(p.trackCount), poster: p.cover ?? "")
    }

    var body: some View {
        PageStateView(loader: loader, errorTitle: L10n.playlistsLoadFailed, systemImage: "icloud.slash", retry: reload) { list in
            if list.isEmpty {
                EmptyStateView(systemImage: "music.note.list", title: L10n.playlistsEmpty, message: nil)
            } else {
                ScrollView {
                    CardGrid(cards: list.map(Self.card)) { model.open(Route.of($0)) }
                        .padding(.horizontal, Tokens.Spacing.gutter)
                        .padding(.bottom, Tokens.Spacing.s10)
                }
                .refreshable { await load(quiet: true) }
            }
        }
        .navigationTitle(L10n.playlists)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                ToolbarButton(systemImage: "plus", label: L10n.newPlaylist) { model.playlistAsk = PlaylistAsk(trackIds: [], create: true) }
                    .disabled(model.serverUnavailable)
            }
        }
        .task { if loader.value == nil { await load() } }
        .reloadOnLibraryChange(model) { await load(quiet: true) }
        .onChange(of: model.playlistsVersion) { Task { await load(quiet: true) } }
    }

    private func reload() { Task { await load() } }

    private func load(quiet: Bool = false) async {
        await loader.load(model: model, quiet: quiet, notFound: L10n.playlistsLoadFailed, fallback: L10n.playlistsLoadFailed) { try await $0.playlists() }
    }
}
