import Foundation
import VaultCore

/// What a «Семья» line is about: the words of a place and of the jump depend on it.
enum FamilyKind: Sendable, Equatable {
    case movie, episode, series, book, audiobook, comic

    /// The kind of a library item's page; nil for one with no family view (music, a channel).
    init?(item kind: String) {
        switch kind {
        case "movie": self = .movie
        case "episode": self = .episode
        case "series", "season": self = .series
        case "book": self = .book
        case "audiobook": self = .audiobook
        case "comic": self = .comic
        default: return nil
        }
    }
}

/// The words of «Семья»: where a profile is («С2, Э5 · 34 мин», «стр. 120 из
/// 300», «Глава 7 · 42 %»), the folded line, the jump's label.
enum FamilyText {
    /// «Мама» or «Гостиная · Папа» (a device's managed account names its person).
    static func name(_ m: FamilyMember) -> String {
        guard let owner = m.ownerName, !owner.isEmpty else { return m.name }
        return m.name + " · " + owner
    }

    /// «34 мин» (at least half a minute), else the clock; "" for no time.
    private static func minutes(_ ms: Int64) -> String { L10n.humanMinutes(Double(ms) / 60_000) }

    /// A line of the page of a title off the library: «Anna: 0:43 — продолжить отсюда», a series' «Boris: С1, Э2 · 1:02:03 —
    /// продолжить отсюда» (the web's `stoppedPlace`).
    static func stoppedAt(_ kind: FamilyKind, _ m: FamilyMember) -> String {
        let clock = L10n.clock(Double(m.positionMs) / 1000)
        let place = kind == .series && (m.episode ?? 0) > 0 ? code(m) + " · " + clock : clock
        return L10n.familyStoppedAt(name(m), place)
    }

    /// «С1, Э2» / «Спецвыпуск 1».
    static func code(_ m: FamilyMember) -> String { L10n.episodeCode(season: m.season ?? 0, episode: m.episode ?? 0) }

    /// «Том 3», or the volume's own title.
    static func volume(_ m: FamilyMember) -> String { m.volume.map { $0 > 0 ? L10n.familyVolume($0) : (m.title ?? "") } ?? (m.title ?? "") }

    private static func pct(_ fraction: Double) -> Int { Int((min(1, max(0, fraction)) * 100).rounded()) }

    /// Where `m` is: «С2, Э5 · 34 мин», «34 мин из 1 ч 50 мин», «стр. 120 из 300», «Глава 7 · 42 %», «Просмотрено».
    static func place(_ kind: FamilyKind, _ m: FamilyMember, chapters: [BookChapter] = []) -> String {
        if m.finished {
            switch kind {
            case .series: return L10n.familyAllWatched
            case .book, .comic: return L10n.familyRead
            case .audiobook: return L10n.familyHeard
            case .movie, .episode: return L10n.familyWatched
            }
        }
        let page = m.page.map { L10n.familyPage($0, of: m.pages) } ?? ""
        switch kind {
        case .series:
            if m.next { return L10n.familyNext(code(m)) }
            return [code(m), minutes(m.positionMs)].filter { !$0.isEmpty }.joined(separator: " · ")
        case .movie, .episode:
            guard m.durationMs > 0 else { return minutes(m.positionMs) }
            return L10n.familyTimeOf(minutes(m.positionMs).nonEmpty ?? L10n.clock(Double(m.positionMs) / 1000), minutes(m.durationMs))
        case .audiobook:
            let p = L10n.percent(pct(m.fraction))
            guard let at = chapterNumber(chapters, at: m.positionMs) else { return p }
            return L10n.familyChapter(at) + " · " + p
        case .comic:
            if m.next { return L10n.familyNext(volume(m)) }
            return [volume(m), page].filter { !$0.isEmpty }.joined(separator: " · ")
        case .book:
            return page.nonEmpty ?? L10n.percent(pct(m.fraction))
        }
    }

    /// The 1-based number of the chapter that holds `ms`; nil without chapters.
    static func chapterNumber(_ chapters: [BookChapter], at ms: Int64) -> Int? {
        guard !chapters.isEmpty else { return nil }
        return (chapters.lastIndex { $0.startMs <= ms + 1 } ?? 0) + 1
    }

    /// The row's button: «Продолжить с их места», «Смотреть С1, Э3» for an
    /// episode nobody has started yet, «Читать: Том 4»; "" when there is
    /// nothing to continue (everything finished, or no place yet).
    static func jumpLabel(_ kind: FamilyKind, _ m: FamilyMember) -> String {
        if m.finished { return "" }
        switch kind {
        case .series:
            return m.next || m.positionMs <= 0 ? L10n.familyWatch(code(m)) : L10n.familyContinue
        case .movie, .episode, .audiobook:
            return m.positionMs > 0 ? L10n.familyContinue : ""
        case .comic:
            return m.next || !m.adopts ? L10n.familyReadVolume(volume(m)) : L10n.familyContinue
        case .book:
            return m.page != nil || !(m.locator ?? "").isEmpty ? L10n.familyContinue : ""
        }
    }

    /// Where a jump starts from the beginning of the item instead of from a
    /// place: an episode or volume nobody has started.
    static func startsFromBeginning(_ m: FamilyMember) -> Bool { !m.adopts }

    /// The folded line's second row: «Мама · С1, Э2 · 17 мин».
    static func summary(_ kind: FamilyKind, _ members: [FamilyMember], chapters: [BookChapter] = []) -> String {
        guard let first = members.first else { return "" }
        return [first.name, place(kind, first, chapters: chapters)].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// What VoiceOver reads for the folded line.
    static func lineAria(_ kind: FamilyKind, _ members: [FamilyMember], chapters: [BookChapter] = []) -> String {
        var text = L10n.familyTitle + ": " + summary(kind, members, chapters: chapters)
        if members.count > 1 { text += ", " + L10n.familyMore(members.count - 1) }
        return text
    }

    /// «5 мин назад» for a place's row; "" without a time.
    static func when(_ m: FamilyMember, now: Date = Date()) -> String { m.updatedAt.map { L10n.familyAgo($0, now: now) } ?? "" }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
