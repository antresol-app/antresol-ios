import Foundation
import VaultCore

/// What a way is run for: the title as the addon names it (TMDB id, an
/// episode when there is one), and the words the player shows.
struct WaySubject: Equatable, Sendable {
    var target: WayTarget
    var title: String
    var inLibrary: Bool
    /// The title's poster (an `/api/images/` address), for «Продолжить на TV»; nil: none.
    var poster: String? = nil

    /// The same title, one episode of it.
    func episode(season: Int, number: Int) -> WaySubject {
        var s = self
        s.target = WayTarget(kind: target.kind, tmdbId: target.tmdbId, season: season, episode: number)
        return s
    }

    /// «С1, Э2» under the title in the player, for one episode.
    var playerSubtitle: String? {
        guard let season = target.season, let episode = target.episode else { return nil }
        return L10n.episodeCode(season: season, episode: episode)
    }
}

/// A run of a way under way: which way, for which title or episode. Only the
/// button of that way on that title shows a spinner; one run at a time, so the
/// others wait.
struct WayRun: Equatable, Sendable {
    /// `WayEntry.id`.
    var way: String
    var target: WayTarget
}

/// A way run from the step sheet.
struct ChooserRun: Equatable, Sendable {
    let id = UUID()
    /// `WayEntry.id`.
    var way: String
    var target: WayTarget
}

/// What a run of a way came to, for the screen that asked.
enum WayOutcome: Equatable, Sendable {
    /// A player opened.
    case played
    /// The addon did what was asked, and says so.
    case done(String)
    /// The addon wants the user to choose: the step sheet opens.
    case pick
    /// It did not work: the words to show. `appWide`: the whole app answers this one (the session is gone, the profile
    /// is blocked from here, the server is out of reach), so a screen does not carry on to anywhere else.
    case failed(String, appWide: Bool = false)
}

/// A short message over the page (a toast).
struct WayNotice: Identifiable, Equatable {
    let id = UUID()
    var text: String
    var isError: Bool
}

/// Where a way's button stands: a transfer under way, and what it says.
struct WayProgressLook: Equatable {
    /// 0…1, nil when unknown.
    var fraction: Double?
    var text: String?
    var cancellable: Bool

    init?(_ state: WayState?) {
        guard let state, state.active else { return nil }
        fraction = state.fraction
        text = state.text
        cancellable = state.cancel
    }
}

/// The SF Symbol of a way's icon (the server names `play`, `download`, `globe`, `list`).
enum WayIcon {
    static func systemImage(_ icon: AddonWay.Icon, role: AddonWay.Role) -> String {
        switch icon {
        case .play: role == .keep ? "arrow.down.circle" : "play.fill"
        case .download: "arrow.down.circle"
        case .globe: "globe"
        case .list: "list.bullet"
        }
    }
}

extension WayTitle {
    /// The title as a card of a shelf. A title the library has carries its
    /// item's id; any other a negative one (`-tmdbId`), which keeps cards of
    /// a shelf apart and `inLibrary` false (the card is drawn as «not on the server»).
    var card: Card {
        Card(id: libraryItemId ?? -tmdbId, kind: kind, title: title, year: year, poster: poster ?? "", onServer: inLibrary)
    }
}

extension Route {
    /// Where a card made by `WayTitle.card` leads: the library's page, or the title's.
    static func of(wayCard card: Card) -> Route {
        card.id > 0 ? .item(card.id) : .title(kind: card.kind, tmdbId: -card.id)
    }
}
