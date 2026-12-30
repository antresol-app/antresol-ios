import Foundation

// «Семья» watching on its own profile writes into its members' progress. A member then has two places in a title: the
// Family's (where the progress is now, `viaFamily` names whose watching it is) and its own mark from before («Вернуться к
// своей отметке»: `POST /api/progress/{id}/own` puts the own one back). An addon that keeps its own history keeps its own
// mark too (`x/app/own`). The words are the app's; the core says what a place is made of and what plays after going back.

/// A member's own mark in a library item, as `GET /api/progress/{id}` sends it: a movie's, or the episode (with its
/// numbers) a series or season was left at.
public struct OwnMark: Codable, Hashable, Sendable {
    public var itemId: Int64
    public var season: Int?
    public var episode: Int?
    public var positionMs: Int64
    public var played: Bool

    public init(itemId: Int64, season: Int? = nil, episode: Int? = nil, positionMs: Int64 = 0, played: Bool = false) {
        self.itemId = itemId
        self.season = season
        self.episode = episode
        self.positionMs = positionMs
        self.played = played
    }

    private enum CodingKeys: String, CodingKey { case itemId, season, episode, positionMs, played }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        itemId = try c.decode(Int64.self, forKey: .itemId)
        season = try? c.decodeIfPresent(Int.self, forKey: .season)
        episode = try? c.decodeIfPresent(Int.self, forKey: .episode)
        positionMs = (try? c.decodeIfPresent(Int64.self, forKey: .positionMs)) ?? 0
        played = (try? c.decodeIfPresent(Bool.self, forKey: .played)) ?? false
    }

    public var place: OwnPlace {
        OwnPlace(season: episode == nil ? nil : season ?? 0, episode: episode, positionMs: positionMs, played: played)
    }
}

/// The Family whose watching a place comes from (`viaFamily`).
public struct FamilyRef: Codable, Hashable, Sendable {
    public var id: Int64
    public var name: String

    public init(id: Int64 = 0, name: String) {
        self.id = id
        self.name = name
    }

    private enum CodingKeys: String, CodingKey { case id, name }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(Int64.self, forKey: .id)) ?? 0
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
    }
}

/// A place in an addon's title (`x/app/own`): the episode (0, 0 for a movie) and the position in it.
public struct AddonPlace: Decodable, Hashable, Sendable {
    public var season: Int
    public var episode: Int
    public var positionMs: Int64

    private enum CodingKeys: String, CodingKey { case season, episode, positionMs }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        season = (try? c.decodeIfPresent(Int.self, forKey: .season)) ?? 0
        episode = (try? c.decodeIfPresent(Int.self, forKey: .episode)) ?? 0
        positionMs = (try? c.decodeIfPresent(Int64.self, forKey: .positionMs)) ?? 0
    }

    public var place: OwnPlace {
        OwnPlace(season: episode > 0 ? season : nil, episode: episode > 0 ? episode : nil, positionMs: positionMs, played: false)
    }
}

/// `GET x/app/own`: the profile's own mark in an addon's title (nil: none, or nothing a Family changed), its place now
/// and the name of the Family whose watching wrote it. A nil `viaFamily` does not make the place the profile's own (the
/// name may be unknown): a mark is offered by `own`.
public struct AddonOwnAnswer: Decodable, Hashable, Sendable {
    public var own: AddonPlace?
    public var viaFamily: String?
    public var current: AddonPlace?

    private enum CodingKeys: String, CodingKey { case own, viaFamily, current }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        own = try? c.decodeIfPresent(AddonPlace.self, forKey: .own)
        viaFamily = try? c.decodeIfPresent(String.self, forKey: .viaFamily)
        current = try? c.decodeIfPresent(AddonPlace.self, forKey: .current)
    }
}

/// Where an own mark is: the episode (nil for a movie), the position, or «просмотрено».
public struct OwnPlace: Equatable, Sendable {
    public var season: Int?
    public var episode: Int?
    public var positionMs: Int64
    public var played: Bool

    public init(season: Int?, episode: Int?, positionMs: Int64, played: Bool) {
        self.season = season
        self.episode = episode
        self.positionMs = positionMs
        self.played = played
    }
}

/// «Вернуться к своей отметке»: the marks to put back and what plays after.
public struct OwnMarkReturn: Equatable, Sendable {
    /// The library item whose rows go back (`POST /api/progress/{id}/own`; a series': in the whole series), with its
    /// mark. Nil: the addon's mark only.
    public var libraryItemId: Int64?
    public var library: OwnMark?
    /// The series a library mark is in: a finished own episode plays the series on from there.
    public var seriesId: Int64?
    /// The addons asked to put their own history back too (a library title the addons also play). Their refusals (no
    /// mark there: 409) change nothing.
    public var addons: [String]
    /// The addon whose mark is the one offered (a title off the library), and its mark.
    public var addon: String?
    public var addonMark: AddonPlace?
    /// What the addons' calls name the title by.
    public var target: WayTarget?
    /// The Family whose place the profile is at now («Продолжить с 12:00 · Семья»), when it is known.
    public var family: String?

    public init(libraryItemId: Int64? = nil, library: OwnMark? = nil, seriesId: Int64? = nil, addons: [String] = [],
                addon: String? = nil, addonMark: AddonPlace? = nil, target: WayTarget? = nil, family: String? = nil) {
        self.libraryItemId = libraryItemId
        self.library = library
        self.seriesId = seriesId
        self.addons = addons
        self.addon = addon
        self.addonMark = addonMark
        self.target = target
        self.family = family
    }

    /// The library's mark of `itemId` (the movie, the episode, or the series of `seriesId`), from its
    /// `GET /api/progress`; nil when there is none to go back to. Kids have marks like any member.
    public static func library(_ progress: ServerProgress?, itemId: Int64, seriesId: Int64? = nil) -> OwnMarkReturn? {
        guard let progress, let own = progress.own else { return nil }
        let family = progress.viaFamily?.name
        return OwnMarkReturn(libraryItemId: itemId, library: own, seriesId: seriesId, family: family?.isEmpty == false ? family : nil)
    }

    /// An addon's mark of `target` (`x/app/own`); nil when there is none.
    public static func addon(_ answer: AddonOwnAnswer?, addon: String, target: WayTarget) -> OwnMarkReturn? {
        guard let own = answer?.own else { return nil }
        let family = answer?.viaFamily
        return OwnMarkReturn(addon: addon, addonMark: own, target: target, family: family?.isEmpty == false ? family : nil)
    }

    /// The place the button names: the library's mark, else the addon's.
    public var place: OwnPlace {
        library?.place ?? addonMark?.place ?? OwnPlace(season: nil, episode: nil, positionMs: 0, played: false)
    }

    /// What plays once the marks are back; nil without a mark.
    public var start: OwnMarkStart? {
        if let library {
            if !library.played { return .item(id: library.itemId, positionSec: Double(library.positionMs) / 1000) }
            if let seriesId { return .series(id: seriesId) }
            return .item(id: library.itemId, positionSec: 0)
        }
        if let addon { return .way(addon: addon) }
        return nil
    }
}

/// What plays after going back to the own mark.
public enum OwnMarkStart: Equatable, Sendable {
    /// The library item of the mark, from its place (a finished movie: from the start).
    case item(id: Int64, positionSec: Double)
    /// The series, from where it resumes now (the own episode was finished: the next one).
    case series(id: Int64)
    /// The addon's way, run at once (`quick` goes on from the own place).
    case way(addon: String)
}

/// Why a return to the own mark cannot start: the `OwnMarkReturn` holds no mark.
public enum OwnMarkError: Error, Equatable, Sendable {
    case noMark
}
