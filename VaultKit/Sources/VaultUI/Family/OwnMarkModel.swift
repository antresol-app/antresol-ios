import Foundation
import VaultCore

/// «Вернуться к своей отметке» of one page: a Family member whose place the Family's watching moved has its own mark
/// from before, in the library item (`GET /api/progress/{id}` → `own`) or, for a title the library lacks, in an addon's
/// history (`x/app/own`). The page's second button puts it back and plays from there. Kids have marks like any member.
@MainActor @Observable
final class OwnMarkModel {
    /// The mark the page offers; nil for anyone else (and nothing is shown).
    private(set) var mark: OwnMarkReturn?
    /// Where the profile is now in an addon's title (`current`): the Family's place the main button names.
    private(set) var current: AddonPlace?
    /// The return is under way (the button spins).
    private(set) var busy = false
    /// Why the last return did not happen.
    private(set) var problem: String?
    @ObservationIgnored private var loadedFor = ""

    /// What restarts the page's request: another item, this profile's progress, the server coming back.
    static func key(item: ItemDetail?, model: AppModel) -> String {
        "\(item?.id ?? -1)|\(item?.tmdbId ?? 0)|\(model.progressVersion)|\(model.serverUnavailable)|\(model.me?.id ?? 0)"
    }

    /// The addons' title of a movie or series (nil for anything else).
    static func target(_ item: ItemDetail) -> WayTarget? {
        guard item.kind == "movie" || item.kind == "series", let tmdbId = item.tmdbId, tmdbId > 0 else { return nil }
        return WayTarget(kind: item.kind, tmdbId: tmdbId)
    }

    /// The series a library item's mark is in (its own for a series), for a finished own episode to play on.
    static func seriesId(of item: ItemDetail) -> Int64? {
        switch item.kind {
        case "series": item.id
        case "season", "episode": item.seriesId
        default: nil
        }
    }

    /// Asks for the page's mark: the library's, else (a title the library lacks) the first addon that has one. A failure
    /// is silent (no button) and keeps what was shown for the same item.
    func load(item: ItemDetail, model: AppModel) async {
        let key = "\(item.id)|\(item.tmdbId ?? 0)"
        if key != loadedFor {
            mark = nil
            current = nil
        }
        loadedFor = key
        guard let api = model.api, !model.serverUnavailable else {
            mark = nil
            return
        }
        if item.id > 0 {
            guard ["movie", "episode", "series", "season"].contains(item.kind),
                  let progress = try? await api.progress(itemId: item.id), !Task.isCancelled, loadedFor == key else { return }
            mark = OwnMarkReturn.library(progress, itemId: item.id, seriesId: Self.seriesId(of: item))
            current = nil
            return
        }
        guard let target = Self.target(item) else { return }
        await model.ensureWays()
        let addons = Self.addons(model.ways.ways(kind: target.kind, inLibrary: false, role: .watch))
        for addon in addons {
            guard !Task.isCancelled, loadedFor == key else { return }
            guard let answer = try? await api.wayOwn(addon: addon, target: target) else { continue }
            if let found = OwnMarkReturn.addon(answer, addon: addon, target: target) {
                guard loadedFor == key else { return }
                mark = found
                current = answer.current
                return
            }
        }
        guard loadedFor == key else { return }
        mark = nil
        current = nil
    }

    /// The addons of `entries`, each once, in order.
    static func addons(_ entries: [WayEntry]) -> [String] {
        var seen = Set<String>()
        return entries.map(\.addon).filter { seen.insert($0).inserted }
    }

    /// «Вернуться к своей отметке»: the library's rows go back to the own mark (and those of the addons that play the title
    /// too), or the addon's history alone; then what plays starts — the mark's episode from its place, the series on from a
    /// finished one, the addon's way at once (`quick`). Answers what started; nil when the server refused (`problem`).
    @discardableResult
    func back(item: ItemDetail, model: AppModel) async -> OwnMarkStart? {
        guard !busy, var back = mark, let api = model.api else { return nil }
        busy = true
        problem = nil
        defer { busy = false }
        if back.library != nil, let target = Self.target(item) {
            back.target = target
            back.addons = Self.addons(model.ways.ways(kind: target.kind, inLibrary: true, role: .watch))
        }
        do {
            let start = try await api.returnToOwnMark(back)
            model.noteOnline()
            mark = nil
            current = nil
            Self.play(start, item: item, model: model)
            return start
        } catch {
            if !model.consume(error) { problem = AppModel.message(for: error, fallback: L10n.actionFailed) }
            return nil
        }
    }

    /// Starts what plays after the return.
    static func play(_ start: OwnMarkStart, item: ItemDetail, model: AppModel) {
        switch start {
        case .item(let id, let positionSec):
            model.playVideo(itemId: id, fileId: nil, fromStart: false, at: positionSec)
        case .series(let id):
            model.playVideo(itemId: id, fileId: nil, fromStart: false)
        case .way(let addon):
            guard let target = target(item),
                  let entry = model.ways.ways(kind: target.kind, inLibrary: false, role: .watch).first(where: { $0.addon == addon })
            else { return }
            let subject = WaySubject(target: target, title: item.title, inLibrary: false,
                                     poster: item.card.poster.isEmpty ? nil : item.card.poster)
            model.startWay(entry, subject: subject, choose: false)
        }
    }
}

/// Home's «Продолжить»: a card's «Вернуться к своей отметке» in its context menu. Nothing is asked when Home loads (no
/// `GET /api/progress` per card): the card's mark is looked up when the action is chosen — one request for that card —
/// and remembered until this profile's progress changes. A card known to have no mark drops the action; a known mark
/// names its place in it. A card without one says so; a refusal shows the server's words.
@MainActor @Observable
final class HomeOwnMarks {
    /// What a lookup found per card id at `version`: a mark, or none (`.some(nil)`).
    private(set) var known: [Int64: OwnMarkReturn?] = [:]
    /// A return is under way: another tap waits for it.
    private(set) var busy = false
    @ObservationIgnored private var version = -1

    /// The library item whose progress carries a card's mark: an episode's series (the Family's watching moved the
    /// member's series on, the mark names the episode it left), else the card itself.
    static func itemId(of card: Card) -> Int64 { card.kind == "episode" ? card.seriesId ?? card.id : card.id }

    /// The context menu's label for `card`: its place when known, the plain action when not asked yet, nil (no action)
    /// when the card is known to have no mark at this progress, or the profile is no Family's member (`me.families`
    /// empty or absent, or a Family profile itself): only a member can have an own mark.
    func label(for card: Card, progressVersion: Int, me: Me?) -> String? {
        guard me?.isFamilyMember == true, ShelfView.resumes(card) else { return nil }
        guard version == progressVersion, let found = known[card.id] else {
            return L10n.backToMyMarkPrefix.trimmingCharacters(in: .whitespaces)
        }
        return found.map { L10n.backToMyMark($0.place) }
    }

    /// The action: looks the card's mark up (unless known), puts it back and plays from there. Answers what started;
    /// nil when there is no mark (a toast says so), the server refused (its words) or a return is already under way.
    @discardableResult
    func back(_ card: Card, model: AppModel) async -> OwnMarkStart? {
        guard !busy, let api = model.api else { return nil }
        busy = true
        defer { busy = false }
        if version != model.progressVersion {
            known = [:]
            version = model.progressVersion
        }
        let mark: OwnMarkReturn?
        if let found = known[card.id] {
            mark = found
        } else {
            do {
                let itemId = Self.itemId(of: card)
                let progress = try await api.progress(itemId: itemId)
                mark = OwnMarkReturn.library(progress, itemId: itemId, seriesId: card.kind == "episode" ? card.seriesId : nil)
                known[card.id] = .some(mark)
            } catch {
                refused(error, model: model)
                return nil
            }
        }
        guard let mark else {
            model.notifyWay(L10n.noOwnMarkHere, isError: true)
            return nil
        }
        do {
            let start = try await api.returnToOwnMark(mark)
            model.noteOnline()
            known[card.id] = .some(nil)
            switch start {
            case .item(let id, let positionSec): model.playVideo(itemId: id, fileId: nil, fromStart: false, at: positionSec)
            case .series(let id): model.playVideo(itemId: id, fileId: nil, fromStart: false)
            case .way: break
            }
            return start
        } catch {
            // the mark is gone (404) or the server would not: ask again next time
            known[card.id] = nil
            refused(error, model: model)
            return nil
        }
    }

    private func refused(_ error: Error, model: AppModel) {
        if !model.consume(error) { model.notifyWay(AppModel.message(for: error, fallback: L10n.actionFailed), isError: true) }
    }
}
