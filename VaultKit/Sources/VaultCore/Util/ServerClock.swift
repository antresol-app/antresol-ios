import Foundation

/// The server's clock as seen from this device. The offset comes from the
/// `Date` header of `/api/health`; it is kept only when the skew is above
/// 5 s (smaller differences are network latency and header rounding).
/// Every comparison between a server time and a device time goes through it.
public actor ServerClock {
    public static let threshold: TimeInterval = 5

    private let defaults: UserDefaults
    private let key: String
    public private(set) var offset: TimeInterval
    /// The last `update` in this process: the server's date then, and the
    /// device's uptime then (monotonic: a changed device clock does not move it).
    private var lastSync: (server: Date, uptime: TimeInterval)?

    /// Synced with the server at least once since the app started.
    public var synced: Bool { lastSync != nil }

    public init(defaults: UserDefaults, serverId: String) {
        self.init(defaults: defaults, serverId: serverId, uptime: { ProcessInfo.processInfo.systemUptime })
    }

    public func update(serverDate: Date, at deviceDate: Date) {
        let skew = serverDate.timeIntervalSince(deviceDate)
        offset = abs(skew) > Self.threshold ? skew : 0
        defaults.set(offset, forKey: key)
        lastSync = (serverDate, uptime())
    }

    /// The server's time now, counted from the last sync on the device's
    /// uptime (which a changed device clock does not move, and which stands
    /// still in sleep, so a wait measured on it only lasts longer); nil
    /// before the first sync.
    public func monotonicServerNow(uptime now: TimeInterval? = nil) -> Date? {
        guard let s = lastSync else { return nil }
        return s.server.addingTimeInterval(max(0, (now ?? uptime()) - s.uptime))
    }

    private let uptime: @Sendable () -> TimeInterval

    public init(defaults: UserDefaults, serverId: String, uptime: @escaping @Sendable () -> TimeInterval) {
        self.defaults = defaults
        key = "vault.clock.\(serverId)"
        offset = defaults.double(forKey: key)
        self.uptime = uptime
    }

    public func serverTime(for deviceDate: Date) -> Date {
        deviceDate.addingTimeInterval(offset)
    }

    /// The device time of a server time (the inverse of `serverTime(for:)`).
    public func deviceTime(for serverDate: Date) -> Date {
        serverDate.addingTimeInterval(-offset)
    }
}
