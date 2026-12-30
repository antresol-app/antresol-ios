import SwiftUI
import VaultCore

/// The words of a books list (web BooksGrid.tsx).
enum BooksListText {
    static func title(kind: String) -> String {
        switch kind {
        case "audiobook": L10n.sectionAudiobooks
        case "comic": L10n.sectionComics
        default: L10n.allBooks
        }
    }

    /// «Недавние», «Название», «Автор».
    static func sortLabel(_ sort: BookSort) -> String {
        switch sort {
        case .added: L10n.albumSortRecent
        case .title: L10n.albumSortTitle
        case .author: L10n.bookSortAuthor
        }
    }
}

/// «Все книги» / «Аудиокниги» / «Манга и комиксы» (web BooksGrid.tsx): every
/// item of one kind as a grid of covers, sorted «Недавние / Название /
/// Автор», more loaded near the end.
struct BooksListView: View {
    var kind: String
    @Bindable var model: AppModel
    @State private var list = PagedList<Card>()
    @State private var sort: BookSort = .added

    var body: some View {
        PagedPage(title: BooksListText.title(kind: kind), list: list, model: model, load: { await load(quiet: $0) }) {
            PagedContent(list: list, errorTitle: L10n.loadFailed,
                         empty: ("book", L10n.booksEmpty, BooksHomeText.emptyMessage(isKid: model.me?.isKid ?? false)),
                         retry: { Task { await load() } }, loadMore: { Task { await loadMore() } }) {
                CardGrid(cards: list.items, grid: kind == "audiobook" ? Tokens.Card.squareGrid : Tokens.Card.posterGrid,
                         variant: { CardView.isSquare($0.kind) ? .square : .poster }) { model.open(Route.of($0)) }
            }
        }
        .sortMenu(BookSort.allCases, selection: $sort) { BooksListText.sortLabel($0) }
        .onChange(of: sort) { Task { await load() } }
    }

    private func fetch() -> PagedList<Card>.Fetch {
        let kind = kind, sort = sort
        return { api, offset in
            let page = try await api.books(kind: kind, sort: sort, limit: PagedList<Card>.pageSize, offset: offset)
            return (page.items, page.total)
        }
    }

    private func load(quiet: Bool = false) async {
        await list.load(model: model, quiet: quiet, fallback: L10n.loadFailed, fetch())
    }

    private func loadMore() async {
        await list.loadMore(model: model, fetch())
    }
}
