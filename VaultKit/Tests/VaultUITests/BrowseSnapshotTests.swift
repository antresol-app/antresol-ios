import SwiftUI
import Testing
import VaultCore
@testable import VaultUI

@MainActor
@Suite(.serialized) struct BrowseSnapshotTests {
    private func home() throws -> Home { try DemoData.decode(Home.self, "home") }

    @Test func cardPoster() throws {
        let card = try #require(try home().shelves.first { $0.id == "recent-movies" }?.cards.first)
        try SnapshotSupport.snapshot("card-poster", CardView(card: card, variant: .poster).frame(width: 160).padding(16), width: 192)
    }

    /// A watched card (dimmed, the eye, no bar), one in progress (the bar) and a plain one.
    @Test func cardStates() throws {
        var cards = Array(try #require(try home().shelves.first { $0.id == "recent-movies" }).cards.prefix(3))
        cards[0].watched = true
        cards[0].progress = 1
        cards[1].watched = false
        cards[1].progress = 0.4
        cards[2].watched = false
        cards[2].progress = 0
        let view = HStack(alignment: .top, spacing: 16) {
            ForEach(cards) { CardView(card: $0, variant: .poster).frame(width: 120) }
        }
        .padding(16)
        try SnapshotSupport.snapshot("card-states", view, width: 440)
    }

    /// On iPad a logo narrower than its box starts at the column's edge, like the lines under it; a phone centres both.
    /// (The words stand in for the logo: nothing is loaded here.)
    @Test func aNarrowLogoStandsAtTheColumnsEdge() throws {
        func leftEdge(_ alignment: Alignment) throws -> CGFloat {
            let view = TitleArt(title: "Дюна", logo: "logo", font: Tokens.Typography.screenTitle,
                                maxLogoHeight: Tokens.Card.logoHeight, alignment: alignment)
            let image = try SnapshotSupport.render(view, width: Tokens.Card.logoWidth, scale: 1)
            let px = SnapshotSupport.rgba(image), w = image.width, rows = 0..<image.height
            return CGFloat(try #require((0..<w).first { x in rows.contains { y in px[(y * w + x) * 4] > 100 } }))
        }
        let wide = try leftEdge(.leading), phone = try leftEdge(.center)
        #expect(wide < 10)
        #expect(phone > 60)
    }

    @Test func cardWide() throws {
        let card = try #require(try home().shelves.first { $0.id == "continue" }?.cards.first { $0.progress > 0 })
        try SnapshotSupport.snapshot("card-wide", CardView(card: card, variant: .wide).frame(width: 300).padding(16), width: 332)
    }

    @Test func shelfRow() throws {
        let shelf = try #require(try home().shelves.first { $0.id == "recent-movies" })
        let view = VStack(alignment: .leading, spacing: Tokens.Spacing.s3) {
            SectionHeader(shelf.title)
            ScrollView(.horizontal) { ShelfRow(cards: shelf.cards, variant: ShelfView.variant(for: shelf)) }
        }
        .padding(16)
        try SnapshotSupport.snapshot("shelf-row", view, width: 600)
    }

    /// Shelf cards fill the width: whole cards plus a peek of the next one,
    /// about the ideal width (2 posters on an iPhone, 4 on an iPad in portrait, 6 in landscape).
    @Test func shelfCardWidths() {
        let s = Tokens.Spacing.s4, peek = Tokens.Card.peek
        for (length, regular, cards) in [(CGFloat(362), false, 2.0), (794, true, 4), (1154, true, 6)] {
            let w = Tokens.Card.width(.poster, in: length, regular: regular)
            #expect(abs(cards * (w + s) + peek * w - length) < 0.5)
        }
        #expect(Tokens.Card.width(.wide, in: 362, regular: false) > 250)
    }

    @Test func actionBar() throws {
        let movie = try DemoData.decode(ItemDetail.self, "items-1")
        // one row now: little room above it, or its top 20 % is only background
        let view = ActionBar(state: ActionBarState(item: movie, offline: false), inWatchlist: true)
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
        try SnapshotSupport.snapshot("action-bar", view, width: 390)
    }

    /// A title the library lacks: the split «Смотреть ▾», «Трейлер» and a «keep» ring; at an iPhone SE's width the
    /// round buttons go under the main one.
    @Test(arguments: [390.0, 320.0]) func actionBarWithWays(width: Double) throws {
        let item = ItemDetail(title: TitleInfo(tmdbId: 603, kind: "movie", title: "Матрица", year: 1999))
        let watch = WayEntry(addon: "a", way: AddonWay(id: "w", label: "Смотреть здесь", icon: .globe, role: .watch, hint: "Сразу"))
        let keep = WayEntry(addon: "a", way: AddonWay(id: "k", label: "Взять", icon: .download, role: .keep, scope: .outside))
        let view = ActionBar(state: ActionBarState(item: item, offline: false), inWatchlist: false,
                             trailers: [Trailer(name: "T", key: "k")], ways: WayBar(watch: [watch], keep: [keep]))
            .padding(.horizontal, 20)
            .padding(.vertical, 4)
        try SnapshotSupport.snapshot("action-bar-ways-\(Int(width))", view, width: width)
    }

    /// The guide's cards: library episodes, then an aired one the library
    /// lacks (dimmer, «Нет в медиатеке») and one still to air.
    @Test func episodeGuideCards() throws {
        let series = try DemoData.decode(ItemDetail.self, "items-4")
        let season = try #require(series.seasons.first)
        let n = season.episodes.count
        let entries = [GuideEpisode(season.episodes[0])] + [
            GuideEpisode(season: season.number, number: n + 1, name: "Third", airDate: "2026-10-15", state: .missing),
            GuideEpisode(season: season.number, number: n + 2, airDate: "2026-11-21", state: .upcoming),
        ]
        let width = Tokens.Card.episodeCardWidth(in: 390, regular: false)
        let view = HStack(alignment: .top, spacing: Tokens.Card.episodeCardGap(regular: false)) {
            ForEach(entries) { entry in
                EpisodeCarouselCard(entry: entry, isNext: false, seriesArt: series.card, marks: true) { _ in }
                    .frame(width: width)
            }
        }
        .padding(16)
        try SnapshotSupport.snapshot("episode-guide-cards", view, width: 3 * width + 2 * Tokens.Spacing.s3 + 32)
    }

    /// A film's badges on a phone: whole badges wrap onto a centred second
    /// row, none breaks inside its frame («Knives Out»: rating, quality,
    /// audio and subtitle languages).
    @Test func detailBadgesWrap() throws {
        let view = VStack(spacing: 8) {
            Text("2019 · 2 hr 10 min · Comedy, Crime").font(Tokens.Typography.meta).foregroundStyle(Tokens.Colors.label2)
            ChipFlow(spacing: 8, centered: true) {
                ForEach(["12A", "HD", "1080p", "Audio RU UK EN", "Subtitles RU EN"], id: \.self) { Badge($0) }
            }
        }
        .padding(.horizontal, 16)
        try SnapshotSupport.snapshot("detail-badges", view, width: 300)
    }
}
