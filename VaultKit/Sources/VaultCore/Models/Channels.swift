import Foundation
import Synchronization

// «ТВ»: live channels made of the library (internal/api/channels_handlers.go).
// The app watches them, keeps the profile's favourites and its last channel;
// the editor's fields (`rules`, `canManage`, `canCreate`) are not decoded.

/// A voice or a subtitle language the live stream carries for a programme:
/// the HLS rendition whose `NAME` is `name`, shown as `label`
/// («Русский — LostFilm»). Round 5: any number of them (up to 8 audio, 6
/// subtitles) with arbitrary names; `name` is unique within its kind and
/// is what the player selects and remembers.
public struct ChannelTrack: Codable, Sendable, Hashable, Identifiable {
    /// The server's key or position for the rendition (informational; older
    /// servers sent `ru`, `ru2`, `en`, `orig`). Never relied on.
    public var slot: String
    /// The `NAME` of the master playlist's `EXT-X-MEDIA`.
    public var name: String
    public var label: String
    public var lang: String
    /// A cleaned voice-over: the `name` of the voice-over it is the cleaned
    /// version of (nil: none, or that one is not in the programme).
    public var cleanedOf: String?

    public var id: String { name }

    public init(slot: String? = nil, name: String, label: String, lang: String, cleanedOf: String? = nil) {
        self.slot = slot ?? name
        self.name = name
        self.label = label
        self.lang = lang
        self.cleanedOf = cleanedOf
    }

    enum CodingKeys: String, CodingKey { case slot, name, label, lang, cleanedOf }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let slot = try c.text(.slot)
        name = try c.text(.name) ?? slot ?? ""
        self.slot = slot ?? name
        label = try c.text(.label) ?? name
        lang = try c.decodeIfPresent(String.self, forKey: .lang) ?? ""
        cleanedOf = try c.decodeIfPresent(String.self, forKey: .cleanedOf).flatMap { $0.isEmpty ? nil : $0 }
    }
}

/// What a channel shows from `start` to `end`.
public struct ChannelProgram: Decodable, Sendable, Hashable, Identifiable {
    /// "<channel>-<seq>"; an older server sent none (then the channel and the start).
    public var id: String
    public var itemId: Int64
    /// "movie" | "episode" | "external" (an external channel's guide: no item page).
    public var kind: String?
    public var title: String
    /// «S1 E5 · Серия 5» for an episode.
    public var subtitle: String?
    public var overview: String?
    public var year: Int?
    /// The age rating («12+»).
    public var rating: String?
    public var genres: [String]
    public var start: Date
    public var end: Date
    /// Image references (`/api/images/…`), nil when the item has none.
    public var poster: String?
    public var backdrop: String?
    /// From an online source, not the library.
    public var external: Bool
    /// The voices the stream carries for this programme; nil: unknown (an
    /// older server, a programme further on), empty: none.
    public var audio: [ChannelTrack]?
    /// The subtitle languages; nil unknown, empty none.
    public var subtitles: [ChannelTrack]?

    public init(id: String? = nil, itemId: Int64, kind: String? = nil, title: String, subtitle: String? = nil,
                overview: String? = nil, year: Int? = nil, rating: String? = nil, genres: [String] = [],
                start: Date, end: Date, poster: String? = nil, backdrop: String? = nil, external: Bool = false,
                audio: [ChannelTrack]? = nil, subtitles: [ChannelTrack]? = nil) {
        self.id = id ?? "\(itemId)-\(Int(start.timeIntervalSince1970))"
        self.itemId = itemId
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.overview = overview
        self.year = year
        self.rating = rating
        self.genres = genres
        self.start = start
        self.end = end
        self.poster = poster
        self.backdrop = backdrop
        self.external = external
        self.audio = audio
        self.subtitles = subtitles
    }

    enum CodingKeys: String, CodingKey {
        case id, itemId, kind, title, subtitle, overview, year, rating, genres, start, end, poster, backdrop, external, audio, subtitles
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        itemId = try c.decode(Int64.self, forKey: .itemId)
        title = try c.decode(String.self, forKey: .title)
        start = try c.decode(Date.self, forKey: .start)
        end = try c.decode(Date.self, forKey: .end)
        id = try c.text(.id) ?? "\(itemId)-\(Int(start.timeIntervalSince1970))"
        kind = try c.text(.kind)
        subtitle = try c.text(.subtitle)
        overview = try c.text(.overview)
        year = try c.decodeIfPresent(Int.self, forKey: .year)
        rating = try c.text(.rating)
        genres = try c.list(.genres)
        poster = try c.text(.poster)
        backdrop = try c.text(.backdrop)
        external = try c.decodeIfPresent(Bool.self, forKey: .external) ?? false
        audio = try c.decodeIfPresent([ChannelTrack].self, forKey: .audio)
        subtitles = try c.decodeIfPresent([ChannelTrack].self, forKey: .subtitles)
    }

    /// How far the programme is at `now`, 0…1 (0 for an empty slot).
    public func progress(at now: Date) -> Double {
        let length = end.timeIntervalSince(start)
        guard length > 0 else { return 0 }
        return min(1, max(0, now.timeIntervalSince(start) / length))
    }

    /// On air at `now`.
    public func isOn(at now: Date) -> Bool { start <= now && now < end }

    /// The title and, for an episode, its subtitle: «Сериал · S1 E5 · Серия 5».
    public var fullTitle: String {
        [title, subtitle].compactMap { $0 }.joined(separator: " · ")
    }

    /// The still of a 16:9 picture: the backdrop, else the poster.
    public var art: String? { backdrop ?? poster }
}

/// A channel of the «ТВ» tab: one number of the one list.
public struct Channel: Decodable, Sendable, Hashable, Identifiable {
    public var id: Int64
    /// The channel's number: the order of the list and of channel up/down.
    public var number: Int
    /// In the viewer's language (the server renders generated names).
    public var name: String
    /// The channel's own category text (a playlist's group-title, an own
    /// channel's theme). The filter uses `categories`; this is its fallback on
    /// an older server.
    public var category: String
    /// In this profile's «Избранное».
    public var favorite: Bool
    public var now: ChannelProgram?
    public var next: ChannelProgram?
    /// The uploaded logo (`/api/channels/{id}/logo.png?v=…`), nil when the
    /// channel has none: then it is its number and name alone.
    public var logoUrl: String?
    /// An external channel's guide icon when `logoUrl` is another one (its
    /// tvg-logo): shown when that one is missing or does not load.
    public var logoAlt: String?
    /// The logo was found by the server itself (not uploaded).
    public var logoAuto: Bool
    /// A channel of an admin's external source (M3U / Xtream): the app
    /// plays `stream` itself; its programmes have no item page.
    public var external: Bool
    /// How to play an external channel (nil for the server's own channels).
    public var stream: ChannelStream?
    /// The ids of its categories (`ChannelCategory.id`): the AI topics, the
    /// source and the playlist groups, or its own category as `group:<name>`.
    /// nil from a server that does not send them (the server also leaves it
    /// out for a channel in none): see `Channels.categories(of:)`.
    public var categories: [String]?

    public init(id: Int64, number: Int, name: String, category: String, favorite: Bool = false,
                now: ChannelProgram? = nil, next: ChannelProgram? = nil, logoUrl: String? = nil,
                external: Bool = false, stream: ChannelStream? = nil, categories: [String]? = nil,
                logoAlt: String? = nil, logoAuto: Bool = false) {
        self.categories = categories
        self.logoAlt = logoAlt
        self.logoAuto = logoAuto
        self.id = id
        self.number = number
        self.name = name
        self.category = category
        self.favorite = favorite
        self.now = now
        self.next = next
        self.logoUrl = logoUrl
        self.external = external || stream != nil
        self.stream = stream
    }

    enum CodingKeys: String, CodingKey {
        case id, number, name, category, favorite, now, next, logoUrl, logoAlt, logoAuto, external, stream, categories
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int64.self, forKey: .id)
        number = try c.decode(Int.self, forKey: .number)
        name = try c.decode(String.self, forKey: .name)
        category = try c.decodeIfPresent(String.self, forKey: .category) ?? ""
        favorite = try c.decodeIfPresent(Bool.self, forKey: .favorite) ?? false
        now = try c.decodeIfPresent(ChannelProgram.self, forKey: .now)
        next = try c.decodeIfPresent(ChannelProgram.self, forKey: .next)
        logoUrl = try c.text(.logoUrl)
        logoAlt = try c.text(.logoAlt)
        logoAuto = try c.decodeIfPresent(Bool.self, forKey: .logoAuto) ?? false
        stream = try c.decodeIfPresent(ChannelStream.self, forKey: .stream)
        external = (try c.decodeIfPresent(Bool.self, forKey: .external) ?? false) || stream != nil
        categories = try c.decodeIfPresent([String].self, forKey: .categories)
    }

    /// What is on at `now` and what comes after it, from the list's now /
    /// next: a list read a while ago moves `next` up once `now` is over.
    public func onAir(at date: Date) -> (now: ChannelProgram?, next: ChannelProgram?) {
        if let n = now, n.end > date { return (n, next) }
        if let n = next, n.end > date { return (n, nil) }
        return (nil, nil)
    }
}

/// `GET /api/channels`.
public struct ChannelList: Decodable, Sendable, Equatable {
    public var channels: [Channel]
    /// The channel this profile tuned in last (`PUT /api/channels/last`).
    public var lastChannel: Int64?
    /// The viewer's categories in the filter's order (AI topics, sources,
    /// groups); nil from a server that has none (the filter then groups by
    /// the channels' own `category`).
    public var categories: [ChannelCategory]?
    /// The profile wants its favourites first (`/api/channels/prefs`): the
    /// server already sent them so, each part by number. nil from an older
    /// server (its list is by number).
    public var favoritesFirst: Bool?

    enum CodingKeys: String, CodingKey { case channels, lastChannel, categories, favoritesFirst }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        channels = try c.list(.channels)
        lastChannel = try c.decodeIfPresent(Int64.self, forKey: .lastChannel)
        categories = try c.decodeIfPresent([ChannelCategory].self, forKey: .categories)
        favoritesFirst = try c.decodeIfPresent(Bool.self, forKey: .favoritesFirst)
    }
}

/// `GET|PUT /api/channels/prefs`: the profile's own choices for its channel
/// list. «Избранные каналы первыми» is on by default.
public struct ChannelPrefs: Codable, Sendable, Equatable {
    public var favoritesFirst: Bool

    public init(favoritesFirst: Bool = true) { self.favoritesFirst = favoritesFirst }

    enum CodingKeys: String, CodingKey { case favoritesFirst }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        favoritesFirst = try c.decodeIfPresent(Bool.self, forKey: .favoritesFirst) ?? true
    }
}

/// One category of the viewer's list (`categories` of `GET /api/channels`):
/// `id` is `ai:<code>` (a topic the server's AI helper made), `source:<id>`
/// (an external source, when there are two or more) or `group:<name>` (a
/// playlist's group-title, an own channel's category); `name` is in the
/// viewer's language. The server sends them in the filter's order: topics,
/// sources, groups. `count` is the server's; the app counts what it shows.
public struct ChannelCategory: Decodable, Sendable, Hashable {
    /// A playlist's group-title or an own channel's category (the others, `ai` and `source`, are the server's).
    public static let kindGroup = "group"

    public var id: String
    public var name: String
    public var kind: String
    public var count: Int
    /// Its channels show only under it, never in «Все», «Избранное» or
    /// another category (the adult one); it goes last.
    public var exclusive: Bool

    public init(id: String, name: String, kind: String = ChannelCategory.kindGroup, count: Int = 0, exclusive: Bool = false) {
        self.id = id
        self.name = name
        self.kind = kind
        self.count = count
        self.exclusive = exclusive
    }

    enum CodingKeys: String, CodingKey { case id, name, kind, count, exclusive }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        kind = try c.decodeIfPresent(String.self, forKey: .kind) ?? ChannelCategory.kindGroup
        count = try c.decodeIfPresent(Int.self, forKey: .count) ?? 0
        exclusive = try c.decodeIfPresent(Bool.self, forKey: .exclusive) ?? false
    }
}

/// `GET /api/channels/{id}/guide`: the channel and its programmes from the one on air.
public struct ChannelGuide: Decodable, Sendable, Equatable {
    public var channel: Channel
    public var programs: [ChannelProgram]

    public init(channel: Channel, programs: [ChannelProgram]) {
        self.channel = channel
        self.programs = programs
    }

    enum CodingKeys: String, CodingKey { case channel, programs }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        channel = try c.decode(Channel.self, forKey: .channel)
        programs = try c.list(.programs)
    }

    /// The programme on air at `now` and the one after it. A guide fetched
    /// a while ago still answers: its first programme that has not ended.
    public func onAir(at now: Date) -> (now: ChannelProgram?, next: ChannelProgram?) {
        guard let i = programs.firstIndex(where: { $0.end > now }) else { return (nil, nil) }
        return (programs[i], programs.indices.contains(i + 1) ? programs[i + 1] : nil)
    }
}

/// A row of the programme guide: a channel and its programmes in the window.
public struct ChannelEPG: Decodable, Sendable, Hashable, Identifiable {
    public var id: Int64
    public var number: Int
    public var name: String
    public var category: String
    public var favorite: Bool
    public var programs: [ChannelProgram]
    /// The uploaded logo when the server sends it with the row (the guide
    /// also takes it from the channel list, `withLogos`).
    public var logoUrl: String?
    /// As `Channel.logoAlt`.
    public var logoAlt: String?
    /// An external channel's row (its stream comes with the channel list).
    public var external: Bool
    /// As `Channel.categories`.
    public var categories: [String]?

    public init(id: Int64, number: Int, name: String, category: String = "", favorite: Bool = false, programs: [ChannelProgram] = [],
                logoUrl: String? = nil, external: Bool = false, categories: [String]? = nil, logoAlt: String? = nil) {
        self.categories = categories
        self.logoAlt = logoAlt
        self.external = external
        self.id = id
        self.number = number
        self.name = name
        self.category = category
        self.favorite = favorite
        self.programs = programs
        self.logoUrl = logoUrl
    }

    enum CodingKeys: String, CodingKey { case id, number, name, category, favorite, programs, logoUrl, logoAlt, external, categories }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int64.self, forKey: .id)
        number = try c.decode(Int.self, forKey: .number)
        name = try c.decode(String.self, forKey: .name)
        category = try c.decodeIfPresent(String.self, forKey: .category) ?? ""
        favorite = try c.decodeIfPresent(Bool.self, forKey: .favorite) ?? false
        programs = try c.list(.programs)
        logoUrl = try c.text(.logoUrl)
        logoAlt = try c.text(.logoAlt)
        external = try c.decodeIfPresent(Bool.self, forKey: .external) ?? false
        categories = try c.decodeIfPresent([String].self, forKey: .categories)
    }

    /// The channel of the list this row is (for the player and the filters).
    public var channel: Channel {
        let now = Date()
        let i = programs.firstIndex { $0.end > now }
        return Channel(id: id, number: number, name: name, category: category, favorite: favorite,
                       now: i.map { programs[$0] }, next: i.flatMap { programs.indices.contains($0 + 1) ? programs[$0 + 1] : nil },
                       logoUrl: logoUrl, external: external, categories: categories, logoAlt: logoAlt)
    }
}

/// `GET /api/channels/epg?from=&hours=`: every channel's programmes in `[from, to)`.
public struct ChannelEPGWindow: Decodable, Sendable, Equatable {
    public var from: Date
    public var to: Date
    public var channels: [ChannelEPG]

    /// The rows with the channel list's logos where a row came without one.
    public func withLogos(from list: [Channel]) -> ChannelEPGWindow {
        var out = self
        let logos = Dictionary(list.compactMap { c in c.logoUrl.map { (c.id, ($0, c.logoAlt)) } }, uniquingKeysWith: { a, _ in a })
        for i in out.channels.indices where out.channels[i].logoUrl == nil {
            guard let (url, alt) = logos[out.channels[i].id] else { continue }
            out.channels[i].logoUrl = url
            out.channels[i].logoAlt = out.channels[i].logoAlt ?? alt
        }
        return out
    }

    public init(from: Date, to: Date, channels: [ChannelEPG]) {
        self.from = from
        self.to = to
        self.channels = channels
    }
}

/// Which channels of the one list show: all, the favourites, or one
/// category by its id (`ChannelCategory.id`: `ai:news`, `source:3`,
/// `group:<name>`). Channel up / down walks the list the player was opened from.
public enum ChannelFilter: Hashable, Sendable {
    case all
    case favorites
    case category(String)

    /// `exclusive`: the ids of the exclusive categories (`Channels.exclusiveIDs`):
    /// a channel in one shows only under that category.
    public func admits(_ c: Channel, exclusive: Set<String> = []) -> Bool {
        let ids = Channels.categories(of: c)
        if !exclusive.isEmpty, ids.contains(where: exclusive.contains) {
            guard case .category(let id) = self else { return false }
            return exclusive.contains(id) && ids.contains(id)
        }
        switch self {
        case .all: return true
        case .favorites: return c.favorite
        case .category(let id):
            return id == Channels.noCategory ? ids.isEmpty : ids.contains(id)
        }
    }
}

public enum Channels {
    /// The channels by number.
    public static func sorted(_ list: [Channel]) -> [Channel] {
        list.sorted { $0.number != $1.number ? $0.number < $1.number : $0.id < $1.id }
    }

    /// `list` (in the server's order) after the channel `id` was starred or
    /// unstarred: with `favoritesFirst` it moves to its place by number in
    /// its part (the favourites on top, then the rest), as the server would
    /// send it; otherwise nothing moves. The others keep their order.
    public static func reordered<C>(_ list: [C], moving id: Int64, favoritesFirst: Bool,
                                    id key: (C) -> Int64, number: (C) -> Int, favorite: (C) -> Bool) -> [C] {
        guard favoritesFirst, let from = list.firstIndex(where: { key($0) == id }) else { return list }
        var out = list
        let moved = out.remove(at: from)
        let fav = favorite(moved)
        func before(_ c: C) -> Bool { number(c) != number(moved) ? number(c) > number(moved) : key(c) > key(moved) }
        // the favourites' part comes first: a favourite goes before the first
        // later favourite or the first channel that is not one; the rest go
        // after the last favourite, before the first later channel
        let at = out.firstIndex { c in fav ? (!favorite(c) || before(c)) : (!favorite(c) && before(c)) } ?? out.count
        out.insert(moved, at: at)
        return out
    }

    public static func reordered(_ list: [Channel], moving id: Int64, favoritesFirst: Bool) -> [Channel] {
        reordered(list, moving: id, favoritesFirst: favoritesFirst, id: \.id, number: \.number, favorite: \.favorite)
    }

    /// The id of a playlist group or an own channel's category `name`.
    public static func groupID(_ name: String) -> String { "group:" + name }

    /// The category id that means «no category»: the channels in none.
    public static let noCategory = groupID("")

    /// A channel's category ids: the server's `categories`, and for a server
    /// that sends none (older, or the channel is in none) its own `category`
    /// as a group, as the web app does.
    public static func categories(of c: Channel) -> [String] {
        if let ids = c.categories { return ids }
        let own = c.category.trimmingCharacters(in: .whitespaces)
        return own.isEmpty ? [] : [groupID(own)]
    }

    /// The category list of a channel list, with the channels each really
    /// has: the server's list (`server`: names in the viewer's language, the
    /// kinds and the order: AI topics, sources, groups) when it sent one, else
    /// the channels' own categories in the order of their lowest number
    /// (older servers; a trailing «no category» entry when some channels have
    /// none and others are grouped). A category nobody is in is left out.
    public static func categoryList(_ list: [Channel], server: [ChannelCategory]?) -> [ChannelCategory] {
        var counts: [String: Int] = [:]
        var firstSeen: [String] = []
        var ungrouped = 0
        let exclusive = exclusiveIDs(server)
        for c in sorted(list) {
            var ids = categories(of: c)
            // a channel of an exclusive category counts only there
            if ids.contains(where: exclusive.contains) { ids = ids.filter(exclusive.contains) }
            if ids.isEmpty { ungrouped += 1 }
            for id in ids {
                if counts[id] == nil { firstSeen.append(id) }
                counts[id, default: 0] += 1
            }
        }
        if let server {
            // the exclusive ones last, each part in the server's order
            let ordered = server.filter { !$0.exclusive } + server.filter(\.exclusive)
            return ordered.compactMap { cat in
                counts[cat.id].map { ChannelCategory(id: cat.id, name: cat.name, kind: cat.kind, count: $0, exclusive: cat.exclusive) }
            }
        }
        // without the server's list only a group has a name (its own text)
        let groups = firstSeen.filter { $0.hasPrefix("group:") }.map {
            ChannelCategory(id: $0, name: String($0.dropFirst("group:".count)), kind: ChannelCategory.kindGroup, count: counts[$0] ?? 0)
        }
        guard ungrouped > 0, !groups.isEmpty else { return groups }
        return groups + [ChannelCategory(id: noCategory, name: "", kind: ChannelCategory.kindGroup, count: ungrouped)]
    }

    /// What category `id` is called: its name in `categories` (the server's
    /// list), else a group's own name; nil when it has none to show.
    public static func categoryName(_ id: String, in categories: [ChannelCategory]) -> String? {
        if let name = categories.first(where: { $0.id == id })?.name, !name.isEmpty { return name }
        guard id.hasPrefix("group:") else { return nil }
        let own = String(id.dropFirst("group:".count))
        return own.isEmpty ? nil : own
    }

    /// The list `filter` shows, in the list's own (the server's) order:
    /// favourites first when the profile wants them so, each part by number.
    public static func filtered(_ list: [Channel], _ filter: ChannelFilter, exclusive: Set<String> = []) -> [Channel] {
        list.filter { filter.admits($0, exclusive: exclusive) }
    }

    /// The ids of the server's exclusive categories.
    public static func exclusiveIDs(_ categories: [ChannelCategory]?) -> Set<String> {
        Set((categories ?? []).filter(\.exclusive).map(\.id))
    }

    /// A channel's initials for a logo-less row (web channelInitials): the
    /// first letters of its first two words (one word: its first letter),
    /// quality marks («HD», «+2», «1080p») left out.
    public static func initials(_ name: String, locale: Locale = .current) -> String {
        let separators = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "-–—_|/\\:.,·•()[]{}«»\"'#&!?*"))
        let words = name.components(separatedBy: separators).filter { !$0.isEmpty && !isNoise($0) }
        let letters = words.prefix(2).compactMap { w in w.first { $0.isLetter || $0.isNumber } }
        var out = String(letters)
        if out.isEmpty { out = name.trimmingCharacters(in: .whitespaces).first.map(String.init) ?? "?" }
        return out.uppercased(with: locale)
    }

    private static func isNoise(_ w: String) -> Bool {
        let l = w.lowercased()
        if ["hd", "fhd", "uhd", "sd", "hq", "4k", "8k", "orig", "original", "hevc", "50fps", "h264", "h265", "h.264", "h.265"].contains(l) { return true }
        if l.hasPrefix("+"), l.count > 1, l.dropFirst().allSatisfy(\.isNumber) { return true }
        if l.hasSuffix("p"), l.count > 1, l.dropLast().allSatisfy(\.isNumber) { return true }
        return false
    }

    /// The channel `step` places away from `id` (+1: the next, −1: the
    /// previous) in `list` as it is shown (the server's order: by number,
    /// favourites first when the profile wants them so), wrapping round; nil
    /// with fewer than two channels or when `id` is not in the list.
    public static func neighbour(of id: Int64, step: Int, in list: [Channel]) -> Channel? {
        let all = list
        guard all.count > 1, let i = all.firstIndex(where: { $0.id == id }) else { return nil }
        let n = all.count
        return all[((i + step) % n + n) % n]
    }

    /// The server's live stream of a channel (append `mk` for AVPlayer).
    public static func livePath(_ id: Int64) -> String { "/api/channels/live/\(id)/index.m3u8" }

    /// The live master's `q`: none for «Авто» (or anything unknown).
    public static func liveQuery(quality: String) -> [URLQueryItem] {
        ["original", "1080", "720", "480"].contains(quality) ? [URLQueryItem(name: "q", value: quality)] : []
    }
}

/// The voice and the subtitles the live player picks for a programme
/// (round 5 spec «Clients»): the profile's defaults
/// (`GET /api/me/playback-prefs`) unless the viewer chose in the player;
/// the choice is the rendition's `name` (with its language for channels
/// that have no such name) and sticks across programmes and zaps for the
/// session. It is never written to the server.
public struct LiveTrackChoice: Equatable, Sendable {
    /// The viewer's voice: its name and language (nil: the profile's default).
    public var audio: Pick?
    /// The viewer's subtitles: nil the default, `.some(nil)` off, `.some(pick)` that one.
    public var subtitles: Pick??

    public struct Pick: Equatable, Sendable {
        public var name: String
        public var lang: String
        public init(name: String, lang: String) {
            self.name = name
            self.lang = lang
        }
        public init(_ track: ChannelTrack) { self.init(name: track.name, lang: track.lang) }
    }

    public init(audio: Pick? = nil, subtitles: Pick?? = nil) {
        self.audio = audio
        self.subtitles = subtitles
    }

    static func short(_ lang: String) -> String { LiveRenditions.shortLang(lang) }

    /// The device's languages, most wanted first (`Locale.preferredLanguages`,
    /// two-letter). Tests set it; the app reads the system's.
    public static var deviceLanguages: [String] {
        get { deviceLanguageBox.withLock { $0 } }
        set { deviceLanguageBox.withLock { $0 = newValue } }
    }
    private static let deviceLanguageBox = Mutex(Locale.preferredLanguages.map(LiveRenditions.shortLang))

    /// The voice to play: the viewer's pick by name, else the first entry
    /// of the pick's language; else the first entry in the first of the
    /// profile's audio languages present («Мои языки», as for a film —
    /// owner 19.11: a channel follows the profile, not the phone); else in
    /// the device's system language (a profile with no languages); else the
    /// original («Оригинал …»), else the first. nil when the programme lists none.
    public func audio(in tracks: [ChannelTrack], prefs: PlaybackPrefs, device: [String] = LiveTrackChoice.deviceLanguages) -> ChannelTrack? {
        guard !tracks.isEmpty else { return nil }
        if let pick = audio {
            if let t = tracks.first(where: { $0.name == pick.name }) { return t }
            let lang = Self.short(pick.lang)
            if !lang.isEmpty, let t = tracks.first(where: { Self.short($0.lang) == lang }) { return t }
        }
        for lang in prefs.audioLangs.map(Self.short) + device.map(Self.short) where !lang.isEmpty {
            if let t = tracks.first(where: { Self.short($0.lang) == lang }) { return t }
        }
        return tracks.first(where: Self.isOriginal) ?? tracks[0]
    }

    /// The original voice: the server names it «Оригинал (English)».
    static func isOriginal(_ t: ChannelTrack) -> Bool {
        // the server's Russian word for it, escaped (no Russian literals outside L10n)
        let russian = "\u{43E}\u{440}\u{438}\u{433}\u{438}\u{43D}\u{430}\u{43B}"
        let words = [t.name, t.label].map { $0.lowercased() }
        return words.contains { $0.hasPrefix(russian) || $0.hasPrefix("original") }
    }

    /// The subtitles to show (nil: none): the viewer's pick by name, else by
    /// its language; else by the profile's `subMode` — `always` the first of
    /// `subLangs` (else of `audioLangs`) present, `foreign` the same when the
    /// voice is in none of `audioLangs`, `off` none.
    public func subtitles(in tracks: [ChannelTrack], audio: ChannelTrack?, prefs: PlaybackPrefs) -> ChannelTrack? {
        if let choice = subtitles {
            guard let pick = choice else { return nil }
            if let t = tracks.first(where: { $0.name == pick.name }) { return t }
            let lang = Self.short(pick.lang)
            if !lang.isEmpty, let t = tracks.first(where: { Self.short($0.lang) == lang }) { return t }
        }
        let audioLangs = prefs.audioLangs.map(Self.short)
        let wanted = (prefs.subLangs.isEmpty ? prefs.audioLangs : prefs.subLangs).map(Self.short)
        let first = wanted.lazy.compactMap { l in tracks.first { Self.short($0.lang) == l } }.first
        switch prefs.subMode {
        case "always":
            return first
        case "foreign":
            guard let audio else { return nil }
            let lang = Self.short(audio.lang)
            return audioLangs.contains(lang) ? nil : first
        default:
            return nil
        }
    }
}
