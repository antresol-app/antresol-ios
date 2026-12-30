import Foundation
import Testing
import VaultCore
@testable import VaultUI

/// Which picture a card or an episode tile shows, and what a tap on
/// «Продолжить» does.
@MainActor
@Suite struct CardArtTests {
    private let series = Card(id: 4, kind: "series", title: "Show", poster: "/api/images/local/4/poster",
                              backdrop: "/api/images/local/4/backdrop")

    private func episode(thumb: String = "", poster: String = "/api/images/local/4/poster",
                         backdrop: String = "/api/images/local/4/backdrop") -> Card {
        Card(id: 7, kind: "episode", title: "Серия 2", poster: poster, backdrop: backdrop, seriesId: 4, thumb: thumb)
    }

    /// A wide «Продолжить» episode shows its own picture, not the series backdrop.
    @Test func wideEpisodeCardUsesThumb() {
        #expect(CardView.imageRef(episode(thumb: "/api/images/frame/7"), variant: .wide) == "/api/images/frame/7")
        // an older server: the backdrop as before
        #expect(CardView.imageRef(episode(), variant: .wide) == "/api/images/local/4/backdrop")
        #expect(CardView.imageRef(episode(backdrop: ""), variant: .wide) == "/api/images/local/4/poster")
        // a poster card keeps the poster; a film's thumb (never sent) is ignored
        #expect(CardView.imageRef(episode(thumb: "/api/images/frame/7"), variant: .poster) == "/api/images/local/4/poster")
        var movie = Card(id: 1, kind: "movie", title: "Film", poster: "p", backdrop: "b")
        movie.thumb = "t"
        #expect(CardView.imageRef(movie, variant: .wide) == "b")
        #expect(CardView.imageRef(Card(id: 1, kind: "movie", title: "Film"), variant: .wide) == nil)
    }

    /// A list's book without a cover says its name on the tile; a film or an album does not.
    @Test func coverlessBookIsNamed() {
        #expect(["book", "comic", "comic_volume", "audiobook"].allSatisfy(CardView.namesFallback))
        #expect(!["movie", "series", "episode", "album", "artist"].contains(where: CardView.namesFallback))
    }

    /// The bar is for a title in progress: a watched one (progress 1) is dimmed and
    /// marked instead, never full-barred as well.
    @Test func progressBarOnlyInProgress() {
        func movie(progress: Double, watched: Bool = false) -> Card {
            Card(id: 1, kind: "movie", title: "Film", progress: progress, watched: watched)
        }
        #expect(CardView.showsProgress(movie(progress: 0.4)))
        #expect(!CardView.showsProgress(movie(progress: 0)))
        #expect(!CardView.showsProgress(movie(progress: 1, watched: true)))
        #expect(!CardView.showsProgress(movie(progress: 0.4, watched: true)))
        #expect(!CardView.showsProgress(movie(progress: 1)))
    }

    /// The watched eye is a quarter of the tile's width, 28 to 52 pt.
    @Test func watchedEyeScalesWithTheTile() {
        #expect(WatchedMark.diameter(forWidth: 60) == 28)
        #expect(abs(WatchedMark.diameter(forWidth: 160) - 38.4) < 0.001)
        #expect(WatchedMark.diameter(forWidth: 300) == 52)
        #expect(WatchedMark.diameter(forWidth: 1000) == 52)
    }

    /// An episode tile of the series page: `thumb` first, then its own art,
    /// never the series picture every episode borrows.
    @Test func episodeTileStill() {
        func ep(_ card: Card) -> Episode { Episode(card: card, seasonNo: 1, episodeNo: 2) }
        #expect(EpisodeText.still(ep(episode(thumb: "/api/images/frame/7")), series: series) == "/api/images/frame/7")
        #expect(EpisodeText.still(ep(episode()), series: series) == nil)
        #expect(EpisodeText.still(ep(episode(poster: "/api/images/tmdb/still.jpg")), series: series) == "/api/images/tmdb/still.jpg")
    }

    /// A tap on «Продолжить» resumes films and episodes; «Подробнее» opens them.
    @Test func continueResumesFilmsAndEpisodes() {
        #expect(ShelfView.resumes(episode()))
        #expect(ShelfView.resumes(Card(id: 1, kind: "movie", title: "Film")))
        #expect(!ShelfView.resumes(Card(id: 2, kind: "audiobook", title: "Book")))
        #expect(!ShelfView.resumes(Card(id: 0, kind: "movie", title: "Not here", onServer: false)))
    }

    @Test func trailerChooserTitles() {
        #expect(ActionBar.trailerTitle(Trailer(name: "  Official Trailer ", key: "a")) == "Official Trailer")
        #expect(ActionBar.trailerTitle(Trailer(name: " ", key: "a")) == L10n.trailer)
    }
}
