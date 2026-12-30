import Foundation
import Observation

/// The way a title plays with when its main button is tapped: the one the
/// profile last picked in the button's menu, remembered on this device per
/// title (a title is its kind and TMDB id; a series' episodes share its
/// series' choice). A title with no pick, or whose picked way is gone from
/// the catalog, plays with the first way to watch (`WayBar.current`).
@MainActor @Observable
final class WayDefaults {
    static let key = "vault.ways.default"
    /// The titles kept: the newest picks.
    static let limit = 200

    /// `kind:tmdbId|wayId`, oldest first.
    private(set) var picks: [String]
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
        picks = defaults.stringArray(forKey: Self.key) ?? []
    }

    private static func title(_ kind: String, _ tmdbId: Int64) -> String { "\(kind):\(tmdbId)" }

    /// The way (`WayEntry.id`) picked for the title, if any.
    func id(kind: String, tmdbId: Int64) -> String? {
        let prefix = Self.title(kind, tmdbId) + "|"
        return picks.last { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) }
    }

    /// Makes `way` the title's default.
    func remember(_ way: String, kind: String, tmdbId: Int64) {
        let prefix = Self.title(kind, tmdbId) + "|"
        picks.removeAll { $0.hasPrefix(prefix) }
        picks.append(prefix + way)
        if picks.count > Self.limit { picks.removeFirst(picks.count - Self.limit) }
        defaults.set(picks, forKey: Self.key)
    }

    /// Forgets every pick (tests).
    func reset() {
        picks = []
        defaults.removeObject(forKey: Self.key)
    }
}
