import SwiftUI
import VaultCore

/// The album sorts (web Albums.tsx SORTS): the server's value and the label.
enum AlbumSort: String, CaseIterable, Sendable {
    case added, title, artist, year

    var label: String {
        switch self {
        case .added: L10n.albumSortRecent
        case .title: L10n.albumSortTitle
        case .artist: L10n.albumSortArtist
        case .year: L10n.albumSortYear
        }
    }
}

/// «Все альбомы» (web Albums.tsx): every album as squares, the sort in the bar.
struct AlbumsView: View {
    @Bindable var model: AppModel
    @State private var list = PagedList<Card>()
    @State private var sort: AlbumSort = .added

    var body: some View {
        PagedPage(title: L10n.sectionAlbums, list: list, model: model, load: { await load(quiet: $0) }) {
            PagedContent(list: list, errorTitle: L10n.loadFailed,
                         empty: ("music.note", L10n.musicEmpty,
                                 model.me?.isKid == true ? L10n.gridEmptyHint : MusicHomeText.emptyMessage(isKid: false)),
                         retry: { Task { await load() } }, loadMore: { Task { await list.loadMore(model: model, fetch) } }) {
                CardGrid(cards: list.items) { model.open(Route.of($0)) }
            }
        }
        .sortMenu(AlbumSort.allCases, selection: $sort) { $0.label }
        .onChange(of: sort) { Task { await load() } }
    }

    private var fetch: PagedList<Card>.Fetch {
        let sort = sort.rawValue
        return { api, offset in
            let page = try await api.albums(sort: sort, limit: 100, offset: offset)
            return (page.items, page.total)
        }
    }

    private func load(quiet: Bool = false) async {
        await list.load(model: model, quiet: quiet, fallback: L10n.loadFailed, fetch)
    }
}
