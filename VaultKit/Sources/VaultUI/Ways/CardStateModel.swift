import Foundation
import Observation
import VaultCore

/// A card of search: the addon that found it and its ref.
struct SearchCardKey: Hashable, Sendable {
    var addon: String
    var ref: String
}

/// What a card's control row shows.
enum CardLook: Equatable, Sendable {
    /// The addon's button, with its words over it (why the last run did not end well).
    case action(message: String?)
    /// A transfer under way.
    case progress(fraction: Double?, text: String?, cancellable: Bool)
    /// «Открыть»: the library has it; `kind` names its page (the card's `libraryKind`).
    case open(itemId: Int64, kind: String? = nil)

    /// By the newest `state` answer for the card's way, else by the state the
    /// card came with: a transfer, then the library's item, then the button.
    static func of(_ card: SearchCard, state: WayState?) -> CardLook {
        let state = state ?? card.state
        if let state, state.active {
            return .progress(fraction: state.fraction, text: state.text, cancellable: state.cancel)
        }
        if let item = state?.libraryItemId ?? card.libraryItemId { return .open(itemId: item, kind: card.libraryKind) }
        return .action(message: state?.text)
    }
}

/// Where the cards of search stand (`GET x/app/state?ref=`): asked when the
/// page shows them, then every 5 seconds while it is on screen and some card
/// is active.
@MainActor @Observable
final class CardStateModel {
    typealias Ask = @Sendable (_ addon: String, _ card: SearchCard) async throws -> [String: WayState]

    /// The newest state of each card's way; a card that is not here has none.
    private(set) var states: [SearchCardKey: WayState] = [:]

    /// Asks for a card's states (tests swap in a fake; else the client does).
    @ObservationIgnored var ask: Ask?
    @ObservationIgnored var sleep: @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) }
    /// The state each card on the page came with, as the search last answered.
    @ObservationIgnored private var seeded: [SearchCardKey: WayState?] = [:]
    /// Bumped by `clear`: an answer asked for before it is dropped.
    @ObservationIgnored private var generation = 0

    /// A new search answer: each card starts from the state it came with.
    /// One that says what it said before keeps what was learnt since; cards
    /// that are gone are forgotten.
    func seed(_ sections: [WaySearchSection]) {
        let listed = Self.cards(in: sections)
        var next = states
        for (key, card) in listed {
            if let before = seeded[key], before == card.state { continue }
            next[key] = card.state
        }
        seeded = Dictionary(listed.map { ($0.key, $0.card.state) }, uniquingKeysWith: { first, _ in first })
        next = next.filter { seeded.keys.contains($0.key) }
        if next != states { states = next }
    }

    func look(addon: String, card: SearchCard) -> CardLook {
        CardLook.of(card, state: states[SearchCardKey(addon: addon, ref: card.ref)])
    }

    /// Asks now and on, until the task is cancelled (the page left the
    /// screen) or no card is active. `settle` more rounds are asked even when
    /// all are idle: a transfer that was just started may not show yet.
    func watch(api: APIClient?, sections: [WaySearchSection], settle: Int = 0) async {
        let listed = Self.cards(in: sections)
        guard !listed.isEmpty else { return }
        var spare = settle
        while !Task.isCancelled {
            await refresh(api: api, listed)
            guard !Task.isCancelled else { return }
            let active = listed.contains { key, card in
                if case .progress = CardLook.of(card, state: states[key]) { true } else { false }
            }
            if !active {
                guard spare > 0 else { return }
                spare -= 1
            }
            await sleep(WayStateModel.pace)
        }
    }

    /// Forgets everything (another query).
    func clear() {
        generation += 1
        seeded = [:]
        if !states.isEmpty { states = [:] }
    }

    /// One round: each card is asked once. A question that failed leaves its
    /// card as it was.
    private func refresh(api: APIClient?, _ listed: [(key: SearchCardKey, card: SearchCard)]) async {
        guard let ask = ask ?? api.map({ api in { @Sendable addon, card in try await api.cardState(addon: addon, ref: card.ref) } }) else { return }
        let mine = generation
        let answers = await withTaskGroup(of: (SearchCardKey, WayState?).self) { group in
            for (key, card) in listed {
                group.addTask {
                    guard let ways = try? await ask(key.addon, card) else { return (key, nil) }
                    return (key, ways[card.way] ?? .idle)
                }
            }
            var out: [SearchCardKey: WayState] = [:]
            for await (key, state) in group { if let state { out[key] = state } }
            return out
        }
        guard !Task.isCancelled, mine == generation else { return }
        let next = states.merging(answers) { _, new in new }
        if next != states { states = next }
    }

    private static func cards(in sections: [WaySearchSection]) -> [(key: SearchCardKey, card: SearchCard)] {
        sections.flatMap { section in
            section.cards.map { (key: SearchCardKey(addon: section.addon, ref: $0.ref), card: $0) }
        }
    }
}
