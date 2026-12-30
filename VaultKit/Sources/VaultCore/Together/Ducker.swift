import Foundation

/// Turns the film down while somebody speaks. Feed it the level of the incoming voice (`remoteLevel`, one
/// reading per track or the loudest of them) and of this device's microphone (`selfLevel`) with the time of
/// the reading, and call `tick` now and then (a frame, a timer) so a ramp runs on while nobody speaks; `apply`
/// gets the new gain (1.0 = the film as the viewer set it, so multiply it into the player's own volume)
/// whenever it changes.
///
/// - A reading at `levelThreshold` or more is speech, kept for `holdMs` after it (the hold counts as speech,
///   and the silence below starts after it). With a `remoteSustainMs` above 0 another member's voice starts to
///   count only after it has been at the threshold, without a gap, for that long (a voice that is already
///   counted goes on with every reading at the threshold); this device's own voice never waits.
/// - Another member's speech: the gain goes to `TogetherBalance.duckGain(balance)` in `attackMs`; this device's
///   own: to `TogetherBalance.selfDuckGain(balance)`; both: the lower one. The balance can move at any time.
/// - After `silenceMs` without speech (counted from the end of the hold) the gain goes back to 1.0 in
///   `releaseMs`; before that it stays where it is.
/// - A ramp is as steep as the full one, so a short step takes proportionally less; time is in milliseconds
///   on any monotonic clock, and a reading or tick from the past is read as now.
///
/// Not thread-safe: call it from one thread (the one the player's volume is set on).
public final class Ducker {
    /// The incoming voice's level (RMS, 0..1) from which somebody counts as speaking.
    public static let levelThreshold = 0.04
    /// Speech is kept for this long (milliseconds) after the last loud reading, so the gaps between words do not end it.
    public static let holdMs: Int64 = 200
    /// How long another member's voice has to stay at `levelThreshold` or more, without a gap, before it ducks the
    /// film (milliseconds): a short leak of the film through somebody's microphone is not speech. The session gives
    /// it to the `Ducker`.
    public static let remoteSustainMs: Int64 = 200
    /// The film goes from full to the ducked gain in this time (milliseconds).
    public static let attackMs: Int64 = 150
    /// The film comes back this long (milliseconds) after speech ended…
    public static let silenceMs: Int64 = 800
    /// …and goes from the ducked gain to full in this time (milliseconds).
    public static let releaseMs: Int64 = 600

    /// The gain now, as of the last call.
    public private(set) var gain = 1.0

    /// The film/voices balance (`TogetherBalance`): it decides how far the film goes down. Set it any time; the
    /// gain heads to the new target from where it is.
    public var balance: Double {
        didSet { balance = TogetherBalance.clamped(balance) }
    }

    private let apply: (Double) -> Void
    private let remoteSustainMs: Int64
    private var applied = 1.0
    private var cursor: Int64?
    private var remoteLoudAt: Int64?
    private var remoteAboveSince: Int64?
    private var selfLoudAt: Int64?

    public init(remoteSustainMs: Int64 = 0, balance: Double = TogetherBalance.defaultValue, apply: @escaping (Double) -> Void) {
        self.balance = TogetherBalance.clamped(balance)
        self.remoteSustainMs = remoteSustainMs
        self.apply = apply
    }

    public func remoteLevel(_ level: Double, nowMs: Int64) {
        let now = advance(nowMs)
        if level >= Self.levelThreshold {
            let since = remoteAboveSince ?? now
            remoteAboveSince = since
            // a voice that counts goes on with every loud reading; a new one has to last
            if speaking(remoteLoudAt, now) || now - since >= remoteSustainMs { remoteLoudAt = now }
        } else {
            remoteAboveSince = nil
        }
        publish()
    }

    public func selfLevel(_ level: Double, nowMs: Int64) {
        let now = advance(nowMs)
        if level >= Self.levelThreshold { selfLoudAt = now }
        publish()
    }

    public func tick(nowMs: Int64) {
        _ = advance(nowMs)
        publish()
    }

    private func publish() {
        if gain != applied {
            applied = gain
            apply(gain)
        }
    }

    /// Runs the gain on to `nowMs` (the state is the same between two calls, so it runs by pieces); returns the
    /// time it reached.
    private func advance(_ nowMs: Int64) -> Int64 {
        guard let from = cursor else {
            cursor = nowMs
            return nowMs
        }
        if nowMs <= from { return from }
        var t = from
        while t < nowMs {
            let next = min(nowMs, nextChange(after: t))
            gain = approach(gain, to: target(at: t), dtMs: next - t)
            t = next
        }
        cursor = nowMs
        return nowMs
    }

    private func speaking(_ loudAt: Int64?, _ t: Int64) -> Bool {
        guard let loudAt else { return false }
        return t < loudAt + Self.holdMs
    }

    /// When nobody has spoken any more: the end of the later hold. Nil when nobody ever spoke.
    private func silentSince() -> Int64? {
        guard let last = [remoteLoudAt, selfLoudAt].compactMap({ $0 }).max() else { return nil }
        return last + Self.holdMs
    }

    /// Where the gain heads at `t`; the gain itself while it waits out the silence.
    private func target(at t: Int64) -> Double {
        if speaking(remoteLoudAt, t) { return TogetherBalance.duckGain(balance) }
        if speaking(selfLoudAt, t) { return TogetherBalance.selfDuckGain(balance) }
        guard let since = silentSince(), t < since + Self.silenceMs else { return 1 }
        return gain
    }

    /// The next moment after `t` at which `target(at:)` may change.
    private func nextChange(after t: Int64) -> Int64 {
        let candidates = [
            remoteLoudAt.map { $0 + Self.holdMs },
            selfLoudAt.map { $0 + Self.holdMs },
            silentSince().map { $0 + Self.silenceMs },
        ].compactMap { $0 }
        return candidates.filter { $0 > t }.min() ?? Int64.max
    }

    private func approach(_ from: Double, to: Double, dtMs: Int64) -> Double {
        let swing = 1 - TogetherBalance.duckGain(balance)
        if to < from {
            return max(to, from - swing / Double(Self.attackMs) * Double(dtMs))
        }
        return min(to, from + swing / Double(Self.releaseMs) * Double(dtMs))
    }
}
