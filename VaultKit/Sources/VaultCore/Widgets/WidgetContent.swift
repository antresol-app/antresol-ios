import Foundation

/// One title of a widget, ready to draw: the picture's bytes are beside it
/// (`WidgetSnapshot.images`), so a timeline entry needs no network.
public struct WidgetItem: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var title: String
    public var subtitle: String
    public var url: URL
    /// 2:3 (or a cover), and 16:9; "" = none.
    public var poster: String
    public var wide: String
    /// 0…1; 0 = not started.
    public var progress: Double
    /// «Скоро выйдет»: the day. «ТВ сейчас»: the programme's start and end.
    public var start: Date?
    public var end: Date?

    public init(id: String, title: String, subtitle: String = "", url: URL, poster: String = "", wide: String = "",
                progress: Double = 0, start: Date? = nil, end: Date? = nil) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.url = url
        self.poster = poster
        self.wide = wide
        self.progress = min(max(progress, 0), 1)
        self.start = start
        self.end = end
    }
}

public enum WidgetContinue: String, Codable, Sendable, CaseIterable { case everything, video, books, music }
public enum WidgetVideoKind: String, Codable, Sendable, CaseIterable { case everything, movies, series }

/// What each widget shows, picked from the API's answers.
public enum WidgetContent {
    /// «Продолжить»: films and episodes, then what is being read, then music.
    public static func continuing(_ home: Home, _ show: WidgetContinue, user: String) -> [WidgetItem] {
        let ids: [String] = switch show {
        case .everything: ["continue", "reading", "recently-played"]
        case .video: ["continue"]
        case .books: ["reading"]
        case .music: ["recently-played"]
        }
        let rows = ids.map { id in home.shelves.first { $0.id == id }?.cards ?? [] }
        let cards: [Card]
        if rows.count > 1 {
            // films first; two places stay for a book and an album, so a small widget of «всё» is not only films
            cards = Array(rows[0].prefix(2)) + rows[1].prefix(1) + rows[2].prefix(1)
                + Array(rows[0].dropFirst(2)) + rows[1].dropFirst() + rows[2].dropFirst()
        } else {
            cards = rows[0]
        }
        return cards.openable.map { c in
            let plays = c.kind == "movie" || c.kind == "episode"
            return item(c, target: plays ? .play(c.id) : .page(kind: c.kind, id: c.kind == "comic_volume" ? c.seriesId ?? c.id : c.id), user: user)
        }
    }

    /// «Новинки»: the newest films and shows, one of each in turn.
    public static func recent(_ home: Home, _ show: WidgetVideoKind, user: String) -> [WidgetItem] {
        let movies = show == .series ? [] : home.shelves.first { $0.id == "recent-movies" }?.cards ?? []
        let series = show == .movies ? [] : home.shelves.first { $0.id == "recent-series" }?.cards ?? []
        var cards: [Card] = []
        for i in 0..<max(movies.count, series.count) {
            if i < movies.count { cards.append(movies[i]) }
            if i < series.count { cards.append(series[i]) }
        }
        return cards.openable.map { item($0, target: .page(kind: $0.kind, id: $0.id), user: user) }
    }

    private static func item(_ c: Card, target: WidgetLink.Target, user: String) -> WidgetItem {
        WidgetItem(id: "\(c.kind)/\(c.id)", title: c.title, subtitle: c.subtitle, url: WidgetLink(target, user: user).url,
                   poster: c.poster, wide: [c.thumb, c.backdrop].first { !$0.isEmpty } ?? "", progress: c.progress)
    }

    /// «Скоро выйдет»: from today on; what is already out stays off, several
    /// episodes of a title on one day are one line.
    public static func upcoming(_ days: [CalendarDay], _ show: WidgetVideoKind, user: String, now: Date = Date(),
                                calendar: Calendar = .current, episodes: (Int, ClosedRange<Int>) -> String) -> [WidgetItem] {
        let today = calendar.startOfDay(for: now)
        var out: [WidgetItem] = []
        for day in days.sorted(by: { $0.date < $1.date }) {
            guard let date = CalendarDay.parse(day.date, calendar: calendar), date >= today else { continue }
            var order: [TrackTitle] = []
            var groups: [TrackTitle: [TrackingItem]] = [:]
            for t in day.items where !t.available {
                if show == .movies && t.title.kind != "movie" || show == .series && t.title.kind != "series" { continue }
                if groups[t.title] == nil { order.append(t.title) }
                groups[t.title, default: []].append(t)
            }
            for title in order {
                let items = groups[title]!
                let target: WidgetLink.Target
                if let id = title.itemId { target = .page(kind: title.kind, id: id) }
                else if title.tmdbId > 0 { target = .title(kind: title.kind, tmdbId: title.tmdbId) }
                else { continue }
                let numbers = items.map(\.episode)
                let line = title.kind == "series" ? episodes(items[0].season, numbers.min()!...numbers.max()!) : ""
                out.append(WidgetItem(id: "\(day.date)/\(title.kind)/\(title.tmdbId)/\(title.itemId ?? 0)", title: title.name, subtitle: line,
                                      url: WidgetLink(target, user: user).url, poster: title.poster,
                                      wide: items.lazy.compactMap(\.still).first ?? "", start: date))
            }
        }
        return out
    }

    /// «ТВ сейчас»: the channels picked; none picked: the favourites, else the list's first.
    public static func onAir(_ list: ChannelList, picked: [Int64], user: String, at now: Date) -> [WidgetItem] {
        var channels = picked.compactMap { id in list.channels.first { $0.id == id } }
        if channels.isEmpty { channels = list.channels.filter(\.favorite) }
        if channels.isEmpty { channels = list.channels }
        return channels.map { ch in
            let p = ch.onAir(at: now).now
            return WidgetItem(id: "channel/\(ch.id)", title: p?.title ?? ch.name, subtitle: ch.name,
                              url: WidgetLink(.channel(ch.id), user: user).url, poster: p?.poster ?? ch.logoUrl ?? "",
                              wide: p?.art ?? ch.logoUrl ?? "", progress: p?.progress(at: now) ?? 0, start: p?.start, end: p?.end)
        }
    }

    /// When «ТВ сейчас» changes next: the ends of what is on, soonest first.
    public static func changes(_ items: [WidgetItem], after now: Date) -> [Date] {
        Array(Set(items.compactMap(\.end).filter { $0 > now })).sorted()
    }
}
