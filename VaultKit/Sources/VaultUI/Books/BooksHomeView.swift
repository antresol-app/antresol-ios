import SwiftUI
import VaultCore

/// The words and links of «Книги» (web BooksHome.tsx).
enum BooksHomeText {
    /// «Все книги», «Аудиокниги», «Манга и комиксы» (computed: the words follow the interface language).
    static var links: [(title: String, route: Route)] {
        [
            (L10n.allBooks, .books(kind: "book")), (L10n.sectionAudiobooks, .books(kind: "audiobook")),
            (L10n.sectionComics, .books(kind: "comic")),
        ]
    }

    /// The list a shelf's title leads to (web SEE_ALL).
    static func seeAll(_ shelfId: String) -> Route? {
        switch shelfId {
        case "recent": .books(kind: "book")
        case "audiobooks": .books(kind: "audiobook")
        case "comics": .books(kind: "comic")
        default: nil
        }
    }

    static func emptyMessage(isKid: Bool) -> String {
        isKid ? L10n.booksEmptyKid : L10n.booksEmptyHint
    }
}

/// «Книги» (web BooksHome.tsx): the library links and the shelves from
/// `/api/books/home` — «Читаю сейчас», «Хочу прочитать», «Недавно
/// добавленные», «Аудиокниги», «Манга и комиксы», «Прочитано».
struct BooksHomeView: View {
    @Bindable var model: AppModel
    @State private var loader = PageLoader<BooksHome>()

    var body: some View {
        PageStateView(loader: loader, errorTitle: L10n.booksLoadFailed, systemImage: "icloud.slash", retry: reload) { home in
            content(home.shelves.filter { !$0.cards.isEmpty })
        }
        .navigationTitle(L10n.tabBooks)
        .task { if loader.value == nil { await load() } }
        .reloadOnLibraryChange(model) { await load(quiet: true) }
        // «Читаю сейчас» follows a reader that just closed
        .onChange(of: model.progressVersion) { Task { await load(quiet: true) } }
    }

    @ViewBuilder private func content(_ shelves: [Shelf]) -> some View {
        if shelves.isEmpty {
            EmptyTabPage(tab: L10n.tabBooks, systemImage: "book", title: L10n.booksEmpty,
                         message: BooksHomeText.emptyMessage(isKid: model.me?.isKid ?? false)) { await load(quiet: true) }
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: Tokens.Spacing.s8) {
                    TabTitle(title: L10n.tabBooks)
                    links
                    ForEach(shelves) { shelf in
                        ShelfView(shelf: shelf, onSeeAll: BooksHomeText.seeAll(shelf.id).map { route in { model.open(route) } }) {
                            model.open(Route.of($0))
                        }
                    }
                }
                .padding(.top, Tokens.Spacing.s2)
                .padding(.bottom, Tokens.Spacing.s10)
            }
            .scrollIndicators(.hidden)
            .refreshable { await load(quiet: true) }
        }
    }

    private var links: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Tokens.Spacing.s2) {
                ForEach(BooksHomeText.links, id: \.title) { link in
                    ChipButton(link.title) { model.open(link.route) }
                }
            }
            .padding(.horizontal, Tokens.Spacing.gutter)
        }
        .scrollClipDisabled()
    }

    private func reload() { Task { await load() } }

    private func load(quiet: Bool = false) async {
        await loader.load(model: model, quiet: quiet, notFound: L10n.booksLoadFailed, fallback: L10n.booksLoadFailed) { try await $0.booksHome() }
    }
}
