import SwiftUI
import VaultCore

/// Главная (web Home.tsx): the hero carousel, then the non-empty shelves in
/// the server's order. Refreshed by AppModel on `library.updated`.
struct HomeView: View {
    @Bindable var model: AppModel
    /// The page has scrolled past the hero: «Главная» leaves the bar.
    @State private var pastHero = false
    /// «Вернуться к своей отметке» of the «Продолжить» cards: looked up when chosen, never on load.
    @State private var ownMarks = HomeOwnMarks()
    /// «Отметить просмотренной» of a «Продолжить» card did not go through.
    @State private var markFailed = false
    @Environment(\.horizontalSizeClass) private var sizeClass

    /// An empty library: the admin learns where files go; the others wait.
    static func emptyMessage(_ me: Me?) -> String {
        me?.isAdmin == true ? L10n.homeEmptyAdmin : L10n.homeEmptyOthers
    }

    var body: some View {
        Group {
            if let home = model.home {
                if home.hero.isEmpty && home.shelves.allSatisfy(\.cards.isEmpty) {
                    EmptyStateView(systemImage: "film", title: L10n.homeEmpty, message: Self.emptyMessage(model.me))
                } else {
                    content(home)
                }
            } else if let error = model.homeError {
                EmptyStateView(title: L10n.homeLoadFailed, message: error, systemImage: "icloud.slash") {
                    Task { await model.loadHome() }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                LoadingView()
            }
        }
        .background(Tokens.Colors.bg)
        .task {
            if model.home == nil { await model.loadHome() }
        }
        .task { await model.ensureWays() }
        // a «Продолжить» card's «Сохранить на устройство» asks for the quality here, over the page
        .qualitySheet(model: model, page: QualityAsk.homePage) { ask, quality, audio in
            Task { await model.saveVideo(itemId: ask.itemId, quality: quality, audio: audio) }
        }
        .alert(L10n.markFailed, isPresented: $markFailed) {}
    }

    private func content(_ home: Home) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.Spacing.s8) {
                if !home.hero.isEmpty {
                    HeroCarousel(items: home.hero, onPlay: play, onDetails: { model.open(.item($0.id)) },
                                 inWatchlist: { model.watchlist.isOn($0.id) }, onToggleWatchlist: toggleWatchlist, paused: pastHero)
                        .containerRelativeFrame(.vertical) { h, _ in
                            max(Tokens.Card.heroMinHeight, h * (sizeClass == .compact ? Tokens.Card.heroScreenSharePhone : Tokens.Card.heroScreenShare))
                        }
                        .task(id: home.hero.map(\.id)) { await loadWatchlist(home.hero) }
                }
                ForEach(home.shelves.filter { !$0.cards.isEmpty }) { shelf in
                    // «Продолжить» resumes on a tap; «Подробнее» is in its context menu
                    if shelf.id == "continue" {
                        ShelfView(shelf: shelf, onPlay: resume(shelf),
                                  ownMarkLabel: { ownMarks.label(for: $0, progressVersion: model.progressVersion, me: model.me) },
                                  onOwnMark: { card in Task { await ownMarks.back(card, model: model) } },
                                  actions: continueActions) { model.open(Route.of($0)) }
                    } else {
                        ShelfView(shelf: shelf, onPlay: resume(shelf)) { model.open(Route.of($0)) }
                    }
                }
            }
            .padding(.bottom, Tokens.Spacing.s10)
        }
        .scrollIndicators(.hidden)
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > Tokens.Card.heroMinHeight / 2 } action: { _, past in
            pastHero = past
        }
        .ignoresSafeArea(edges: home.hero.isEmpty ? [] : .top)
        #if os(iOS)
        // past the hero the shelves pass under the clock and the buttons: the soft blur of
        // the other tabs comes in then (over the hero at rest there is none, as in the TV app)
        .scrollEdgeEffectHidden(!pastHero, for: .top)
        // «Главная» large at the top left over the hero, in the bar's row beside the avatar
        // (the TV app's); it leaves once the page scrolls past the hero (no bar background
        // to stand on over the shelves)
        .toolbar {
            if sizeClass == .compact && !home.hero.isEmpty {
                ToolbarItem(placement: .topBarLeading) {
                    Text(L10n.tabHome)
                        .font(Tokens.Typography.screenTitle)
                        .foregroundStyle(Tokens.Colors.onMedia)
                        .shadow(color: Tokens.Colors.glyphShadow, radius: Tokens.Shadow.textY, y: Tokens.Shadow.textY)
                        .fixedSize()
                        .opacity(pastHero ? 0 : 1)
                        .accessibilityAddTraits(.isHeader)
                }
                .sharedBackgroundVisibility(.hidden)
            }
        }
        #endif
        .refreshable {
            await model.loadHome(quiet: true)
            await model.refreshWays()
        }
    }

    /// The «Продолжить» card's menu beyond resuming: the copy, the series' page, the mark (the TV app's).
    private var continueActions: ContinueActions {
        let center = model.downloadCenter
        return ContinueActions(
            phase: { center.phase(for: ContinueActions.key($0)) },
            save: { card, action in
                model.videoSaveAction(action, key: ContinueActions.key(card), page: QualityAsk.homePage, title: ContinueActions.saveTitle(card))
            },
            openShow: { card in if let id = ContinueActions.showId(card) { model.open(.item(id)) } },
            markWatched: { card in Task { await markWatched(card) } },
            disabled: model.serverUnavailable)
    }

    /// «Отметить просмотренной»: the mark, then Home again (the card leaves «Продолжить»).
    private func markWatched(_ card: Card) async {
        do {
            try await model.setEpisodeWatched(card.id, watched: true)
            await model.loadHome(quiet: true)
        } catch {
            if !model.consume(error) { markFailed = true }
        }
    }

    /// A tap on a «Продолжить» card resumes it; the other shelves open the page.
    private func resume(_ shelf: Shelf) -> ((Card) -> Void)? {
        shelf.id == "continue" ? { play($0) } : nil
    }

    /// The hero's titles: in «Хочу посмотреть» or not (their pages say).
    private func loadWatchlist(_ hero: [Card]) async {
        guard let api = model.api else { return }
        for c in hero where c.id > 0 && model.watchlist.isOn(c.id) == nil {
            guard let detail = try? await api.item(id: c.id), !Task.isCancelled else { continue }
            model.watchlist.note(c.id, detail.inWatchlist)
        }
    }

    /// «+» on the hero: in or out of «Хочу посмотреть» at once, back if the server refuses.
    private func toggleWatchlist(_ card: Card) {
        guard let api = model.api else { return }
        let on = !(model.watchlist.isOn(card.id) ?? false)
        model.watchlist.note(card.id, on)
        Task {
            do {
                try await api.setWatchlist(id: card.id, on: on)
            } catch {
                model.watchlist.note(card.id, !on)
                _ = model.consume(error)
            }
        }
    }

    private func play(_ card: Card) {
        // a title watched outside the library: its addon plays it on (its page when nothing can start it from here)
        if card.isOnline {
            model.playOnline(card) { model.open(Route.of(card)) }
            return
        }
        model.perform(.playVideo(itemId: card.id, fileId: nil, fromStart: false))
    }
}
