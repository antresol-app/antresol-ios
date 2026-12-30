import Foundation

/// Picks which of a server's addresses to use (home LAN first, then the
/// external one). `refresh()` asks the addresses in order, each one `stagger`
/// after the one before it, and takes the first whose `serverId` matches: the
/// home address, when it answers, answers before the others are asked; away
/// from home the next address is asked after `stagger`, not after the home
/// one's timeout. An address that ranks above the one taken and answers
/// later (the home one, slower than its head start) takes over then. When
/// none answers it keeps the active one (before any answer, the first of the
/// list) and is `lost`: a plain-http address may then be anybody's (the same
/// private IP on another network), so nothing signed goes there
/// (`mayCarryToken`). Called on launch, on a network path change and when the
/// scene becomes active.
public actor AddressResolver {
    public typealias Probe = @Sendable (URL) async -> String?

    public private(set) var addresses: [URL]
    /// The server's id. When it is not known yet, the first address that
    /// answers sets it.
    public private(set) var serverId: String?
    private var current: URL
    private let probe: Probe
    private let timeout: Duration
    private let stagger: Duration
    /// The round `refresh` left running: an address that ranks above the one
    /// taken (the home one, slower than its head start) may still answer and
    /// then takes over.
    private var pending: Task<Void, Never>?
    private var pendingDecided = false
    private var round = 0
    /// Rounds that have not taken an address yet, and a launch that is about to start one (`expectRefresh`).
    private var undecided = 0
    private var expected: Bool
    /// An address has answered: `current` is more than the first guess.
    private var answered = false
    /// The last round ended and no address answered with this server's id. False before the first round.
    private(set) var lost = false
    /// How many times `confirm` found the server: a round that began before one of them does not make it `lost`.
    private var confirmations = 0
    /// The round asked for by requests while `lost`; the ones that come meanwhile share it.
    private var proving: Task<Void, Never>?
    private var observers: [@Sendable () async -> Void] = []

    /// `probe` returns the address's `serverId`, or nil when it does not answer.
    /// `expectsRefresh`: as `expectRefresh`, for a resolver whose first round is about to start.
    public init(addresses: [URL], serverId: String? = nil, timeout: Duration = .seconds(2),
                stagger: Duration = .milliseconds(300), expectsRefresh: Bool = false, probe: @escaping Probe) {
        precondition(!addresses.isEmpty, "AddressResolver needs an address")
        self.addresses = addresses
        self.serverId = serverId
        self.current = addresses[0]
        self.timeout = timeout
        self.stagger = stagger
        self.probe = probe
        expected = expectsRefresh
    }

    /// The `/api/health` probe through a credential-less session. `onAnswer`
    /// sees each answer (the address, the health, the response's `Date`), so
    /// the caller need not ask the address it ends up with once more.
    public static func healthProbe(session: URLSession = .ephemeralNoCredentials,
                                   onAnswer: (@Sendable (URL, Health, Date?) -> Void)? = nil) -> Probe {
        { url in
            guard let (health, date) = try? await APIClient.health(at: url, session: session, timeout: 2) else { return nil }
            onAnswer?(url, health, date)
            return health.serverId
        }
    }

    public func active() -> URL { current }

    /// A round is about to start (`refresh`): what `ready` is asked from now on waits for it.
    public func expectRefresh() { expected = true }

    /// The address to send a request to: the active one, but not while a round is still choosing it. Away from
    /// home a request sent to the home address in that moment hangs until its timeout (most of a minute). A round
    /// ends by itself; the deadline is for one that was expected and never came.
    public func ready() async -> URL {
        let deadline = ContinuousClock.now + timeout + stagger * addresses.count
        while undecided > 0 || expected, ContinuousClock.now < deadline, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(20))
        }
        return current
    }

    /// `ready` for a request with the token: while `lost` the addresses are asked once more, so a server that is
    /// back is found by the first request to it.
    func readyToSign() async -> URL {
        let waited = undecided > 0 || expected
        let url = await ready()
        guard lost, !waited, !Self.namesItsHost(url) else { return url }
        await prove()
        return current
    }

    /// Whether a request to `url` (one of this server's addresses) may carry the token. An https address proves
    /// itself with its certificate; a plain-http one only by answering with this server's id. `asked`: `url` was
    /// built on what `readyToSign` has just returned.
    func mayCarryToken(_ url: URL, asked: Bool) async -> Bool {
        if Self.namesItsHost(url) { return true }
        guard !asked, lost else { return !lost }
        // built earlier, for an address that is not proved: only if it is the one that answers now
        let now = await readyToSign()
        return !lost && APIClient.sameOrigin(url, now)
    }

    private static func namesItsHost(_ url: URL) -> Bool { url.scheme?.lowercased() == "https" }

    private func prove() async {
        if let proving { return await proving.value }
        let task = Task { await refresh() }
        proving = task
        await task.value
        proving = nil
    }

    /// `url` answered with this server's id when it was asked outside a round.
    public func confirm(_ url: URL) {
        guard addresses.contains(url) else { return }
        confirmations += 1
        take(url, answered: true)
    }

    /// `ready`, but nil while no address has ever answered (the active one is then only the first of the list).
    func confirmed() async -> URL? {
        let url = await ready()
        return answered ? url : nil
    }

    /// `f` runs (in a task of its own) when the active address changes, and when one answers for the first time
    /// or again after none did.
    func observe(_ f: @escaping @Sendable () async -> Void) {
        observers.append(f)
    }

    private func take(_ url: URL, answered now: Bool) {
        let found = now && (!answered || lost)
        if now { lost = false }
        guard url != current || found else { return }
        current = url
        if now { answered = true }
        for f in observers { Task { await f() } }
    }

    /// The active address and the whole list, read together.
    public func snapshot() -> (active: URL, all: [URL]) { (current, addresses) }

    public func setAddresses(_ list: [URL]) {
        guard !list.isEmpty else { return }
        addresses = list
        if !list.contains(current) { take(list[0], answered: false) }
    }

    public func refresh() async {
        // a round that has taken an address stops waiting for a better one; one still asking goes on
        if pendingDecided { pending?.cancel() }
        round += 1
        let mine = round
        let confirmed = confirmations
        undecided += 1
        expected = false
        defer { undecided -= 1 }
        pendingDecided = false
        let list = addresses
        let probe = self.probe
        let timeout = self.timeout
        let stagger = self.stagger
        let (answers, feed) = AsyncStream<(rank: Int, id: String?)>.makeStream()
        let probes = list.enumerated().map { rank, url in
            Task {
                // the addresses before this one have had their head start
                if rank > 0 { try? await Task.sleep(for: stagger * rank) }
                feed.yield((rank, Task.isCancelled ? nil : await Self.ask(url, probe: probe, timeout: timeout)))
            }
        }
        let (decided, decide) = AsyncStream<Void>.makeStream()
        pending = Task {
            var left = list.count
            var reported = Set<Int>()
            var chosen: Int?
            for await (rank, id) in answers {
                left -= 1
                reported.insert(rank)
                if let id, serverId == nil || id == serverId, chosen.map({ rank < $0 }) ?? true, addresses.contains(list[rank]) {
                    if serverId == nil { serverId = id }
                    take(list[rank], answered: true)
                    if chosen == nil {
                        // the ones after it are not needed; the ones before it may still take over
                        for later in probes[(rank + 1)...] { later.cancel() }
                        if mine == round { pendingDecided = true }
                        decide.finish()
                    }
                    chosen = rank
                }
                if let chosen, (0..<chosen).allSatisfy(reported.contains) { break }
                if left == 0 { break }
            }
            if chosen == nil, mine == round, confirmed == confirmations { lost = true }
            decide.finish()
            for p in probes { p.cancel() }
        }
        for await _ in decided {}
    }

    private static func ask(_ url: URL, probe: @escaping Probe, timeout: Duration) async -> String? {
        await withTaskGroup(of: String??.self) { group in
            group.addTask { .some(await probe(url)) }
            group.addTask {
                try? await Task.sleep(for: timeout)
                return .none
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first ?? nil
        }
    }
}
