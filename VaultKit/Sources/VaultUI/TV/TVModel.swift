import Foundation
import Observation
import VaultCore

/// «Каналы» or «Телегид»: the two views of «ТВ».
enum TVView: String, Hashable, CaseIterable {
    case channels, guide

    var title: String {
        switch self {
        case .channels: L10n.tvChannels
        case .guide: L10n.tvGuideGrid
        }
    }
}

/// The state of «ТВ»: the profile's one numbered list (refreshed while the
/// tab is on screen: now / next move on every few minutes), its favourites
/// and last channel, the filter and the guide.
@MainActor @Observable
final class TVModel {
    /// nil until the first load; in the server's order (favourites first
    /// when `favoritesFirst`, each part by number).
    private(set) var channels: [Channel]?
    /// The profile wants its favourites on top (the server's answer; an
    /// older server sends none: its list is by number).
    private(set) var favoritesFirst = false
    /// The channel this profile tuned in last (the server's).
    private(set) var lastChannel: Int64?
    /// The server's categories (AI topics, sources, groups) in its order; nil
    /// from an older server.
    private(set) var serverCategories: [ChannelCategory]?
    private(set) var error: String?
    var view: TVView = .channels
    var filter: ChannelFilter = .all
    /// A favourite toggle failed (the list is put back).
    var favoriteError: String?
    let guide = GuideModel()

    /// How often an open tab asks again when it cannot tell better (no list
    /// yet, nothing on air).
    static let refresh: Duration = .seconds(30)

    /// How long until the list has something new: the first programme on air
    /// ends (the server's now / next move on then), not sooner than a minute
    /// (a long list of channels always has one ending within seconds; the
    /// tab never asks more often than it did every 30 s) and not later than
    /// 5 minutes (a rescheduled guide, a channel added); `refresh` when none
    /// is on air.
    func refreshDelay(now: Date = Date()) -> Duration {
        guard let end = channels?.compactMap({ $0.now?.end }).filter({ $0 > now }).min() else { return Self.refresh }
        return .seconds(min(max(end.timeIntervalSince(now) + 1, 60), 300))
    }

    /// The categories the list has, in the server's order (its AI topics,
    /// the sources, the playlists' groups; an older server: the channels'
    /// own categories by their lowest number).
    var categories: [ChannelCategory] { Channels.categoryList(channels ?? [], server: serverCategories) }

    /// The filters (the web's first level): «Избранное», «Все каналы», then the categories.
    var filters: [ChannelFilter] { [.favorites, .all] + categories.map { .category($0.id) } }

    /// The list the filter shows, in the server's order.
    var shown: [Channel] { Channels.filtered(channels ?? [], filter, exclusive: exclusive) }

    /// The exclusive categories (the adult one): their channels show only there.
    var exclusive: Set<String> { Channels.exclusiveIDs(serverCategories) }

    /// A filter's name: «Все», «Избранное», a category's name (the server's,
    /// else a group's own) or «Без категории».
    func title(_ f: ChannelFilter) -> String {
        switch f {
        case .all: L10n.tvAllSections
        case .favorites: L10n.favorites
        case .category(let id): Channels.categoryName(id, in: serverCategories ?? []) ?? L10n.tvNoCategory
        }
    }

    /// `quiet` keeps what is shown when the refresh fails.
    func load(api: APIClient, quiet: Bool = false, onError: (Error) -> Bool = { _ in false }, onOnline: () -> Void = {}) async {
        do {
            let list = try await api.channels()
            // the server's order as it is (favourites first when the profile wants them so);
            // the 30-second refresh mostly brings the same list: the page is not rebuilt for it
            let sorted = list.channels
            let first = list.favoritesFirst ?? false
            if favoritesFirst != first { favoritesFirst = first }
            guide.favoritesFirst = first
            if channels != sorted { channels = sorted }
            if lastChannel != list.lastChannel { lastChannel = list.lastChannel }
            if serverCategories != list.categories { serverCategories = list.categories }
            if error != nil { error = nil }
            // a category nobody is in any more: back to all
            let exclusive = Channels.exclusiveIDs(list.categories)
            if case .category = filter, !sorted.contains(where: { filter.admits($0, exclusive: exclusive) }) { filter = .all }
            onOnline()
        } catch is CancellationError {
        } catch {
            if onError(error) { return }
            if quiet && channels != nil { return }
            self.error = (error as? APIError)?.message ?? L10n.tvLoadFailed
        }
    }

    /// The player tuned a channel in: it is the last one now.
    func tunedIn(_ id: Int64) { lastChannel = id }

    /// Stars or unstars a channel: the list changes at once, the server
    /// follows (PUT / DELETE …/favorite); a failure puts it back.
    func setFavorite(_ id: Int64, _ on: Bool, api: APIClient) async {
        apply(id, on)
        guide.setFavorite(id, on)
        do {
            try await api.setChannelFavorite(id: id, on)
        } catch is CancellationError {
        } catch {
            apply(id, !on)
            guide.setFavorite(id, !on)
            favoriteError = (error as? APIError)?.message ?? L10n.genericError
        }
    }

    func isFavorite(_ id: Int64) -> Bool { channels?.first { $0.id == id }?.favorite ?? false }

    /// The star and, with favourites first, the channel's new place (as the server will send it).
    private func apply(_ id: Int64, _ on: Bool) {
        guard var list = channels, let i = list.firstIndex(where: { $0.id == id }) else { return }
        list[i].favorite = on
        channels = Channels.reordered(list, moving: id, favoritesFirst: favoritesFirst)
    }
}

/// «Телегид»: a window of every channel's programmes (`GET /api/channels/epg`).
/// The window starts on a half hour; «Раньше» / «Позже» page it by
/// `hours`, «Сейчас» brings it back round the present.
@MainActor @Observable
final class GuideModel {
    /// The window, its rows in the server's order (the channel list's).
    private(set) var window: ChannelEPGWindow? {
        didSet { revision += 1 }
    }
    /// As `TVModel.favoritesFirst`: a star moves its row.
    var favoritesFirst = false
    /// The window's median programme length in minutes (nil: no programmes):
    /// the grid's time scale comes from it, taken once per window.
    private(set) var medianMinutes: Double?
    private(set) var error: String?
    private(set) var loading = false
    /// The window's start (nil: round now).
    private(set) var from: Date?
    /// How many hours one window holds.
    static let hours = 6
    /// How often an open guide asks again (a window of six hours rarely changes).
    static let refresh: Duration = .seconds(300)
    /// The guide starts this far back from now (the schedule keeps 7 days; the server allows 12 h).
    static let back: TimeInterval = 3 * 3600
    /// The furthest ahead the server has a schedule.
    static let ahead: TimeInterval = 47 * 3600

    /// The half hour at or before `date`.
    static func halfHour(_ date: Date) -> Date {
        let s = date.timeIntervalSinceReferenceDate
        return Date(timeIntervalSinceReferenceDate: (s / 1800).rounded(.down) * 1800)
    }

    /// The default window: from the half hour an hour before now.
    static func start(now: Date) -> Date { halfHour(now.addingTimeInterval(-3600)) }

    func start(now: Date) -> Date { from ?? Self.start(now: now) }

    var canGoEarlier: Bool {
        guard let f = from else { return true }
        return f.addingTimeInterval(-Double(Self.hours) * 3600) >= Date().addingTimeInterval(-Self.back - 1800)
    }

    var canGoLater: Bool {
        start(now: Date()).addingTimeInterval(Double(Self.hours) * 3600) < Date().addingTimeInterval(Self.ahead)
    }

    /// Whether the window holds the present.
    func holdsNow(_ now: Date) -> Bool {
        let s = start(now: now)
        return s <= now && now < s.addingTimeInterval(Double(Self.hours) * 3600)
    }

    /// How far a drag past an end moves the window: two hours of it stay on
    /// screen (more than a phone shows), so the moment at the edge is in both.
    static let shiftHours = hours - 2

    /// The finger went past an end of the window (`step` -1 / +1): the
    /// neighbouring window, overlapping this one, within what the server keeps.
    func shift(_ step: Int, api: APIClient, now: Date = Date()) async {
        let next = start(now: now).addingTimeInterval(Double(step * Self.shiftHours) * 3600)
        let lowest = Self.halfHour(now.addingTimeInterval(-Self.back))
        let highest = Self.halfHour(now.addingTimeInterval(Self.ahead - Double(Self.hours) * 3600))
        from = min(max(next, lowest), highest)
        await load(api: api, now: now)
    }

    func jumpToNow(api: APIClient, now: Date = Date()) async {
        from = nil
        await load(api: api, now: now)
    }

    func load(api: APIClient, now: Date = Date(), quiet: Bool = false) async {
        loading = true
        defer { loading = false }
        do {
            let arranged = Self.arranged(try await api.channelEPG(from: start(now: now), hours: Self.hours))
            // the poll mostly brings the same window: the grid is not rebuilt for it
            if window != arranged.window { window = arranged.window }
            if medianMinutes != arranged.medianMinutes { medianMinutes = arranged.medianMinutes }
            if error != nil { error = nil }
        } catch is CancellationError {
        } catch {
            if quiet && window != nil { return }
            self.error = (error as? APIError)?.message ?? L10n.tvLoadFailed
        }
    }

    /// A window as the grid lays it out: the rows in the server's order
    /// (favourites first when the profile wants them so) and the median
    /// length of its programmes.
    nonisolated static func arranged(_ w: ChannelEPGWindow) -> (window: ChannelEPGWindow, medianMinutes: Double?) {
        let out = w
        let lengths = w.channels.flatMap(\.programs).map { $0.end.timeIntervalSince($0.start) / 60 }.filter { $0 > 0 }.sorted()
        return (out, lengths.isEmpty ? nil : lengths[lengths.count / 2])
    }

    /// The window's rows under the filter, each with the list's logo where the guide sent none. Kept until the
    /// window, the filter or the list changes: the grid asks again for every row the scroll passes.
    func rows(filter: ChannelFilter, exclusive: Set<String>, channels: [Channel]) -> [ChannelEPG] {
        guard let window else { return [] }
        let key = RowsKey(revision: revision, filter: filter, exclusive: exclusive, channels: channels)
        if let kept = keptRows, kept.key == key { return kept.rows }
        let rows = window.withLogos(from: channels).channels.filter { filter.admits($0.channel, exclusive: exclusive) }
        keptRows = (key, rows)
        rowBuilds += 1
        return rows
    }

    private struct RowsKey: Equatable {
        var revision: Int
        var filter: ChannelFilter
        var exclusive: Set<String>
        var channels: [Channel]
    }

    @ObservationIgnored private var revision = 0
    @ObservationIgnored private var keptRows: (key: RowsKey, rows: [ChannelEPG])?
    /// How many times the rows were worked out (tests).
    @ObservationIgnored private(set) var rowBuilds = 0

    func setFavorite(_ id: Int64, _ on: Bool) {
        guard var w = window, let i = w.channels.firstIndex(where: { $0.id == id }) else { return }
        w.channels[i].favorite = on
        w.channels = Channels.reordered(w.channels, moving: id, favoritesFirst: favoritesFirst,
                                        id: \.id, number: \.number, favorite: \.favorite)
        window = w
    }
}
