import SwiftUI
import VaultCore

/// What «Поиск» looks through (web `SearchScope`). Audiobooks and manga live in «Книги».
enum SearchScope: String, CaseIterable, Identifiable, Sendable {
    case all, movies, series, music, books

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: L10n.searchScopeAll
        case .movies: L10n.tabMovies
        case .series: L10n.tabSeries
        case .music: L10n.tabMusic
        case .books: L10n.tabBooks
        }
    }

    var prompt: String {
        switch self {
        case .all: L10n.searchPrompt
        case .movies: L10n.tabMovies
        case .series: L10n.tabSeries
        case .music: L10n.searchPromptMusic
        case .books: L10n.searchPromptBooks
        }
    }

    /// The scope a search opened from this tab starts with.
    init(tab: MainTab) {
        switch tab {
        case .music: self = .music
        case .books: self = .books
        // «Кино и сериалы» holds both: everything, the scope bar narrows it
        case .home, .video, .tv, .search: self = .all
        }
    }

    /// The kinds the addons are asked for (`x/app/search?kind=`): the
    /// catalogs of music and books are searched only in their own scopes,
    /// so «Все» does not ask them on every keystroke. Nil is the answer
    /// without a kind (films and series).
    var addonKind: String? {
        switch self {
        case .all, .movies, .series: nil
        case .music: "music"
        case .books: "book,audiobook"
        }
    }

    /// Narrows a library answer to this scope.
    func narrow(_ r: SearchResult) -> SearchResult {
        switch self {
        case .all: r
        case .movies: SearchResult(library: r.library.filter { $0.kind == "movie" })
        case .series: SearchResult(library: r.library.filter { $0.kind == "series" })
        case .music: SearchResult(artists: r.artists, albums: r.albums, songs: r.songs)
        case .books: SearchResult(books: r.books, audiobooks: r.audiobooks, comics: r.comics)
        }
    }
}

extension SearchScope {
    /// Narrows what the addons found to this scope: titles of its kind
    /// (the music and book scopes have none); cards are of every scope.
    /// Empty sections are left out.
    func narrow(_ sections: [WaySearchSection]) -> [WaySearchSection] {
        let kinds: Set<String>
        switch self {
        case .all: kinds = ["movie", "series"]
        case .movies: kinds = ["movie"]
        case .series: kinds = ["series"]
        case .music, .books: kinds = []
        }
        return sections.compactMap { section in
            var section = section
            section.titles = section.titles.filter { kinds.contains($0.kind) }
            return section.titles.isEmpty && section.cards.isEmpty ? nil : section
        }
    }
}

/// A category tile of the browse screen (web `TILES`).
struct SearchTile: Identifiable {
    var id: String
    var title: String
    var systemImage: String
    var scope: SearchScope
    var colors: Tokens.Gradients.Pair
    var gradient: LinearGradient { colors.gradient }

    static var all: [SearchTile] {
        typealias G = Tokens.Gradients
        return [
            SearchTile(id: "movies", title: L10n.tabMovies, systemImage: "film", scope: .movies, colors: G.tileMovies),
            SearchTile(id: "series", title: L10n.tabSeries, systemImage: "tv", scope: .series, colors: G.tileSeries),
            SearchTile(id: "music", title: L10n.tabMusic, systemImage: "music.note", scope: .music, colors: G.tileMusic),
            SearchTile(id: "books", title: L10n.tabBooks, systemImage: "book", scope: .books, colors: G.tileBooks),
            SearchTile(id: "audiobooks", title: L10n.sectionAudiobooks, systemImage: "headphones", scope: .books, colors: G.tileAudiobooks),
            SearchTile(id: "comics", title: L10n.sectionComics, systemImage: "book.pages", scope: .books, colors: G.tileComics),
        ]
    }
}

/// Recent queries, kept on the device.
enum RecentSearches {
    static let key = "vault.recentSearches"

    static func load(_ d: UserDefaults = .standard) -> [String] { d.stringArray(forKey: key) ?? [] }

    static func adding(_ q: String, to list: [String]) -> [String] {
        let t = q.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count >= 2 else { return list }
        return Array(([t] + list.filter { $0.caseInsensitiveCompare(t) != .orderedSame }).prefix(8))
    }

    static func save(_ list: [String], _ d: UserDefaults = .standard) { d.set(list, forKey: key) }
}

/// The browse screen before typing (the TV app's Search): the category
/// tiles of the library — its kinds and genres, three across — then recent
/// queries. A tile opens its titles. Without any (an empty library, music
/// and books only) the sections' tiles narrow the search instead.
struct SearchBrowseView: View {
    @Binding var scope: SearchScope
    @Binding var query: String
    @Binding var recent: [String]
    /// The library's categories; nil while they load.
    var tiles: [CategoryTile]?
    var open: (Route) -> Void = { _ in }
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var typeSize

    private let columns = [GridItem(.adaptive(minimum: Tokens.Card.tileGrid), spacing: Tokens.Spacing.s3)]

    /// Three across on a phone (the TV app's), two at the accessibility text sizes (a name fits its tile),
    /// more where it is wider.
    private var categoryColumns: [GridItem] {
        sizeClass == .compact
            ? Array(repeating: GridItem(.flexible(), spacing: Tokens.Spacing.s3), count: typeSize.isAccessibilitySize ? 2 : 3)
            : [GridItem(.adaptive(minimum: Tokens.Card.posterGrid.lowerBound), spacing: Tokens.Spacing.s4)]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.s8) {
            if let tiles, !tiles.isEmpty, scope == .all || scope == .movies || scope == .series {
                LazyVGrid(columns: categoryColumns, spacing: Tokens.Spacing.s3) {
                    ForEach(tiles) { t in
                        Button { open(t.route) } label: { CategoryTileView(tile: t) }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("search-category")
                    }
                }
            }
            if !recent.isEmpty {
                VStack(alignment: .leading, spacing: Tokens.Spacing.s2) {
                    HStack {
                        SectionHeader(L10n.searchRecent)
                        Spacer()
                        Button(L10n.searchRecentClear) {
                            recent = []
                            RecentSearches.save([])
                        }
                        .font(Tokens.Typography.caption)
                    }
                    ForEach(recent, id: \.self) { r in
                        Button { query = r } label: {
                            Label(r, systemImage: "magnifyingglass")
                                .font(Tokens.Typography.body)
                                .foregroundStyle(Tokens.Colors.label)
                                .frame(maxWidth: .infinity, minHeight: Tokens.Control.minHit, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                        RowSeparator()
                    }
                }
            }
            if let tiles, tiles.isEmpty { sectionTiles }
        }
        .padding(.horizontal, Tokens.Spacing.gutter)
    }

    /// The sections' tiles: each narrows the search to its section.
    private var sectionTiles: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.s3) {
            SectionHeader(L10n.searchBrowse)
            LazyVGrid(columns: columns, spacing: Tokens.Spacing.s3) {
                ForEach(SearchTile.all) { t in
                    Button {
                        scope = t.scope
                    } label: {
                        SectionTileView(tile: t, selected: scope == t.scope)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(t.title)
                    .accessibilityAddTraits(scope == t.scope ? .isSelected : [])
                }
            }
        }
    }
}
