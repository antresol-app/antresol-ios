import SwiftUI
import VaultCore

/// «Артисты» (web Artists.tsx): round avatars in a grid, more on scroll.
struct ArtistsView: View {
    @Bindable var model: AppModel
    @State private var list = PagedList<Card>()

    var body: some View {
        PagedPage(title: L10n.sectionArtists, list: list, model: model, load: { await load(quiet: $0) }) {
            PagedContent(list: list, errorTitle: L10n.artistsLoadFailed,
                         empty: ("person", L10n.artistsEmpty, L10n.artistsEmptyHint),
                         retry: { Task { await load() } }, loadMore: { Task { await list.loadMore(model: model, Self.fetch) } }) {
                CardGrid(cards: list.items) { model.open(Route.of($0)) }
            }
        }
    }

    private static let fetch: PagedList<Card>.Fetch = { api, offset in
        let page = try await api.artists(limit: 100, offset: offset)
        return (page.items, page.total)
    }

    private func load(quiet: Bool = false) async {
        await list.load(model: model, quiet: quiet, fallback: L10n.artistsLoadFailed, Self.fetch)
    }
}
