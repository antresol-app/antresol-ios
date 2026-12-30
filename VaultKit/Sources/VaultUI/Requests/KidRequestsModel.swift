import Foundation
import VaultCore

/// A kid profile's requests («Попросить»): what it asked a parent for and
/// where each stands, by `RequestState.slot`. One copy for the signed-in
/// profile, loaded the first time a screen needs it and again when the
/// server says a request changed (asked, answered, or the library got the
/// title); a new answer is put in at once.
@MainActor @Observable
final class KidRequestsModel {
    /// What a tap on «Попросить» came to.
    enum Outcome: Equatable {
        case asked(KidRequest)
        /// The server's own words: the title is above the profile's age limit.
        case blocked(String)
        case failed(String)
    }

    private(set) var mine: [String: KidRequest] = [:]
    private(set) var loaded = false
    /// The slots being asked right now.
    private(set) var asking: Set<String> = []
    /// Why a title cannot be asked for, by slot (learned when the server refused).
    private(set) var blocked: [String: String] = [:]
    /// The slots whose last ask failed (the title can be asked for again).
    private(set) var failed: Set<String> = []
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var again = false

    /// Newest first.
    var list: [KidRequest] {
        mine.values.sorted { ($0.createdAt ?? .distantPast, $0.id) > ($1.createdAt ?? .distantPast, $1.id) }
    }

    /// The profile's request of a title: what it knows now, else what the page came with.
    func request(kind: String, state: RequestState?) -> KidRequest? {
        guard let state else { return nil }
        return mine[RequestState.slot(kind: kind, key: state.key)] ?? state.request
    }

    /// Loads the profile's requests once.
    func load(api: APIClient?) async {
        guard !loaded else { return }
        await refresh(api: api)
    }

    /// Asks the server again (requests that overlap share one; a failed read
    /// keeps the last answer: it is only a hint).
    func refresh(api: APIClient?) async {
        guard let api else { return }
        if let task {
            again = true
            await task.value
            return
        }
        let run = Task { [weak self] in
            repeat {
                self?.again = false
                guard let list = try? await api.myRequests(), !Task.isCancelled else { break }
                self?.mine = Dictionary(list.map { ($0.slot, $0) }, uniquingKeysWith: { first, _ in first })
                self?.loaded = true
            } while self?.again == true
            self?.task = nil
        }
        task = run
        await run.value
    }

    /// Asks a parent for the title (`slot`: its place in `mine`).
    func ask(_ ask: KidRequestAsk, slot: String, api: APIClient?) async -> Outcome {
        guard let api else { return .failed(L10n.requestAskFailed) }
        asking.insert(slot)
        failed.remove(slot)
        defer { asking.remove(slot) }
        do {
            let made = try await api.askRequest(ask)
            mine[made.slot] = made
            blocked[slot] = nil
            return .asked(made)
        } catch let error as APIError {
            if case .forbidden(let why, _) = error, let why, !why.isEmpty {
                blocked[slot] = why
                return .blocked(why)
            }
            failed.insert(slot)
            return .failed(error.message ?? L10n.requestAskFailed)
        } catch {
            failed.insert(slot)
            return .failed(L10n.requestAskFailed)
        }
    }

    /// The profile left: nothing of it stays.
    func reset() {
        task?.cancel()
        task = nil
        mine = [:]
        loaded = false
        asking = []
        blocked = [:]
        failed = []
    }
}
