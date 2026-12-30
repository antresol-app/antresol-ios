import Foundation

// A card of Главная that is a title off the library (an addon's «Продолжить»,
// the Family's online places) has no item page. A tap on it in «Продолжить»
// plays the title where its addon is, with the way «Смотреть» runs: the addon
// goes on from its own record (`quick`), after taking a member's place first
// when the card is a member's.

/// What a tap on an online card does.
public struct OnlineStart: Equatable, Sendable {
    /// The addon that sent the card: the one that plays it on.
    public var addonId: String
    /// What the way is called for: the title (not an episode), off the library.
    public var target: WayTarget
    /// The Family member whose place the card shows: their place becomes this
    /// profile's own first. Nil: the profile's own record is the place.
    public var adoptFrom: Int64?

    public init(addonId: String, target: WayTarget, adoptFrom: Int64? = nil) {
        self.addonId = addonId
        self.target = target
        self.adoptFrom = adoptFrom
    }
}

extension Card {
    /// What a tap on this card starts by itself, or nil when it opens its page
    /// instead (a library card, a followed title no addon sent).
    public var onlineStart: OnlineStart? {
        guard isOnline, !addonId.isEmpty else { return nil }
        // a member who has not started the title (position 0) has no place to take
        let from = viewer.flatMap { $0.userId > 0 && $0.positionMs > 0 ? $0.userId : nil }
        return OnlineStart(addonId: addonId, target: WayTarget(kind: titleKind, tmdbId: tmdbId), adoptFrom: from)
    }
}
