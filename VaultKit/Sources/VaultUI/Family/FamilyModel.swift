import Foundation
import VaultCore

/// «Семья» of one page: where the other profiles are in its item, and the
/// jump that takes one profile's place as this profile's own. A page keeps
/// one; it asks again when the page's item or this profile's progress changes.
@MainActor @Observable
final class FamilyModel {
    /// Most recent first; empty for a kid, without the server, on an older
    /// server and when nobody else has progress (nothing is shown then).
    private(set) var members: [FamilyMember] = []
    /// The profile whose place is being taken (its button spins, the others rest).
    private(set) var busy: Int64?
    /// Why the last jump did not happen.
    private(set) var problem: String?
    @ObservationIgnored private var loadedFor: Int64 = 0

    /// What restarts the page's request: another item, this profile's own
    /// progress (a «next» episode moves with it), the server coming back.
    static func key(item: Int64, model: AppModel) -> String {
        "\(item)|\(model.progressVersion)|\(model.serverUnavailable)|\(model.me?.id ?? 0)"
    }

    /// Asks the server for item `id`'s family. A page the library lacks
    /// (`id` 0), a kid's profile and a saved copy ask nothing; a failure is
    /// silent (the page works without it) and keeps what was shown.
    func load(item id: Int64, model: AppModel) async {
        if id != loadedFor { members = [] }
        loadedFor = id
        guard id > 0, let api = model.api, model.me?.isKid == false, !model.serverUnavailable else {
            members = []
            return
        }
        guard let list = try? await api.family(itemId: id), !Task.isCancelled, loadedFor == id else { return }
        members = list
    }

    /// Takes `m`'s place as this profile's own (the server copies it; theirs
    /// is never written) when there is one to take. True when the player or
    /// reader may open at it; false when the server refused (`problem` says so).
    func take(_ m: FamilyMember, model: AppModel) async -> Bool {
        guard busy == nil, let api = model.api else { return false }
        busy = m.userId
        problem = nil
        defer { busy = nil }
        do {
            if m.adopts { try await api.adoptProgress(itemId: m.itemId, from: m.userId) }
            model.noteOnline()
            return true
        } catch {
            if !model.consume(error) { problem = AppModel.message(for: error, fallback: L10n.actionFailed) }
            return false
        }
    }

    // MARK: a title off the library

    /// The title off the library whose family `members` are (nil: an item's, or none).
    @ObservationIgnored private var loadedTitle: WayTarget?

    /// What restarts a title page's request: another title, this profile's progress, the server coming back.
    static func key(kind: String, tmdbId: Int64, model: AppModel) -> String {
        "\(kind)|\(tmdbId)|\(model.progressVersion)|\(model.serverUnavailable)|\(model.me?.id ?? 0)"
    }

    /// Asks where the others stopped in a movie or show the library does not have (the addons' histories). A kid's
    /// profile and an unknown title ask nothing; an older core answers nobody; a failure is silent and keeps what was shown.
    func load(title kind: String, tmdbId: Int64, model: AppModel) async {
        let title = WayTarget(kind: kind, tmdbId: tmdbId)
        if title != loadedTitle { members = [] }
        loadedTitle = title
        loadedFor = 0
        guard tmdbId > 0, kind == "movie" || kind == "series", let api = model.api, model.me?.isKid == false, !model.serverUnavailable else {
            members = []
            return
        }
        guard let list = try? await api.titleFamily(kind: kind, tmdbId: tmdbId), !Task.isCancelled, loadedTitle == title else { return }
        members = list
    }

    /// «Anna: 0:43 — продолжить отсюда»: `m`'s place in the title becomes this profile's own (the addon that has it copies
    /// it; theirs is never written). True when the addon's way may now play it on; false when refused (`problem` says so,
    /// in the addon's own words when it gave them).
    func takeTitle(_ m: FamilyMember, kind: String, tmdbId: Int64, model: AppModel) async -> Bool {
        guard busy == nil, let api = model.api else { return false }
        busy = m.userId
        problem = nil
        defer { busy = nil }
        do {
            try await api.adoptTitle(kind: kind, tmdbId: tmdbId, userId: m.userId, addonId: m.addonId)
            model.noteOnline()
            return true
        } catch {
            if !model.consume(error) { problem = AppModel.message(for: error, fallback: L10n.actionFailed) }
            // what the family says may be out of date now (they went on, or finished)
            if let list = try? await api.titleFamily(kind: kind, tmdbId: tmdbId) { members = list }
            return false
        }
    }

    /// Marks the last jump as one that could not start (no way of the addon that has the place plays it here).
    func failed(_ message: String) { problem = message }

    func clearProblem() { problem = nil }
}
