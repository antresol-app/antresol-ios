import SwiftUI
import VaultCore

/// «Избранное»: the profile's starred songs (`songs?starred=1`, newest star
/// first), more on scroll. A song unstarred anywhere leaves the list at
/// once; playing one queues the list from it.
struct FavoritesView: View {
    @Bindable var model: AppModel
    @State private var list = PagedList<TrackDTO>()

    static let fetch: PagedList<TrackDTO>.Fetch = { api, offset in
        let page = try await api.songs(limit: 100, offset: offset, starred: true)
        return (page.items, page.total)
    }

    /// The loaded songs that are still starred (a star changed in this session wins).
    static func visible(_ items: [TrackDTO], model: AppModel) -> [TrackDTO] {
        items.map(model.shown).filter(\.starred)
    }

    var body: some View {
        let songs = Self.visible(list.items, model: model)
        PagedPage(title: L10n.favorites, list: list, model: model, rows: true, load: { await load(quiet: $0) }) {
            PagedContent(list: list, errorTitle: L10n.songsLoadFailed, isEmpty: songs.isEmpty && !list.hasMore,
                         retry: { Task { await load() } }, loadMore: { Task { await list.loadMore(model: model, Self.fetch) } }) {
                FavoritesEmpty()
            } content: {
                SongRows(songs: songs, second: .both, model: model)
            }
        }
    }

    private func load(quiet: Bool = false) async {
        await list.load(model: model, quiet: quiet, fallback: L10n.songsLoadFailed, Self.fetch)
    }
}

/// «Здесь появятся избранные песни» (snapshot `app-c-music-favorites-empty`).
struct FavoritesEmpty: View {
    var body: some View {
        EmptyStateView(systemImage: "heart", title: L10n.favoritesEmpty, message: nil)
    }
}
