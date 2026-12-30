import Foundation
import Observation
import VaultCore

/// The step-by-step choice of a way: a chain of lists (source, voice,
/// season, episode, quality…) the addon makes up as it goes. Choosing a row
/// that is not final opens the next list; a final one runs the way with it.
/// «Назад» returns to the list before; closing the sheet drops whatever is
/// still being asked.
@MainActor @Observable
final class WayPickerModel: Identifiable {
    typealias Fetch = @Sendable (WayCall) async throws -> WayStep
    typealias Run = @MainActor (_ ref: String) async -> WayOutcome

    let id = UUID()
    let entry: WayEntry
    let subject: WaySubject

    /// The lists chosen through, the last one on screen.
    private(set) var steps: [WayStep] = []
    /// A list is being asked for (the spinner).
    private(set) var loading = false
    /// The words of what failed, with «Повторить» (a list that did not come, or a way that did not run).
    private(set) var failure: String?
    /// The row whose run is under way.
    private(set) var running: String?
    /// The way is gone (404): nothing more to choose.
    private(set) var isGone = false

    @ObservationIgnored private let fetch: Fetch
    @ObservationIgnored private let run: Run
    @ObservationIgnored private let describe: @MainActor (Error) -> String
    /// The server says the way no longer exists.
    @ObservationIgnored var onGone: @MainActor () -> Void = {}
    /// A 401 or the remote-passwordless 403 (true: the app handled it).
    @ObservationIgnored var consume: @MainActor (Error) -> Bool = { _ in false }
    /// The refs chosen to reach each list after the first.
    @ObservationIgnored private var refs: [String] = []
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var task: Task<WayStep, Error>?

    init(entry: WayEntry, subject: WaySubject, fetch: @escaping Fetch, run: @escaping Run,
         describe: @escaping @MainActor (Error) -> String = { AppModel.message(for: $0, fallback: L10n.actionFailed) }) {
        self.entry = entry
        self.subject = subject
        self.fetch = fetch
        self.run = run
        self.describe = describe
    }

    var current: WayStep? { steps.last }

    /// The list's own title, else the way's words.
    var title: String { current?.title ?? entry.way.label }

    /// A list before this one.
    var canGoBack: Bool { steps.count > 1 && running == nil }

    /// The first list (no `ref`), once.
    func start() async {
        guard steps.isEmpty, !loading else { return }
        await load(ref: nil)
    }

    /// «Повторить»: the list (or run) that failed, again.
    func retry() async {
        failure = nil
        if steps.isEmpty { await load(ref: nil) }
    }

    /// A tap on a row. Returns what the run came to when the row was final.
    @discardableResult
    func choose(_ row: WayRow) async -> WayOutcome? {
        guard running == nil, !loading else { return nil }
        failure = nil
        if !row.final {
            await load(ref: row.ref)
            return nil
        }
        running = row.ref
        defer { running = nil }
        let outcome = await run(row.ref)
        if case .failed(let message, _) = outcome { failure = message }
        return outcome
    }

    /// «Назад»: the list before; what is being asked for is dropped.
    func back() {
        guard canGoBack else { return }
        generation += 1
        task?.cancel()
        loading = false
        failure = nil
        steps.removeLast()
        if !refs.isEmpty { refs.removeLast() }
    }

    /// The sheet is gone: nothing more is asked.
    func close() {
        generation += 1
        task?.cancel()
        loading = false
    }

    private func load(ref: String?) async {
        generation += 1
        let mine = generation
        loading = true
        failure = nil
        let call = WayCall(way: entry.way.id, target: subject.target, ref: ref)
        let fetch = fetch
        let work = Task { try await fetch(call) }
        task = work
        do {
            let step = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
            guard mine == generation else { return }
            steps.append(step)
            if let ref { refs.append(ref) }
            loading = false
        } catch {
            guard mine == generation, !(error is CancellationError) else { return }
            loading = false
            if consume(error) { return }
            if case APIError.notFound? = error as? APIError {
                failure = describe(error)
                markGone()
            } else {
                failure = describe(error)
            }
        }
    }

    private func markGone() {
        guard !isGone else { return }
        isGone = true
        onGone()
    }
}
