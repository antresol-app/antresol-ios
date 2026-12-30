import Foundation
import Observation
import VaultCore

/// Where the «keep» ways stand for a title (`GET x/app/state`): asked when
/// the page opens, then every 5 seconds while the screen is open and some
/// way is active, so the button's ring follows the transfer.
@MainActor @Observable
final class WayStateModel {
    /// How long to wait between two questions while something is active.
    static let pace: Duration = .seconds(5)

    /// By way entry id (`WayEntry.id`); a way that is not here is idle.
    private(set) var states: [String: WayState] = [:]

    typealias Ask = @Sendable (_ addon: String, _ target: WayTarget) async throws -> [String: WayState]

    /// Asks for an addon's states (tests swap in a fake; else the client does).
    @ObservationIgnored var ask: Ask?
    @ObservationIgnored var sleep: @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) }

    init(ask: Ask? = nil) {
        self.ask = ask
    }

    func look(_ entry: WayEntry) -> WayProgressLook? { WayProgressLook(states[entry.id]) }

    /// Asks now and on, until the task is cancelled (the screen closed) or
    /// nothing is active any more. `settle` more rounds are asked even when
    /// everything is idle: a way that was just started may not show yet.
    func watch(api: APIClient?, entries: [WayEntry], target: WayTarget, settle: Int = 0) async {
        guard !entries.isEmpty else { return }
        var spare = settle
        while !Task.isCancelled {
            await refresh(api: api, entries: entries, target: target)
            guard !Task.isCancelled else { return }
            if !states.values.contains(where: \.active) {
                guard spare > 0 else { return }
                spare -= 1
            }
            await sleep(Self.pace)
        }
    }

    /// One round: each addon with a way among `entries` is asked once.
    func refresh(api: APIClient?, entries: [WayEntry], target: WayTarget) async {
        let addons = Array(Set(entries.map(\.addon))).sorted()
        guard let ask = ask ?? api.map({ api in { @Sendable addon, target in try await api.wayStates(addon: addon, target: target) } }) else { return }
        let answers = await withTaskGroup(of: (String, [String: WayState]?).self) { group in
            for addon in addons {
                group.addTask { (addon, try? await ask(addon, target)) }
            }
            var out: [String: [String: WayState]] = [:]
            for await (addon, states) in group { if let states { out[addon] = states } }
            return out
        }
        guard !Task.isCancelled else { return }
        var next = states
        for entry in entries {
            // an addon that did not answer keeps what it said last
            guard let byWay = answers[entry.addon] else { continue }
            next[entry.id] = byWay[entry.way.id] ?? .idle
        }
        if next != states { states = next }
    }
}
