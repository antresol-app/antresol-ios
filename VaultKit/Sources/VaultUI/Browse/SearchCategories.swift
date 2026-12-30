import SwiftUI
import VaultCore

/// A tile of «Поиск» before typing (the TV app's Search): a category of the
/// library — «Фильмы», «Сериалы», then its genres, the largest first — with
/// a title's artwork and the name at its bottom.
struct CategoryTile: Identifiable, Equatable {
    var id: String
    var title: String
    /// A representative title's poster (else its backdrop); "" = the gradient alone.
    var art: String
    var route: Route
}

/// The library's films and series by genre (a card's line is its first two
/// genres), loaded once per session for the search page's tiles and a
/// genre's page; the library changing loads it again.
@MainActor @Observable
final class LibraryGenres {
    private(set) var tiles: [CategoryTile] = []
    private(set) var loaded = false
    private(set) var cards: [Card] = []
    @ObservationIgnored private var loading = false

    /// The most titles read (a page of the server is at most 500).
    static let limit = 2000
    static let page = 500

    /// The genres of a film's or a series' card (its line: «Драма · Комедия»).
    nonisolated static func genres(_ card: Card) -> [String] {
        card.subtitle.components(separatedBy: " · ").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// The tiles for these cards: the two kinds (when both are there), then
    /// each genre of at least one title, the largest first; each tile shows a
    /// title no earlier tile used, where there is one.
    nonisolated static func tiles(_ cards: [Card]) -> [CategoryTile] {
        var used = Set<Int64>()
        func art(_ among: [Card]) -> String {
            let withArt = among.filter { !$0.poster.isEmpty || !$0.backdrop.isEmpty }
            let pick = withArt.first { !used.contains($0.id) } ?? withArt.first
            guard let pick else { return "" }
            used.insert(pick.id)
            return pick.poster.isEmpty ? pick.backdrop : pick.poster
        }
        var out: [CategoryTile] = []
        let movies = cards.filter { $0.kind == "movie" }, series = cards.filter { $0.kind == "series" }
        if !movies.isEmpty && !series.isEmpty {
            out.append(CategoryTile(id: "kind:movie", title: L10n.tabMovies, art: art(movies), route: .browse(kind: "movie")))
            out.append(CategoryTile(id: "kind:series", title: L10n.tabSeries, art: art(series), route: .browse(kind: "series")))
        }
        var byGenre: [String: [Card]] = [:]
        var order: [String] = []
        for c in cards {
            for g in genres(c) {
                if byGenre[g] == nil { order.append(g) }
                byGenre[g, default: []].append(c)
            }
        }
        let sorted = order.enumerated().sorted { a, b in
            let ca = byGenre[a.element]?.count ?? 0, cb = byGenre[b.element]?.count ?? 0
            return ca != cb ? ca > cb : a.offset < b.offset
        }.map(\.element)
        for g in sorted {
            let name = g.prefix(1).uppercased(with: L10n.locale) + g.dropFirst()
            out.append(CategoryTile(id: "genre:" + g, title: name, art: art(byGenre[g] ?? []), route: .genre(g)))
        }
        return out
    }

    /// The titles of one genre, in the library's order (newest first).
    func cards(genre: String) -> [Card] {
        cards.filter { Self.genres($0).contains(genre) }
    }

    func load(api: APIClient?, force: Bool = false) async {
        guard let api, !loading, force || !loaded else { return }
        loading = true
        defer { loading = false }
        var all: [Card] = []
        var total = Int.max
        while all.count < min(total, Self.limit) {
            guard let page = try? await api.items(kind: "", sort: .recent, limit: Self.page, offset: all.count), !Task.isCancelled else { return }
            all += page.items
            total = page.total
            if page.items.isEmpty { break }
        }
        cards = all
        tiles = Self.tiles(all)
        loaded = true
    }
}

/// One category tile: the artwork filling a tall rounded tile, darkened at
/// the bottom, the name in bold white at its bottom-left, one size on every
/// tile: a long word breaks over two lines at its hyphenation point.
struct CategoryTileView: View {
    var tile: CategoryTile

    /// The name with soft hyphens in its long words (the language's own break points): a
    /// word too long for the tile breaks over two lines with a hyphen («Докумен-тальный»,
    /// as the TV app's «Documen-tary») at the row's one size, instead of shrinking.
    static func hyphenated(_ text: String) -> String {
        let cyrillic = text.unicodeScalars.contains { (0x0400...0x04FF).contains($0.value) }
        let locale = (cyrillic ? Locale(identifier: "ru") : Locale(identifier: "en")) as CFLocale
        guard CFStringIsHyphenationAvailableForLocale(locale) else { return text }
        return text.split(separator: " ", omittingEmptySubsequences: false).map { word -> String in
            let w = String(word)
            guard w.count > 7 else { return w }
            let ns = w as NSString
            var breaks: [Int] = []
            var index = ns.length
            while index > 0 {
                let at = CFStringGetHyphenationLocationBeforeIndex(ns as CFString, index, CFRange(location: 0, length: ns.length), 0, locale, nil)
                guard at != kCFNotFound, at > 1, at < index else { break }
                if ns.length - at > 1 { breaks.append(at) }
                index = at
            }
            var out = ns as String
            for at in breaks { out = (out as NSString).replacingCharacters(in: NSRange(location: at, length: 0), with: "\u{00AD}") }
            return out
        }.joined(separator: " ")
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Tokens.Radius.card, style: .continuous)
        Color.clear
            .aspectRatio(Tokens.Card.categoryRatio, contentMode: .fit)
            .background(Tokens.Gradients.category(tile.title).gradient)
            .overlay {
                if !tile.art.isEmpty {
                    RemoteImage(ref: tile.art) { Color.clear }
                }
            }
            // darker at the bottom, where the name is
            .overlay { LinearGradient(colors: [.clear, Tokens.Colors.scrim], startPoint: .center, endPoint: .bottom) }
            .overlay(alignment: .bottomLeading) {
                Text(Self.hyphenated(tile.title))
                    .font(Tokens.Typography.categoryTile)
                    .foregroundStyle(Tokens.Colors.onMedia)
                    .lineLimit(2)
                    // only a name that still does not fit in two lines gets a little smaller
                    .minimumScaleFactor(0.85)
                    .allowsTightening(true)
                    .multilineTextAlignment(.leading)
                    .padding(.horizontal, Tokens.Spacing.s2)
                    .padding(.vertical, Tokens.Spacing.s3)
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(Tokens.Colors.hairline, lineWidth: Tokens.Stroke.hairline))
            .contentShape(shape)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(tile.title)
            .accessibilityAddTraits(.isButton)
    }
}

/// A genre's titles (a category tile of «Поиск»): the poster grid.
struct GenreView: View {
    var genre: String
    @Bindable var model: AppModel

    var body: some View {
        let genres = model.search.genres
        ScrollView {
            if genres.loaded {
                CardGrid(cards: genres.cards(genre: genre), grid: Tokens.Card.posterGrid, variant: { _ in .poster }) { model.open(Route.of($0)) }
                    .padding(.horizontal, Tokens.Spacing.gutter)
                    .padding(.bottom, Tokens.Spacing.s10)
            } else {
                LoadingView(inline: true)
                    .padding(.top, Tokens.Spacing.s10)
            }
        }
        .background(Tokens.Colors.bg)
        .navigationTitle(genre.prefix(1).uppercased(with: L10n.locale) + genre.dropFirst())
        .task { await genres.load(api: model.api) }
    }
}

/// A section tile of «Поиск» before there are category tiles: a gradient card with
/// the section's glyph and name at the bottom-left; the selected one is ringed.
struct SectionTileView: View {
    var tile: SearchTile
    var selected: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Tokens.Radius.card, style: .continuous)
        ZStack(alignment: .bottomLeading) {
            shape.fill(tile.gradient)
            VStack(alignment: .leading) {
                Text(tile.title).font(Tokens.Typography.sectionTile)
                Spacer()
                Image(systemName: tile.systemImage).opacity(Tokens.Opacity.tileGlyph)
            }
            .foregroundStyle(Tokens.Colors.onMedia)
            .padding(Tokens.Spacing.s3)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: Tokens.Card.tileHeight)
        .overlay {
            if selected { shape.strokeBorder(Tokens.Colors.onMedia, lineWidth: Tokens.Stroke.selection) }
        }
    }
}
