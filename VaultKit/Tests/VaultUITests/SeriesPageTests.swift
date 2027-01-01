import SwiftUI
import Testing
import VaultCore
@testable import VaultUI

/// The TV app's series page and player title: the player's
/// small line is the episode and its big line the series; the series page's
/// pill holds the time left, the current episode is a line under it, and the
/// episodes are a carousel of large cards with a «…» each.
@MainActor
@Suite(.serialized) struct SeriesPageTests {
    private func episode(_ n: Int, watched: Bool = false, progress: Double = 0, overview: String? = nil) -> Episode {
        Episode(card: Card(id: Int64(40 + n), kind: "episode", title: n == 2 ? "Blood on Her Hands" : "Episode \(n)",
                           progress: progress, seriesId: 500, watched: watched),
                seasonNo: 1, episodeNo: n, overview: overview, durationMs: 2_640_000, watched: watched)
    }

    private func series(progress: Double = 0.27) -> ItemDetail {
        let eps = [episode(1, watched: true), episode(2, progress: progress, overview: "Tabrizi tries to help Tamar in any way he can."), episode(3)]
        return ItemDetail(card: Card(id: 500, kind: "series", title: "Tehran", year: 2020),
                          seasons: [Season(id: 501, number: 1, title: "Сезон 1", episodes: eps)], next: eps[1], tmdbId: 1399)
    }

    private func chrome(title: String, subtitle: String?, episode: Bool, part: String? = nil) -> PlayerChromeState {
        PlayerChromeState(title: title, subtitle: subtitle, time: 722, total: 2640, reachableEnd: 900, playing: false, waiting: false,
                          partLabel: part, qualityLabel: nil, canPictureInPicture: true, showsFullScreen: false, isFullScreen: false,
                          isEpisode: episode, hasNextEpisode: episode)
    }

    // MARK: the player

    @Test func theEpisodeIsTheSmallLineAndTheSeriesTheBigOne() {
        let s = chrome(title: "Tehran", subtitle: "С1, Э2 · Blood on Her Hands", episode: true)
        #expect(s.contextLine == "С1, Э2 · Blood on Her Hands")
        #expect(s.titleLine == "Tehran")
    }

    @Test func aFilmHasItsYearOverItsTitle() {
        #expect(chrome(title: "Fixture Two", subtitle: "2021", episode: false).contextLine == "2021")
        #expect(chrome(title: "Fixture Two", subtitle: "2021", episode: false).titleLine == "Fixture Two")
        #expect(chrome(title: "Fixture Two", subtitle: "2021", episode: false, part: "Часть 1 из 2").contextLine == "2021 · Часть 1 из 2")
        #expect(chrome(title: "Clip", subtitle: nil, episode: false).contextLine == nil)
    }

    @Test func anEpisodeWithoutItsSeriesLeavesTheSeriesOutOfTheSmallLine() {
        var item = ItemDetail(card: Card(id: 42, kind: "episode", title: "Серия 2", seriesId: 4))
        item.card.subtitle = "Fixture Show · Сезон 1, серия 2"
        let (title, subtitle) = VideoPlayerController.titles(item, series: nil)
        #expect(title == "Fixture Show")
        #expect(subtitle == "Сезон 1, серия 2")
        let (t2, s2) = VideoPlayerController.titles(ItemDetail(card: Card(id: 42, kind: "episode", title: "Episode 2", seriesId: 500)), series: series())
        #expect(t2 == "Tehran")
        #expect(s2 == L10n.episodeCode(season: 1, episode: 2) + " · Blood on Her Hands")
    }

    @Test func thePlayerTitleOnAPhone() throws {
        let view = PlayerChrome(state: chrome(title: "Tehran", subtitle: "С1, Э2 · Blood on Her Hands and a very long episode title", episode: true),
                                actions: .init()) { Image(systemName: "airplayvideo") }
            .frame(height: 760)
            .background(Color.black)
        try SnapshotSupport.snapshot("player-chrome-episode", view, width: 390)
    }

    // MARK: the pill and the episode line

    @Test func theSeriesPillHoldsTheTimeLeft() {
        let state = ActionBarState(item: series(), offline: false)
        // 44 min, 27 % in: 32 min left, said in the pill, not under it
        #expect(state.progressPillTitle == "32 мин")
        #expect(state.remainingLine == nil)
        #expect(state.episodeLead == L10n.episodeCode(season: 1, episode: 2) + " · Blood on Her Hands")
        // not started: words in the pill
        let fresh = ActionBarState(item: series(progress: 0), offline: false)
        #expect(fresh.progressPillTitle == nil)
        #expect(fresh.pillLabel == "Смотреть " + L10n.episodeCode(season: 1, episode: 2))
    }

    @Test func aFilmKeepsItsLineUnderTheRow() {
        let movie = ItemDetail(card: Card(id: 7, kind: "movie", title: "Fixture Two", year: 2021, progress: 0.3),
                               files: [MediaFile(id: 9, name: "f.mkv", size: 1, durationMs: 7_200_000)])
        let state = ActionBarState(item: movie, offline: false)
        #expect(state.progressPillTitle == nil)
        #expect(state.remainingLine == "Осталось 1 ч 24 мин")
        #expect(state.episodeLead == nil)
    }

    @Test func aFamilyPlaceKeepsTheFamilyInThePill() {
        let mark = OwnMarkReturn(libraryItemId: 500, library: OwnMark(itemId: 41, season: 1, episode: 1, positionMs: 43_000), seriesId: 500, family: "Семья")
        let state = ActionBarState(item: series(), offline: false, own: mark)
        #expect(state.progressPillTitle == "32 мин · Семья")
    }

    @Test func theSeriesActionRow() throws {
        let view = VStack(alignment: .leading, spacing: 20) {
            ActionBar(state: ActionBarState(item: series(), offline: false), inWatchlist: false)
            LeadText(lead: "С1, Э2 · Blood on Her Hands", text: "Tabrizi, a local Mossad agent, tries to help Tamar in any way he can, while the Revolutionary Guard closes in.")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 4)
        try SnapshotSupport.snapshot("series-action-row", view, width: 393)
    }

    // MARK: the cards

    @Test func aCardsFooterSaysTheTimeLeftOrTheLength() {
        let seasons = ItemDetailView.episodeSeasons(series(), guide: nil)
        let e = seasons[0].episodes
        #expect(EpisodeCarouselCard.footer(e[0], playable: true) == "44 мин")
        #expect(EpisodeCarouselCard.footer(e[1], playable: true) == "32 мин")
        #expect(EpisodeCarouselCard.footer(e[2], playable: true) == "44 мин")
        #expect(EpisodeCarouselCard.footerSymbol(e[0], playable: true) == "arrow.counterclockwise")
        #expect(EpisodeCarouselCard.footerSymbol(e[1], playable: true) == "play.fill")
        #expect(EpisodeCarouselCard.footerSymbol(e[2], playable: false) == nil)
    }

    /// The row opens at the next episode's card.
    @Test func theRowOpensAtTheNextEpisode() {
        let e = ItemDetailView.episodeSeasons(series(), guide: nil)[0].episodes
        #expect(EpisodeCarousel.opening(e, nextId: 42) == e[1].id)
        // the first card, no next one, or one in another season: from the start
        #expect(EpisodeCarousel.opening(e, nextId: 41) == nil)
        #expect(EpisodeCarousel.opening(e, nextId: nil) == nil)
        #expect(EpisodeCarousel.opening(e, nextId: 900) == nil)
        // the guide's episode the library lacks (no item) is not a next one
        var absent = e
        absent[1].episode = nil
        #expect(EpisodeCarousel.opening(absent, nextId: 42) == nil)
    }

    /// Two cards side by side as the carousel lays them out on a 393-pt phone (ImageRenderer draws no
    /// scroll view): the one under way with «ДАЛЕЕ», its bar and its save ring, the next one peeking.
    @Test func theCards() throws {
        let seasons = ItemDetailView.episodeSeasons(series(), guide: nil)
        let save = EpisodeSave(state: { $0.id == 42 ? .downloading(0.4) : .none }, perform: { _, _ in })
        let width = Tokens.Card.episodeCardWidth(in: 393, regular: false)
        #expect(width == (393 * Tokens.Card.episodeCardShare).rounded())
        let view = HStack(alignment: .top, spacing: Tokens.Card.episodeCardGap(regular: false)) {
            ForEach(seasons[0].episodes.dropFirst()) { entry in
                EpisodeCarouselCard(entry: entry, isNext: entry.episode?.id == 42, seriesArt: series().card, save: save) { _ in }
                    .frame(width: width)
            }
        }
        .frame(width: 393, alignment: .leading)
        .padding(.leading, 20)
        .frame(width: 393, alignment: .leading)
        .clipped()
        .padding(.vertical, 8)
        try SnapshotSupport.snapshot("episode-cards", view, width: 393)
    }

    /// Every card of a row is as tall as the others, whatever its footer holds: a save state's leaf (a ring, a tick,
    /// a warning) is taller than the footer's time, and a watched, saved card used to end a few points below one under way.
    @Test func cardsOfARowAreAsTallWhateverTheirSaveState() throws {
        let seasons = ItemDetailView.episodeSeasons(series(), guide: nil)
        let entry = seasons[0].episodes[0]
        let width = Tokens.Card.episodeCardWidth(in: 1194, regular: true)
        for size in [DynamicTypeSize.xSmall, .large, .xxxLarge] {
            let heights = try [SaveState.none, .preparing(0.2), .downloading(0.4), .done, .interrupted].map { state in
                let save = EpisodeSave(state: { _ in state }, perform: { _, _ in })
                let card = EpisodeCarouselCard(entry: entry, isNext: false, seriesArt: series().card, save: save) { _ in }
                    .environment(\.dynamicTypeSize, size)
                return try SnapshotSupport.render(card, width: width).height
            }
            #expect(Set(heights).count == 1, "card heights \(heights) at \(size)")
        }
    }

    /// An iPad's carousel is the TV app's: a card is 21.8 % of the width with a 1.7 % gap, 4.3 across in landscape
    /// (measured on the reference: 501 px of 2296, 39 px between), no narrower than a phone's least.
    @Test func aWideCarouselHasTheTVAppsCardWidth() {
        let landscape = Tokens.Card.episodeCardWidth(in: 1194, regular: true)
        #expect(landscape == (1194 * 0.218).rounded())
        #expect(abs(Tokens.Card.episodeCardGap(regular: true) / 1194 - 0.017) < 0.001)
        // the margin in, four cards fit the window and the fifth one peeks (the reference: 4.1 across)
        let across = (1194 - 2 * Tokens.Spacing.gutter) / (landscape + Tokens.Card.episodeCardGap(regular: true))
        #expect(across > 4.0 && across < 4.5)
        // narrow windows keep the least a card needs; a phone's share is the old one
        #expect(Tokens.Card.episodeCardWidth(in: 600, regular: true) == Tokens.Card.episodeCardMin)
        #expect(Tokens.Card.episodeCardWidth(in: 393, regular: false) == 244)
        #expect(Tokens.Card.episodeCardGap(regular: false) == Tokens.Spacing.s3)
    }

    /// The cards laid out as an iPad's landscape carousel does (ImageRenderer draws no scroll view).
    @Test func theWideCards() throws {
        let seasons = ItemDetailView.episodeSeasons(series(), guide: nil)
        let save = EpisodeSave(state: { $0.id == 42 ? .downloading(0.4) : .none }, perform: { _, _ in })
        let width = Tokens.Card.episodeCardWidth(in: 1194, regular: true)
        let view = HStack(alignment: .top, spacing: Tokens.Card.episodeCardGap(regular: true)) {
            ForEach(seasons[0].episodes) { entry in
                EpisodeCarouselCard(entry: entry, isNext: entry.episode?.id == 42, seriesArt: series().card, save: save) { _ in }
                    .frame(width: width)
            }
        }
        .padding(.horizontal, Tokens.Spacing.gutter)
        .padding(.vertical, 8)
        try SnapshotSupport.snapshot("episode-cards-wide", view, width: 3 * width + 2 * Tokens.Card.episodeCardGap(regular: true) + 2 * Tokens.Spacing.gutter)
    }
}
