import Foundation
import Network

/// What a report of the network path says about the way to the server:
/// whether there is one, the interface it goes through first and its
/// gateways. Two reports that agree on these are the same path (the system
/// reports again when cellular comes up beside Wi-Fi, or a DNS server changes).
public struct NetworkPath: Equatable, Sendable {
    public var satisfied: Bool
    /// The interface the path prefers ("en0 wifi"); empty when unknown.
    public var interface: String
    public var gateways: [String]

    public init(satisfied: Bool, interface: String = "", gateways: [String] = []) {
        self.satisfied = satisfied
        self.interface = interface
        self.gateways = gateways
    }

    init(_ path: NWPath) {
        satisfied = path.status == .satisfied
        interface = path.availableInterfaces.first.map { "\($0.name) \($0.type)" } ?? ""
        gateways = path.gateways.map { "\($0)" }.sorted()
    }
}

/// Whether the server answers. It probes when the network path comes back
/// (`NWPathMonitor`), when the scene becomes active (`sceneBecameActive()`,
/// called by VaultUI, since VaultCore has no SwiftUI) and, while offline,
/// every 30 s, so a hung address that never produces a path change still
/// comes back. Each change of the state goes to `onChange` (`true` = offline).
public actor Connectivity {
    /// True when the server answered.
    public typealias Probe = @Sendable () async -> Bool
    /// Starts a watch of the network path: `report` gets the path as it is,
    /// then every later report; the closure it returns stops the watch.
    public typealias PathWatch = @Sendable (_ report: @escaping @Sendable (NetworkPath) -> Void) -> @Sendable () -> Void

    /// `NWPathMonitor`.
    public static let systemWatch: PathWatch = { report in
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { report(NetworkPath($0)) }
        monitor.start(queue: DispatchQueue(label: "vault.connectivity"))
        return { monitor.cancel() }
    }

    public private(set) var isOffline = false
    private let probe: Probe
    private let retryInterval: Duration
    private let onChange: @Sendable (Bool) async -> Void
    private let watch: PathWatch
    private var retryTask: Task<Void, Never>?
    private var stopWatch: (@Sendable () -> Void)?
    /// Hands the watch's reports to `pathChanged` one by one, in their order.
    private var reports: Task<Void, Never>?
    private var probing: Task<Bool, Never>?
    /// A usable path was reported while a probe ran: that probe may have
    /// started before the way back existed, so a failed one is followed by
    /// one more (else the reconnect waits for the 30 s retry).
    private var pathDuringProbe = false
    /// Tests: a usable path is waiting for the running probe to end.
    package var pathReportedDuringProbe: Bool { pathDuringProbe }
    /// The app is launching (`start(duringLaunch:)` … `launched(reached:)`):
    /// path reports are kept, not probed; launch probes the server itself.
    private var launching = false
    /// The first and the last path reported while launching.
    private var launchFirst: NetworkPath?
    private var launchLast: NetworkPath?
    /// The next path update is not probed: the monitor's report of the path
    /// as it is, when launch has already probed on that path.
    private var skipPath = false
    /// The usable path the server last answered on. On cellular the system
    /// reports the same path many times a minute; those ask for nothing.
    private var answeredOn: NetworkPath?

    public init(retryInterval: Duration = .seconds(30), watch: @escaping PathWatch = Connectivity.systemWatch,
                probe: @escaping Probe, onChange: @escaping @Sendable (Bool) async -> Void) {
        self.retryInterval = retryInterval
        self.watch = watch
        self.probe = probe
        self.onChange = onChange
    }

    /// Starts watching the network path. The monitor reports the current
    /// path as soon as it starts, then every change. `duringLaunch`: called
    /// before the app's launch, which probes the server itself on that first
    /// path; nothing is probed until `launched(reached:)`, which decides.
    public func start(duringLaunch: Bool = false) {
        guard stopWatch == nil else { return }
        if duringLaunch { holdForLaunch() }
        // one reader of a stream: the reports arrive in the order they were made
        // (a task per report could run the last one first)
        let (stream, feed) = AsyncStream<NetworkPath>.makeStream()
        reports = Task { [weak self] in
            for await path in stream { await self?.pathChanged(path) }
        }
        stopWatch = watch { feed.yield($0) }
    }

    public func stop() {
        stopWatch?()
        stopWatch = nil
        reports?.cancel()
        reports = nil
        retryTask?.cancel()
        retryTask = nil
    }

    /// A path report: a usable path is probed, once while the server answers on it. Not while the app launches
    /// (kept for `launched(reached:)`), and not the monitor's first
    /// report when launch reached the server on that very path.
    package func pathChanged(_ path: NetworkPath) async {
        if launching {
            if launchFirst == nil { launchFirst = path }
            launchLast = path
            return
        }
        if skipPath {
            skipPath = false
            return
        }
        guard path.satisfied else {
            answeredOn = nil
            return
        }
        if path == answeredOn && !isOffline { return }
        if probing != nil { pathDuringProbe = true }
        answeredOn = await probeNow() ? path : nil
    }

    package func pathChanged(satisfied: Bool) async {
        await pathChanged(NetworkPath(satisfied: satisfied))
    }

    /// Launch begins (`start(duringLaunch: true)`; tests call it directly).
    func holdForLaunch() {
        launching = true
        launchFirst = nil
        launchLast = nil
        answeredOn = nil
    }

    /// Launch is over; `reached`: it got an answer from the server. The
    /// monitor's first report is the path launch probed on, so it alone
    /// asks for nothing, and neither do later reports of the same path (the
    /// monitor often reports twice as it starts). A last report that
    /// differs from the first means the path changed while launch ran (the
    /// phone joined Wi-Fi after the address was picked): the server is
    /// probed again on the new path. So it is when launch did not reach it,
    /// which also starts the retry while offline.
    public func launched(reached: Bool) async {
        guard launching else { return }
        launching = false
        // no report yet: the first one, still to come, is the path as it was at launch
        skipPath = launchFirst == nil
        let changed = launchFirst != launchLast
        if (changed || !reached) && (launchLast?.satisfied ?? true) { await probeNow() }
    }

    /// The scene became active: probe at once.
    public func sceneBecameActive() async {
        await probeNow()
    }

    /// Probes now (a probe already running is joined) and reports a change.
    /// A probe that failed while a usable path was reported is run once more.
    @discardableResult
    public func probeNow() async -> Bool {
        if let probing { return await probing.value }
        pathDuringProbe = false
        let probe = self.probe
        let task = Task { await probe() }
        probing = task
        let online = await task.value
        probing = nil
        await settle(online: online)
        if !online && pathDuringProbe {
            pathDuringProbe = false
            return await probeNow()
        }
        pathDuringProbe = false
        return online
    }

    private func settle(online: Bool) async {
        let changed = isOffline == online
        isOffline = !online
        if online {
            retryTask?.cancel()
            retryTask = nil
        } else if retryTask == nil {
            let interval = retryInterval
            retryTask = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: interval)
                    guard !Task.isCancelled, let self else { return }
                    if await self.probeNow() { return }
                }
            }
        }
        if changed { await onChange(!online) }
    }
}
