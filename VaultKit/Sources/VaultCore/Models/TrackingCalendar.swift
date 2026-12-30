import Foundation

/// A title the profile follows (`GET /api/tracking/calendar`'s `title`).
public struct TrackTitle: Decodable, Sendable, Hashable {
    /// series | movie
    public var kind: String
    public var tmdbId: Int64
    public var name: String
    /// An image reference ("" = none).
    public var poster: String
    /// The library's item (nil: not in the library).
    public var itemId: Int64?

    public init(kind: String, tmdbId: Int64, name: String, poster: String = "", itemId: Int64? = nil) {
        self.kind = kind
        self.tmdbId = tmdbId
        self.name = name
        self.poster = poster
        self.itemId = itemId
    }

    enum CodingKeys: String, CodingKey { case kind, tmdbId, name, poster, itemId }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decodeIfPresent(String.self, forKey: .kind) ?? "series"
        tmdbId = try c.decodeIfPresent(Int64.self, forKey: .tmdbId) ?? 0
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        poster = try c.decodeIfPresent(String.self, forKey: .poster) ?? ""
        let item = try c.decodeIfPresent(Int64.self, forKey: .itemId) ?? 0
        itemId = item > 0 ? item : nil
    }
}

/// An episode (or a film's release) of a followed title on a day of the calendar.
public struct TrackingItem: Decodable, Sendable, Hashable {
    public var title: TrackTitle
    public var season: Int
    public var episode: Int
    /// The episode's name ("" for a film).
    public var name: String
    /// The episode's own 16:9 picture, nil: none.
    public var still: String?
    /// When it became available (on the server, or a source an addon found); nil: not yet.
    public var firstSeen: Date?

    public init(title: TrackTitle, season: Int = 0, episode: Int = 0, name: String = "", still: String? = nil, firstSeen: Date? = nil) {
        self.title = title
        self.season = season
        self.episode = episode
        self.name = name
        self.still = still
        self.firstSeen = firstSeen
    }

    enum CodingKeys: String, CodingKey { case title, season, episode, name, still, firstSeen }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = try c.decode(TrackTitle.self, forKey: .title)
        season = try c.decodeIfPresent(Int.self, forKey: .season) ?? 0
        episode = try c.decodeIfPresent(Int.self, forKey: .episode) ?? 0
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        still = try c.decodeIfPresent(String.self, forKey: .still).flatMap { $0.isEmpty ? nil : $0 }
        firstSeen = try? c.decodeIfPresent(Date.self, forKey: .firstSeen)
    }

    public var available: Bool { firstSeen != nil }
}

/// One day of the calendar: `date` is YYYY-MM-DD of the profile's day.
public struct CalendarDay: Decodable, Sendable, Hashable {
    public var date: String
    public var items: [TrackingItem]

    public init(date: String, items: [TrackingItem]) {
        self.date = date
        self.items = items
    }

    enum CodingKeys: String, CodingKey { case date, items }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        date = try c.decode(String.self, forKey: .date)
        items = try c.decodeIfPresent([TrackingItem].self, forKey: .items) ?? []
    }

    /// The local date of `date`.
    public var day: Date? { CalendarDay.parse(date) }

    /// YYYY-MM-DD of a local date (the server's days are the profile's calendar days).
    public static func ymd(_ d: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    public static func parse(_ s: String, calendar: Calendar = .current) -> Date? {
        let p = s.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: p[0], month: p[1], day: p[2]))
    }
}

/// `GET /api/tracking/calendar`.
struct CalendarBody: Decodable {
    var days: [CalendarDay]

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        days = try c.decodeIfPresent([CalendarDay].self, forKey: .days) ?? []
    }

    private enum CodingKeys: String, CodingKey { case days }
}
