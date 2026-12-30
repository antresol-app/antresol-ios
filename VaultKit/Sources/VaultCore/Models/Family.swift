import Foundation

// «Семья»: where the other profiles are in an item. The server lists them
// for a page (`GET /api/items/{id}/family`) and copies one profile's place
// into the caller's own progress on request (`POST /api/progress/{id}/adopt`):
// the caller's progress is written, the other profile's never. A kid is
// shown nobody, and a profile that hides its progress is not listed.

/// One other profile's place in an item. `itemId` is where the position is:
/// the movie, book or audiobook itself, the episode of a series, the volume
/// of a comic. For a series or a comic `done` / `total` count its finished
/// episodes or volumes, `next` says `itemId` is the one after the last
/// finished (not started: no position) and `finished` that everything is done.
public struct FamilyMember: Decodable, Sendable, Hashable, Identifiable {
    public var userId: Int64
    public var name: String
    /// A device's managed account names its person («Гостиная · Папа»).
    public var ownerName: String?
    public var avatar: String
    public var photo: String?
    public var isKid: Bool
    public var itemId: Int64
    public var positionMs: Int64
    public var durationMs: Int64
    /// 0…1 of `itemId`.
    public var fraction: Double
    public var finished: Bool
    /// A book's or comic's place: an EPUB CFI or `page:N`.
    public var locator: String?
    public var updatedAt: Date?
    public var season: Int?
    public var episode: Int?
    public var volume: Double?
    /// The episode's or volume's own title.
    public var title: String?
    /// A `page:N` place: N, and the page count when known.
    public var page: Int?
    public var pages: Int?
    public var next: Bool
    public var done: Int
    public var total: Int
    /// A place in a title off the library (`itemId` 0): the addon that has it,
    /// the one that plays it on from there; "" for a library place.
    public var addonId: String

    public var id: Int64 { userId }

    public init(userId: Int64, name: String, ownerName: String? = nil, avatar: String = "grad-1", photo: String? = nil, isKid: Bool = false,
                itemId: Int64, positionMs: Int64 = 0, durationMs: Int64 = 0, fraction: Double = 0, finished: Bool = false,
                locator: String? = nil, updatedAt: Date? = nil, season: Int? = nil, episode: Int? = nil, volume: Double? = nil,
                title: String? = nil, page: Int? = nil, pages: Int? = nil, next: Bool = false, done: Int = 0, total: Int = 0,
                addonId: String = "") {
        self.userId = userId
        self.name = name
        self.ownerName = ownerName
        self.avatar = avatar
        self.photo = photo
        self.isKid = isKid
        self.itemId = itemId
        self.positionMs = positionMs
        self.durationMs = durationMs
        self.fraction = fraction
        self.finished = finished
        self.locator = locator
        self.updatedAt = updatedAt
        self.season = season
        self.episode = episode
        self.volume = volume
        self.title = title
        self.page = page
        self.pages = pages
        self.next = next
        self.done = done
        self.total = total
        self.addonId = addonId
    }

    private enum CodingKeys: String, CodingKey {
        case userId, name, ownerName, avatar, photo, isKid, itemId, positionMs, durationMs, fraction, finished, locator, updatedAt
        case season, episode, volume, title, page, pages, next, done, total, addonId
    }

    /// Everything but the profile and the item may be missing or odd (a
    /// newer or older server): an entry without those two is dropped by the
    /// list, the rest reads as «not started».
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        userId = try c.decode(Int64.self, forKey: .userId)
        itemId = try c.decode(Int64.self, forKey: .itemId)
        name = (try? c.text(.name)) ?? ""
        ownerName = try? c.text(.ownerName)
        avatar = (try? c.text(.avatar)) ?? "grad-8"
        photo = try? c.text(.photo)
        isKid = (try? c.decodeIfPresent(Bool.self, forKey: .isKid)) ?? false
        positionMs = (try? c.decodeIfPresent(Int64.self, forKey: .positionMs)) ?? 0
        durationMs = (try? c.decodeIfPresent(Int64.self, forKey: .durationMs)) ?? 0
        fraction = (try? c.decodeIfPresent(Double.self, forKey: .fraction)) ?? 0
        finished = (try? c.decodeIfPresent(Bool.self, forKey: .finished)) ?? false
        locator = try? c.text(.locator)
        updatedAt = try? c.decodeIfPresent(Date.self, forKey: .updatedAt)
        season = try? c.decodeIfPresent(Int.self, forKey: .season)
        episode = try? c.decodeIfPresent(Int.self, forKey: .episode)
        volume = try? c.decodeIfPresent(Double.self, forKey: .volume)
        title = try? c.text(.title)
        page = (try? c.decodeIfPresent(Int.self, forKey: .page)).flatMap { $0 > 0 ? $0 : nil }
        pages = (try? c.decodeIfPresent(Int.self, forKey: .pages)).flatMap { $0 > 0 ? $0 : nil }
        next = (try? c.decodeIfPresent(Bool.self, forKey: .next)) ?? false
        done = (try? c.decodeIfPresent(Int.self, forKey: .done)) ?? 0
        total = (try? c.decodeIfPresent(Int.self, forKey: .total)) ?? 0
        addonId = (try? c.text(.addonId)) ?? ""
    }

    /// The ring round the avatar: the share of a series or comic done, else of the item.
    public var ring: Double {
        if finished { return 1 }
        if total > 0 { return min(1, Double(done) / Double(total)) }
        return min(1, max(0, fraction))
    }

    /// Whether continuing from this place first takes it as the caller's own:
    /// not a finished one and not a next episode or volume (that one just
    /// starts), and with a position to take.
    public var adopts: Bool {
        !finished && !next && (positionMs > 0 || !(locator ?? "").isEmpty)
    }

    /// Whether the page of a title off the library can continue from this
    /// place (the web's `continuableHere`): started, not finished, not just
    /// the next episode, and an addon that has it.
    public var continuesTitle: Bool {
        !finished && !next && positionMs > 0 && !addonId.isEmpty
    }

    /// A place in `item` itself to look at: started there and not finished
    /// (a profile that finished is «at the end», nothing to jump to).
    public func hasPlace(in item: Int64) -> Bool {
        itemId == item && !finished && (positionMs > 0 || fraction > 0 || page != nil)
    }
}

/// While a jump to another profile's place is only looked at, the player's
/// saved position stays where this profile was: `pos` (seconds) is saved
/// until playback has gone on from the jump target `from` for `playSec`
/// seconds, or the viewer went somewhere else (web familyMarks.ts).
public struct FamilyHold: Sendable, Equatable {
    /// How long the jump target must play before it is this profile's position.
    public static let playSec: Double = 5

    /// This profile's position before the jump.
    public var pos: Double
    /// The jump target.
    public var from: Double

    public init(pos: Double, from: Double) {
        self.pos = pos
        self.from = from
    }

    /// The position to save at `now`, and whether the hold is over (played
    /// on from the target, or left it).
    public func position(at now: Double) -> (pos: Double, release: Bool) {
        if now >= from - 1 && now < from + Self.playSec { return (pos, false) }
        return (now, true)
    }
}
