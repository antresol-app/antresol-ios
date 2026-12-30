import SwiftUI
import VaultCore

/// One server page (an album, an artist, a book…): loading, the value, or
/// the web's «Не удалось открыть …» with the server's words («Такого альбома
/// нет в медиатеке.» for a 404) and «Повторить». A quiet reload (after
/// `library.updated`) never replaces what is on screen with an error.
@MainActor @Observable
final class PageLoader<Value: Sendable> {
    private(set) var value: Value?
    private(set) var error: String?
    /// Bumped by every load: an older answer is dropped.
    @ObservationIgnored private var generation = 0

    init(value: Value? = nil) {
        self.value = value
    }

    /// `savedFallback`: the fetch may answer with a saved copy and says
    /// itself when it reached the server (`AppModel.loadBook`).
    func load(model: AppModel, quiet: Bool = false, notFound: String, fallback: String, savedFallback: Bool = false,
              _ fetch: @escaping @Sendable (APIClient) async throws -> Value) async {
        guard let api = model.api else { return }
        generation += 1
        let gen = generation
        if !quiet { error = nil }
        do {
            let v = try await fetch(api)
            guard gen == generation else { return }
            value = v
            error = nil
            if !savedFallback { model.noteOnline() }
        } catch {
            guard gen == generation, !quiet, !model.consume(error), !(error is CancellationError) else { return }
            if case .notFound? = error as? APIError {
                self.error = notFound
            } else {
                self.error = AppModel.message(for: error, fallback: fallback)
            }
        }
    }

    /// Changes the loaded value in place (an optimistic toggle).
    func update(_ change: (inout Value) -> Void) {
        guard var v = value else { return }
        change(&v)
        value = v
    }
}

/// Loading → content, or the error with «Повторить».
struct PageStateView<Value: Sendable, Content: View>: View {
    var loader: PageLoader<Value>
    var errorTitle: String
    var systemImage: String
    var retry: () -> Void
    @ViewBuilder var content: (Value) -> Content

    var body: some View {
        Group {
            if let value = loader.value {
                content(value)
            } else if let error = loader.error {
                EmptyStateView(title: errorTitle, message: error, systemImage: systemImage, retry: retry)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                LoadingView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Tokens.Colors.bg)
    }
}

/// The white «Слушать» and the glass «Перемешать» of a music page: two
/// equal halves of one row (Apple Music); «На это устройство» sits in the
/// navigation bar (`SaveToolbarItem`).
struct ListenShuffleButtons: View {
    var disabled: Bool
    var onListen: () -> Void
    var onShuffle: () -> Void

    var body: some View {
        // side by side while both labels fit; stacked with large Dynamic Type (never truncated)
        ViewThatFits(in: .horizontal) {
            // a longer label takes more of the row; one line each, so the column is chosen where they do not fit
            ActionRow(fitsLabels: true) { buttons.lineLimit(1) }
            GlassGroup { VStack(spacing: Tokens.Spacing.s3) { buttons } }
        }
        .disabled(disabled)
        .frame(maxWidth: Tokens.Control.actionRowMaxWidth)
    }

    @ViewBuilder private var buttons: some View {
        ActionButton(L10n.listen, systemImage: "play.fill", role: .primary, fill: true, action: onListen)
        ActionButton(L10n.shuffle, systemImage: "shuffle", fill: true, action: onShuffle)
    }
}

/// A list loaded in pages of 100 (films, series, albums, artists, songs,
/// books): a newer first page drops older answers, and the offset counts
/// what the server sent.
@MainActor @Observable
final class PagedList<Item: Sendable & Identifiable> where Item.ID == Int64 {
    typealias Fetch = @Sendable (APIClient, _ offset: Int) async throws -> (items: [Item], total: Int)

    static var pageSize: Int { 100 }

    private(set) var items: [Item] = []
    private(set) var total = 0
    private(set) var loaded = false
    /// The first page failed.
    private(set) var error: String?
    /// A later page failed (the list stays).
    private(set) var moreError: String?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var fetched = 0
    @ObservationIgnored private var loadingMore = false
    /// Changes with every answer: the footer is then new and, still near the end, asks for the next page.
    private(set) var round = 0
    /// The list on screen is the one kept on this device (`ResponseCache`), not yet the server's.
    private(set) var fromCache = false

    var hasMore: Bool { loaded && fetched < total }

    func load(model: AppModel, quiet: Bool = false, fallback: String, _ fetch: @escaping Fetch) async {
        guard let api = model.api else { return }
        await load(api: api, quiet: quiet, fallback: fallback, onError: { model.consume($0) }, onOnline: { model.noteOnline() }, fetch)
    }

    func loadMore(model: AppModel, _ fetch: @escaping Fetch) async {
        guard let api = model.api else { return }
        await loadMore(api: api, onError: { model.consume($0) }, onOnline: { model.noteOnline() }, fetch)
    }

    /// The first page. `quiet` keeps what is on screen when it fails, and
    /// reloads as many pages as were loaded (the list does not shrink to its
    /// first page under a reader who scrolled down), replacing the list
    /// once they are all in;
    /// `onError` lets the app react (true = handled); `onOnline` reports a
    /// request that reached the server.
    func load(api: APIClient, quiet: Bool = false, fallback: String, onError: (Error) -> Bool = { _ in false },
              onOnline: () -> Void = {}, _ fetch: @escaping Fetch) async {
        generation += 1
        let gen = generation
        // an older loadMore no longer blocks paging (its answer is dropped)
        loadingMore = false
        if !quiet { error = nil }
        moreError = nil
        // nothing on screen yet: the first page kept on this device shows at once, the server's replaces it
        if !loaded, let reads = api.cachedReads(), let kept = try? await fetch(reads, 0), gen == generation, !loaded {
            items = Self.unique(kept.items, after: [])
            fetched = kept.items.count
            total = kept.total
            loaded = true
            fromCache = true
            round += 1
        }
        // answered or failed, the page a footer asked for meanwhile may have been dropped: it asks again
        defer { if gen == generation { round += 1 } }
        do {
            let page = try await fetch(api, 0)
            guard gen == generation else { return }
            var list = Self.unique(page.items, after: [])
            var count = page.items.count
            var all = page.total
            while quiet, count < fetched, count < all {
                let more = try await fetch(api, count)
                guard gen == generation else { return }
                if more.items.isEmpty {
                    all = count
                    break
                }
                count += more.items.count
                list += Self.unique(more.items, after: list)
                all = more.total
            }
            items = list
            fetched = count
            total = all
            loaded = true
            fromCache = false
            error = nil
            onOnline()
        } catch {
            // a kept list stays on screen through a failure (the app shows «Нет связи» its own way)
            guard gen == generation, !quiet, !onError(error), !fromCache, !(error is CancellationError) else { return }
            self.error = AppModel.message(for: error, fallback: fallback)
        }
    }

    /// The next page, from the number of items received so far.
    func loadMore(api: APIClient, onError: (Error) -> Bool = { _ in false }, onOnline: () -> Void = {},
                  _ fetch: @escaping Fetch) async {
        guard hasMore, !loadingMore else { return }
        let gen = generation
        let offset = fetched
        loadingMore = true
        defer { if gen == generation { loadingMore = false } }
        moreError = nil
        do {
            let page = try await fetch(api, offset)
            guard gen == generation else { return }
            round += 1
            // the first page came again meanwhile and the list is shorter: this page would leave a gap
            guard offset == fetched else { return }
            fetched += page.items.count
            items += Self.unique(page.items, after: items)
            total = page.items.isEmpty ? fetched : page.total
            onOnline()
        } catch {
            guard gen == generation, !onError(error) else { return }
            moreError = AppModel.message(for: error, fallback: L10n.loadMoreFailed)
        }
    }

    private static func unique(_ new: [Item], after old: [Item]) -> [Item] {
        var seen = Set(old.map(\.id))
        return new.filter { seen.insert($0.id).inserted }
    }
}

/// A paged list's states in one place: the first page's failure with
/// «Повторить», the spinner, the empty state, or the content followed by
/// the load-more footer. Its views sit in the caller's stack.
struct PagedContent<Item: Sendable & Identifiable, Empty: View, Content: View>: View where Item.ID == Int64 {
    var list: PagedList<Item>
    var errorTitle: String
    /// Nil: the list has no items (Favorites passes its still-starred songs).
    var isEmpty: Bool?
    var retry: () -> Void
    var loadMore: () -> Void
    @ViewBuilder var empty: () -> Empty
    @ViewBuilder var content: () -> Content

    var body: some View {
        if let error = list.error {
            EmptyStateView(title: errorTitle, message: error, systemImage: "icloud.slash", retry: retry)
                .frame(maxWidth: .infinity)
                .padding(.top, Tokens.Spacing.s16)
        } else if !list.loaded {
            LoadingView().frame(minHeight: Tokens.Control.loadingHeight)
        } else if isEmpty ?? list.items.isEmpty {
            empty().padding(.top, Tokens.Spacing.s16)
        } else {
            content()
            LoadMoreFooter(hasMore: list.hasMore, error: list.moreError, loadMore: loadMore)
                .id(list.round)
                .id(ObjectIdentifier(list))
                .padding(.top, Tokens.Spacing.s4)
        }
    }
}

extension PagedContent where Empty == EmptyStateView {
    init(list: PagedList<Item>, errorTitle: String, empty: (systemImage: String, title: String, message: String),
         retry: @escaping () -> Void, loadMore: @escaping () -> Void, @ViewBuilder content: @escaping () -> Content) {
        self.init(list: list, errorTitle: errorTitle, isEmpty: nil, retry: retry, loadMore: loadMore,
                  empty: { EmptyStateView(systemImage: empty.systemImage, title: empty.title, message: empty.message) },
                  content: content)
    }
}

/// The page around a paged list (albums, artists, books, songs, favourites):
/// the scrolling column under the title, the first page when it opens, and a
/// quiet reload when the library changes or the list is pulled down. `rows`:
/// a list of rows at the readable width, not a grid at the full one.
struct PagedPage<Item: Sendable & Identifiable, Content: View>: View where Item.ID == Int64 {
    var title: String
    var list: PagedList<Item>
    var model: AppModel
    var rows = false
    var load: (_ quiet: Bool) async -> Void
    @ViewBuilder var content: () -> Content

    var body: some View {
        ScrollView {
            if rows {
                LazyVStack(alignment: .leading, spacing: 0) { content() }
                    .frame(maxWidth: Tokens.Control.readableWidth, alignment: .leading)
                    .padding(.horizontal, Tokens.Spacing.gutter)
                    .padding(.bottom, Tokens.Spacing.s10)
                    .frame(maxWidth: .infinity)
            } else {
                VStack(alignment: .leading, spacing: Tokens.Spacing.s5) { content() }
                    .padding(.horizontal, Tokens.Spacing.gutter)
                    .padding(.bottom, Tokens.Spacing.s10)
            }
        }
        .background(Tokens.Colors.bg)
        .navigationTitle(title)
        .task { if !list.loaded { await load(false) } }
        .reloadOnLibraryChange(model) { await load(true) }
        .refreshable { await load(true) }
    }
}

/// A grid of cards: squares (albums, artists, playlists) unless told
/// otherwise (posters for films, series and books).
struct CardGrid: View {
    var cards: [Card]
    var grid = Tokens.Card.squareGrid
    var variant: (Card) -> CardView.Variant = { _ in .square }
    var onSelect: (Card) -> Void
    @Environment(\.zoomTransition) private var zoom

    var body: some View {
        LazyVGrid(columns: Tokens.Card.columns(grid), alignment: .leading, spacing: Tokens.Spacing.s5) {
            ForEach(cards, id: \.id) { card in
                Button { ZoomNote(zoom: zoom, context: "grid")(card, onSelect) } label: { CardView(card: card, variant: variant(card)) }
                    .buttonStyle(CardButtonStyle())
            }
        }
        .environment(\.zoomContext, "grid")
    }
}

/// The end of a paged list: loads more when it comes near the screen, or the
/// failure with «Повторить». It asks once; `PagedContent` makes it anew with
/// every answer. Where it is on the page decides, not its appearing: a grid's
/// column is not lazy, so there it appears at once, however far down it is.
struct LoadMoreFooter: View {
    var hasMore: Bool
    var error: String?
    var loadMore: () -> Void

    var body: some View {
        if let error {
            VStack(spacing: Tokens.Spacing.s2) {
                Text(error).font(Tokens.Typography.caption).foregroundStyle(Tokens.Colors.label2)
                ActionButton(L10n.retry, size: .compact, action: loadMore)
            }
            .frame(maxWidth: .infinity)
        } else if hasMore {
            LoadingView(inline: true)
                .onGeometryChange(for: Bool.self) { proxy in
                    Self.isNear(top: proxy.frame(in: .scrollView).minY, viewport: proxy.bounds(of: .scrollView)?.height)
                } action: { near in
                    if near { loadMore() }
                }
        }
    }

    /// `top` counts from the top of what the scroll view shows: the footer is
    /// on screen or less than half a screen below it. Outside a scroll view
    /// everything is in sight.
    nonisolated static func isNear(top: CGFloat, viewport: CGFloat?) -> Bool {
        guard let viewport else { return true }
        return top < viewport * 1.5
    }
}
