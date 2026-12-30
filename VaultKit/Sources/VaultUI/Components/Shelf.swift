import SwiftUI
import VaultCore

/// What a «Продолжить» card's long-press menu does besides resuming and opening its page (the TV
/// app's menu: Download, Go to Episode, Go to Show, Mark as Watched).
struct ContinueActions {
    /// Where the card's copy on the device stands, without progress (a menu rebuilt by every tick of a
    /// download flickered open; `DownloadCenter.phase(for:)`).
    var phase: (Card) -> SaveState
    /// «Сохранить на устройство» asks for the quality first; the rest act at once.
    var save: (Card, SaveText.Action) -> Void
    /// «Перейти к сериалу»: the page of an episode's series.
    var openShow: (Card) -> Void
    /// «Отметить просмотренной».
    var markWatched: (Card) -> Void
    /// Saving needs the server (cancelling and removing do not), and so does a mark.
    var disabled = false

    /// The menu offers a copy and a mark for the library's own films and episodes, not a member's place
    /// (the Family's card resumes at their place; the mark would be for no one's own).
    static func offersCopy(_ card: Card) -> Bool { ShelfView.resumes(card) && card.viewer == nil }

    /// «Перейти к сериалу»: an episode whose series the card names.
    static func showId(_ card: Card) -> Int64? { card.kind == "episode" ? card.seriesId.flatMap { $0 > 0 ? $0 : nil } : nil }

    /// The key of the card's copy on the device.
    static func key(_ card: Card) -> DownloadKey { DownloadKey(kind: card.kind == "episode" ? .episode : .movie, id: card.id) }

    /// The words of the mark: an episode's, or a film's.
    static func markTitle(_ card: Card) -> String { card.kind == "episode" ? L10n.markEpisodeWatched : L10n.markWatched }

    /// The quality sheet's subject line: the film's title, or an episode's «Fixture Show · Сезон 1, серия 2».
    static func saveTitle(_ card: Card) -> String { card.kind == "episode" && !card.subtitle.isEmpty ? card.subtitle : card.title }
}

/// A titled horizontal row of cards (web Shelf.tsx).
struct ShelfView: View {
    var shelf: Shelf
    /// The title leads to the whole list («Недавно добавленные ›»).
    var onSeeAll: (() -> Void)?
    /// «Продолжить»: a tap resumes the film or episode, and its context
    /// menu (a long press, a secondary click) is the TV app's: «Сохранить на
    /// устройство», «Перейти к серии» («Подробнее» for a film), «Перейти к
    /// сериалу», «Отметить просмотренной».
    var onPlay: ((Card) -> Void)?
    var onSelect: (Card) -> Void
    /// «Продолжить»: a card's «Вернуться к своей отметке» label in its context menu (nil: none), and the action.
    var ownMarkLabel: ((Card) -> String?)?
    var onOwnMark: ((Card) -> Void)?
    /// «Продолжить»: the menu's copy, show and mark rows (nil: none).
    var actions: ContinueActions?

    init(shelf: Shelf, onSeeAll: (() -> Void)? = nil, onPlay: ((Card) -> Void)? = nil,
         ownMarkLabel: ((Card) -> String?)? = nil, onOwnMark: ((Card) -> Void)? = nil, actions: ContinueActions? = nil,
         onSelect: @escaping (Card) -> Void) {
        self.shelf = shelf
        self.onSeeAll = onSeeAll
        self.onPlay = onPlay
        self.ownMarkLabel = ownMarkLabel
        self.onOwnMark = onOwnMark
        self.actions = actions
        self.onSelect = onSelect
    }

    /// The cards a tap on «Продолжить» resumes: films and episodes (an
    /// audiobook or anything else still opens its page).
    static func resumes(_ card: Card) -> Bool { card.inLibrary && (card.kind == "movie" || card.kind == "episode") }

    /// The cards a tap on «Продолжить» starts: those it resumes, and a title watched outside the library (its addon
    /// plays it on). The own-mark lookups go by `resumes` alone (a title off the library has no library progress).
    static func startsOnTap(_ card: Card) -> Bool { resumes(card) || card.isOnline }

    /// «Продолжить» is wide, «Слушали недавно» square, music and audiobooks square, the rest posters (web Home.tsx shelfVariant).
    static func variant(for shelf: Shelf) -> CardView.Variant {
        if shelf.id == "continue" { return .wide }
        if shelf.id == "recently-played" { return .square }
        return variant(for: shelf.cards)
    }

    static func variant(for cards: [Card]) -> CardView.Variant {
        cards.first.map { CardView.isSquare($0.kind) } == true ? .square : .poster
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.s3) {
            Group {
                if let onSeeAll {
                    Button(action: onSeeAll) {
                        HStack(spacing: Tokens.Spacing.s1) {
                            SectionHeader(shelf.title)
                            Image(systemName: "chevron.right")
                                .font(Tokens.Typography.sectionChevron)
                                .foregroundStyle(Tokens.Colors.label2)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                } else {
                    SectionHeader(shelf.title)
                }
            }
            .padding(.horizontal, Tokens.Spacing.gutter)
            ScrollView(.horizontal, showsIndicators: false) {
                ShelfRow(cards: shelf.cards, variant: Self.variant(for: shelf), onPlay: onPlay, onSelect: onSelect,
                         ownMarkLabel: ownMarkLabel, onOwnMark: onOwnMark, actions: actions)
                    .environment(\.zoomContext, shelf.id)
            }
            .contentMargins(.horizontal, Tokens.Spacing.gutter, for: .scrollContent)
            .scrollClipDisabled()
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(shelf.title)
    }
}

/// The cards side by side (the leaf composite for snapshots). Each card
/// takes its width from the scroll view (`Tokens.Card.width`).
struct ShelfRow: View {
    var cards: [Card]
    var variant: CardView.Variant
    var onPlay: ((Card) -> Void)?
    var onSelect: ((Card) -> Void)?
    var ownMarkLabel: ((Card) -> String?)?
    var onOwnMark: ((Card) -> Void)?
    var actions: ContinueActions?
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.zoomTransition) private var zoom
    @Environment(\.zoomContext) private var zoomContext

    var body: some View {
        let regular = sizeClass != .compact
        LazyHStack(alignment: .top, spacing: variant == .wide ? Tokens.Card.episodeCardGap(regular: regular) : Tokens.Spacing.s4) {
            ForEach(cards, id: \.shelfKey) { card in
                Group {
                    if let onSelect, let onPlay, ShelfView.startsOnTap(card) {
                        Group {
                            if variant == .wide {
                                // «Продолжить» as the TV app's: the words over the art, the menu at its «•••» too
                                Button { onPlay(card) } label: {
                                    ContinueCardFace(card: card, saved: actions.map { ContinueActions.offersCopy(card) && $0.phase(card) == .done } ?? false)
                                }
                                .buttonStyle(CardButtonStyle())
                                .accessibilityIdentifier("continue-card")
                                .contextMenu { menuItems(card, onPlay: onPlay, onSelect: onSelect) }
                                .overlay(alignment: .bottomTrailing) {
                                    ContinueMoreButton { menuItems(card, onPlay: onPlay, onSelect: onSelect) }
                                }
                            } else {
                                Button { onPlay(card) } label: { CardView(card: card, variant: variant) }
                                    .buttonStyle(CardButtonStyle())
                                    .contextMenu { menuItems(card, onPlay: onPlay, onSelect: onSelect) }
                            }
                        }
                        .accessibilityAction(named: Self.pageTitle(card)) { select(card, onSelect) }
                    } else if let onSelect {
                        Button { select(card, onSelect) } label: { face(card) }
                            .buttonStyle(CardButtonStyle())
                    } else {
                        face(card)
                    }
                }
                .containerRelativeFrame(.horizontal) { length, _ in
                    variant == .wide ? Tokens.Card.episodeCardWidth(in: length, regular: regular)
                        : Tokens.Card.width(variant, in: length, regular: regular)
                }
            }
        }
    }

    /// A card that does not resume: a wide one keeps the «Продолжить» face (a book of the shelf), the rest the tile.
    @ViewBuilder private func face(_ card: Card) -> some View {
        if variant == .wide { ContinueCardFace(card: card) } else { CardView(card: card, variant: variant) }
    }

    /// The card's menu (a long press, and the «•••» of a wide card): resume, back to one's own mark,
    /// the copy on the device, the episode's and the show's pages, the mark (the TV app's).
    @ViewBuilder private func menuItems(_ card: Card, onPlay: @escaping (Card) -> Void, onSelect: @escaping (Card) -> Void) -> some View {
        Button { onPlay(card) } label: { Label(L10n.resume, systemImage: "play.fill") }
            .accessibilityIdentifier("continue-resume")
        if card.inLibrary, let onOwnMark, let ownLabel = ownMarkLabel?(card) {
            // the card resumes at the Family's place; the member's own is one step away
            Button { onOwnMark(card) } label: {
                Label(ownLabel, systemImage: "arrow.uturn.backward")
            }
            .accessibilityIdentifier("continue-own-mark")
        }
        if let actions, ContinueActions.offersCopy(card) { saveRows(card, actions) }
        Section {
            Button { select(card, onSelect) } label: { Label(Self.pageTitle(card), systemImage: "info.circle") }
            if let actions, let show = ContinueActions.showId(card), show > 0 {
                Button { actions.openShow(card) } label: { Label(L10n.goToShow, systemImage: "info.circle") }
            }
        }
        if let actions, ContinueActions.offersCopy(card) {
            Button { actions.markWatched(card) } label: {
                Label(ContinueActions.markTitle(card), systemImage: "checkmark.circle")
            }
            .disabled(actions.disabled)
        }
    }

    private func select(_ card: Card, _ onSelect: (Card) -> Void) {
        ZoomNote(zoom: zoom, context: zoomContext)(card, onSelect)
    }

    /// The row that opens the card's own page: «Перейти к серии» for an episode (its series' is the next row),
    /// «Подробнее» for the rest.
    static func pageTitle(_ card: Card) -> String { card.kind == "episode" ? L10n.goToEpisode : L10n.details }

    /// «Сохранить на устройство» (or what the copy's state offers): the quality sheet comes first.
    @ViewBuilder private func saveRows(_ card: Card, _ actions: ContinueActions) -> some View {
        let phase = actions.phase(card)
        Section {
            ForEach(SaveText.actions(phase), id: \.self) { action in
                Button { actions.save(card, action) } label: { Label(action.title, systemImage: action.systemImage) }
                    .disabled(actions.disabled && action != .remove && action != .cancel)
            }
        } header: {
            if phase != .none { Text(SaveText.phase(phase)) }
        }
    }
}

/// A titled grid of square cards (Apple Music's «Recently Added»): two
/// columns on iPhone, as many as fit on iPad and Mac.
struct ShelfGrid: View {
    var shelf: Shelf
    var onSelect: (Card) -> Void
    @Environment(\.zoomTransition) private var zoom

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.s3) {
            SectionHeader(shelf.title)
            LazyVGrid(columns: Tokens.Card.columns(Tokens.Card.squareGrid), alignment: .leading, spacing: Tokens.Spacing.s4) {
                ForEach(shelf.cards, id: \.shelfKey) { card in
                    Button { ZoomNote(zoom: zoom, context: shelf.id)(card, onSelect) } label: { CardView(card: card, variant: .square) }
                        .buttonStyle(CardButtonStyle())
                }
            }
            .environment(\.zoomContext, shelf.id)
        }
        .padding(.horizontal, Tokens.Spacing.gutter)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(shelf.title)
    }
}
