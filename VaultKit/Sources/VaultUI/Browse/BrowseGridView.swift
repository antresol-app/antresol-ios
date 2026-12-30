import SwiftUI
import VaultCore

/// The state of «Фильмы» / «Сериалы»: a sorted poster grid, a `PagedList`
/// of 100 per page.
@MainActor @Observable
final class BrowseGridModel {
    static var pageSize: Int { PagedList<Card>.pageSize }

    let kind: String
    var sort: ItemSort = .recent
    let list = PagedList<Card>()
    /// The library changed while another grid was on screen: its pages are read again when it is shown.
    private(set) var stale = false

    var items: [Card] { list.items }
    var loaded: Bool { list.loaded }
    var error: String? { list.error }
    var hasMore: Bool { list.hasMore }

    init(kind: String) {
        self.kind = kind
    }

    static func title(kind: String) -> String { kind == "series" ? L10n.tabSeries : kind.isEmpty ? L10n.tabVideo : L10n.tabMovies }
    static func emptyTitle(kind: String) -> String { kind == "series" ? L10n.seriesEmpty : kind.isEmpty ? L10n.homeEmpty : L10n.moviesEmpty }

    /// A series among films: «Сериал · Драма» (its first genre), so the tile
    /// tells a show from a film (whose line is its genres, else its year).
    static func labelled(_ card: Card) -> Card {
        guard card.kind == "series" else { return card }
        var c = card
        let genre = card.subtitle.components(separatedBy: " · ").first ?? ""
        c.subtitle = genre.isEmpty ? L10n.kindSeries : L10n.kindSeries + " · " + genre
        return c
    }

    /// The segment's label; a phone gets «Новые» so the three fit (web Browse.tsx `short`).
    static func sortLabel(_ sort: ItemSort, compact: Bool = false) -> String {
        switch sort {
        case .recent: compact ? L10n.sortRecentShort : L10n.sortRecent
        case .title: L10n.sortTitle
        case .year: L10n.sortYear
        }
    }

    /// The current kind and sort; a page of the previous sort is dropped by the list.
    private var fetch: PagedList<Card>.Fetch {
        let kind = kind, sort = sort
        return { api, offset in
            let page = try await api.items(kind: kind, sort: sort, limit: Self.pageSize, offset: offset)
            return (page.items, page.total)
        }
    }

    func load(api: APIClient, quiet: Bool = false, onError: (Error) -> Bool = { _ in false }, onOnline: () -> Void = {}) async {
        await list.load(api: api, quiet: quiet, fallback: L10n.loadFailed, onError: onError, onOnline: onOnline, fetch)
        // a cancelled read (another grid came on screen) leaves it to be read again
        if !Task.isCancelled { stale = false }
    }

    func markStale() {
        if loaded { stale = true }
    }

    /// The grid is on screen: its first page, or, after a change, every page it had again.
    func show(api: APIClient, onError: (Error) -> Bool = { _ in false }, onOnline: () -> Void = {}) async {
        guard !loaded || stale else { return }
        await load(api: api, quiet: loaded, onError: onError, onOnline: onOnline)
    }

    func loadMore(api: APIClient, onError: (Error) -> Bool = { _ in false }, onOnline: () -> Void = {}) async {
        await list.loadMore(api: api, onError: onError, onOnline: onOnline, fetch)
    }
}

/// What «Кино»'s one grid shows: everything, or only films or only series
/// (the ⇅ menu's «Показать»; remembered on the device).
enum VideoShow: String, CaseIterable, Identifiable, Sendable {
    case all, movie, series

    var id: String { rawValue }
    /// The `kind` the server is asked for ("" = both in one list).
    var kind: String { self == .all ? "" : rawValue }

    var title: String {
        switch self {
        case .all: L10n.videoShowAll
        case .movie: L10n.tabMovies
        case .series: L10n.tabSeries
        }
    }

    static let key = "vault.videoShow"
}

/// «Фильмы» / «Сериалы» (web Browse.tsx): a large title, the sort in the
/// bar and an adaptive poster grid that loads more near the end. «Кино»
/// (both kinds) is one grid of films and series together, as the TV app's
/// library: the ⇅ menu holds the sort and a quiet «Показать: Все / Фильмы /
/// Сериалы»; a series' tile says «Сериал» before its genre. Each choice
/// keeps its own grid, sort and scroll while another is shown.
struct BrowseGridView: View {
    @Bindable var model: AppModel
    @State private var grids: [String: BrowseGridModel]
    @AppStorage(VideoShow.key) private var show: VideoShow = .all
    private let single: String?

    init(kind: String, model: AppModel) {
        self.init(kinds: [kind], model: model)
    }

    init(kinds: [String], model: AppModel) {
        self.model = model
        single = kinds.count == 1 ? kinds[0] : nil
        let all = kinds.count == 1 ? kinds : VideoShow.allCases.map(\.kind)
        _grids = State(initialValue: Dictionary(uniqueKeysWithValues: all.map { ($0, BrowseGridModel(kind: $0)) }))
    }

    /// The kind the grid asks for: the single kind of a pushed page, else what «Показать» says.
    private var kind: String { single ?? show.kind }

    private var grid: BrowseGridModel { grids[kind] ?? BrowseGridModel(kind: kind) }

    /// The tab («Кино»): its own large title and the «Показать» filter.
    private var isTab: Bool { single == nil }

    @Environment(\.horizontalSizeClass) private var sizeClass

    /// ⇅ sits in the tab's title row on an iPad: its bar ends with the downloads
    /// count and the avatar (a third item went into «•••» while a save ran), and
    /// the tab bar takes the middle.
    private var sortInTitle: Bool {
        #if os(iOS)
        isTab && sizeClass != .compact
        #else
        false
        #endif
    }

    var body: some View {
        gridPage
    }

    private var gridPage: some View {
        @Bindable var grid = grid
        return ScrollView {
            VStack(alignment: .leading, spacing: Tokens.Spacing.s4) {
                if isTab {
                    TabTitle(title: L10n.tabVideo, caption: show == .all ? nil : show.title) {
                        if sortInTitle { sortMenu($grid.sort, inPage: true) }
                    }
                }
                content
                    .padding(.horizontal, Tokens.Spacing.gutter)
            }
            .padding(.bottom, Tokens.Spacing.s10)
        }
        .background(Tokens.Colors.bg)
        .navigationTitle(isTab ? L10n.tabVideo : BrowseGridModel.title(kind: kind))
        .toolbar { if !sortInTitle { sortItem($grid.sort) } }
        .task(id: kind) { await show() }
        .onChange(of: grid.sort) { Task { await load() } }
        .reloadOnLibraryChange(model) { await libraryChanged() }
        .refreshable { await load(quiet: true) }
    }

    /// ⇅: the sort, and on «Кино» what the grid shows.
    @ToolbarContentBuilder private func sortItem(_ sort: Binding<ItemSort>) -> some ToolbarContent {
        #if os(iOS)
        ToolbarItem(placement: .topBarTrailing) { sortMenu(sort) }
        ToolbarSpacer(.fixed, placement: .topBarTrailing)
        #else
        ToolbarItem(placement: .primaryAction) { sortMenu(sort) }
        #endif
    }

    private func sortMenu(_ sort: Binding<ItemSort>, inPage: Bool = false) -> some View {
        SortMenu(options: ItemSort.allCases, selection: sort, title: { BrowseGridModel.sortLabel($0) }, inPage: inPage) {
            if isTab {
                Picker(selection: $show) {
                    ForEach(VideoShow.allCases) { Text($0.title).tag($0) }
                } label: {
                    Text(L10n.videoShow)
                    Text(show.title)
                }
                .pickerStyle(.menu)
            }
        }
    }

    /// The tiles: on «Кино» (films and series together) a series says so before its genre.
    private var cards: [Card] {
        guard isTab, show == .all else { return grid.items }
        return grid.items.map(BrowseGridModel.labelled)
    }

    private var content: some View {
        PagedContent(list: grid.list, errorTitle: L10n.loadFailed,
                     empty: (kind == "series" ? "tv" : "film", BrowseGridModel.emptyTitle(kind: kind), L10n.gridEmptyHint),
                     retry: { Task { await load() } }, loadMore: { if let api = model.api { Task { await loadMore(api) } } }) {
            CardGrid(cards: cards, grid: Tokens.Card.posterGrid, variant: { _ in .poster }) { model.open(Route.of($0)) }
        }
    }

    private func load(quiet: Bool = false) async {
        guard let api = model.api else { return }
        await grid.load(api: api, quiet: quiet, onError: { model.consume($0) }, onOnline: { model.noteOnline() })
    }

    private func show() async {
        guard let api = model.api else { return }
        await grid.show(api: api, onError: { model.consume($0) }, onOnline: { model.noteOnline() })
    }

    /// The library changed: the grid on screen is read again, the others wait until they are shown.
    private func libraryChanged() async {
        for g in grids.values { g.markStale() }
        await show()
    }

    private func loadMore(_ api: APIClient) async {
        await grid.loadMore(api: api, onError: { model.consume($0) }, onOnline: { model.noteOnline() })
    }
}
