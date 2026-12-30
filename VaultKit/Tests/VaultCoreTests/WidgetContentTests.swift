import Foundation
import Testing
@testable import VaultCore

@Suite struct WidgetContentTests {
    let user = "srv/7"
    func card(_ id: Int64, _ kind: String, progress: Double = 0) -> Card { Card(id: id, kind: kind, title: "T\(id)", progress: progress) }

    @Test func linksRoundTrip() {
        for t: WidgetLink.Target in [.page(kind: "book", id: 3), .play(4), .title(kind: "series", tmdbId: 5), .channel(6), .together(7)] {
            let link = WidgetLink(t, user: user)
            #expect(WidgetLink(url: link.url) == link)
        }
        for bad in ["https://page/1?user=a", "antresol://page/0?user=a", "antresol://page/x?user=a", "antresol://together/0?user=a", "antresol://play/1", "antresol://title/1?user=a&kind=x"] {
            #expect(WidgetLink(url: URL(string: bad)!) == nil, "\(bad)")
        }
    }

    /// The invitation's page (`/together/<id>` on the server, the Telegram button's) opens `antresol://together/<id>`
    /// without a profile: the server knows whom the session asks, the link need not say.
    @Test func anInvitationLinkNeedsNoProfile() {
        let link = WidgetLink(url: URL(string: "antresol://together/5")!)
        #expect(link?.target == .together(5))
        #expect(link?.user == "")
        #expect(WidgetLink(url: URL(string: "antresol://page/5?kind=movie")!) == nil, "a page still names its profile")
    }

    @Test func continueKeepsRoomForABookAndAnAlbum() {
        let home = Home(hero: [], shelves: [
            Shelf(id: "continue", title: "", cards: [card(1, "movie", progress: 0.5), card(2, "episode"), card(3, "movie"), card(0, "movie")]),
            Shelf(id: "reading", title: "", cards: [card(9, "book")]), Shelf(id: "recently-played", title: "", cards: [card(8, "album")])])
        let all = WidgetContent.continuing(home, .everything, user: user)
        #expect(all.map(\.id) == ["movie/1", "episode/2", "book/9", "album/8", "movie/3"])
        #expect(WidgetLink(url: all[0].url)?.target == .play(1))
        #expect(WidgetLink(url: all[2].url)?.target == .page(kind: "book", id: 9))
        #expect(WidgetContent.continuing(home, .books, user: user).map(\.id) == ["book/9"])
        #expect(WidgetContent.continuing(Home(hero: [], shelves: []), .everything, user: user).isEmpty)
    }

    @Test func recentTakesTurns() {
        let home = Home(hero: [], shelves: [Shelf(id: "recent-movies", title: "", cards: [card(1, "movie"), card(2, "movie")]),
                                            Shelf(id: "recent-series", title: "", cards: [card(3, "series")])])
        #expect(WidgetContent.recent(home, .everything, user: user).map(\.id) == ["movie/1", "series/3", "movie/2"])
        #expect(WidgetContent.recent(home, .series, user: user).map(\.id) == ["series/3"])
    }

    @Test func upcomingGroupsEpisodesAndSkipsWhatIsOut() {
        let show = TrackTitle(kind: "series", tmdbId: 5, name: "Show")
        let film = TrackTitle(kind: "movie", tmdbId: 6, name: "Film", itemId: 60)
        let now = CalendarDay.parse("2026-12-03")!.addingTimeInterval(50_000)
        let days = [CalendarDay(date: "2026-12-04", items: [TrackingItem(title: show, season: 1, episode: 2), TrackingItem(title: show, season: 1, episode: 3),
                                                             TrackingItem(title: film)]),
                    CalendarDay(date: "2026-12-02", items: [TrackingItem(title: film)]),
                    CalendarDay(date: "2026-12-03", items: [TrackingItem(title: show, season: 1, episode: 1, firstSeen: now)])]
        let all = WidgetContent.upcoming(days, .everything, user: user, now: now) { "s\($0) \($1.lowerBound)-\($1.upperBound)" }
        #expect(all.map(\.title) == ["Show", "Film"])
        #expect(all[0].subtitle == "s1 2-3")
        #expect(WidgetLink(url: all[0].url)?.target == .title(kind: "series", tmdbId: 5))
        #expect(WidgetLink(url: all[1].url)?.target == .page(kind: "movie", id: 60))
        #expect(WidgetContent.upcoming(days, .movies, user: user, now: now) { _, _ in "" }.map(\.title) == ["Film"])
    }

    @Test func tvShowsPickedThenFavourites() throws {
        let json = #"{"channels":[{"id":1,"number":1,"name":"A","category":"x","favorite":false},{"id":2,"number":2,"name":"B","category":"x","favorite":true}]}"#
        let list = try APIClient.decoder.decode(ChannelList.self, from: Data(json.utf8))
        #expect(WidgetContent.onAir(list, picked: [1], user: user, at: Date()).map(\.title) == ["A"])
        #expect(WidgetContent.onAir(list, picked: [], user: user, at: Date()).map(\.title) == ["B"])
        // a channel that is gone falls back to the favourites
        #expect(WidgetContent.onAir(list, picked: [99], user: user, at: Date()).map(\.title) == ["B"])
    }

    @Test func tvChangesWhenProgrammesEnd() {
        let now = Date()
        let u = WidgetLink(.channel(1), user: user).url
        let items = [WidgetItem(id: "a", title: "", url: u, end: now + 60), WidgetItem(id: "b", title: "", url: u, end: now - 60), WidgetItem(id: "c", title: "", url: u, end: now + 60)]
        #expect(WidgetContent.changes(items, after: now) == [now + 60])
    }
}
