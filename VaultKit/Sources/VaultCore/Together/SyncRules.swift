import Foundation

// The rules every client follows to keep one title in step: where the shared position is now, and how a
// client that is off it catches up. The numbers are the same on the web, on Android and here. Positions are
// seconds (Double), times are milliseconds (Int64).

/// What a client does to follow the shared position.
public enum TogetherCorrection: Sendable, Hashable {
    /// Nothing to do (and a speed nudge in force ends: see `TogetherSync.correction`).
    case none
    /// Play at `rate` (0.95 or 1.05) until the position matches.
    case rate(Double)
    /// Jump to `to`, seconds in the title.
    case seek(to: Double)
}

public enum TogetherSync {
    /// Drift under this (seconds) is left alone.
    public static let ignoreDriftSec = 0.15
    /// Drift over this (seconds) is a seek; from `ignoreDriftSec` up to it the speed is nudged.
    public static let seekDriftSec = 2.0
    /// A speed nudge ends when the drift is under this (seconds).
    public static let releaseDriftSec = 0.05
    /// The speed of a client that is ahead of the shared position.
    public static let rateSlow = 0.95
    /// The speed of a client that is behind it.
    public static let rateFast = 1.05
    /// Somebody buffering for longer than this (seconds) pauses everyone, with «Ждём <имя>…».
    public static let bufferWaitSec = 1.0
    /// «Начать без него» shows after this (milliseconds) of waiting.
    public static let startWithoutMs: Int64 = 20_000

    /// Where the title should be now, in seconds: the state's `position`, moved on by the time since `atMs` at
    /// `rate` when it plays. `nowServerMs` is the server's clock (this device's plus the offset of
    /// `estimateOffset`); a clock that is a little behind the state's moment adds nothing, and a title never
    /// starts before its start.
    public static func expectedPosition(_ s: TogetherState, nowServerMs: Int64) -> Double {
        if !s.playing { return max(0, s.position) }
        let elapsedSec = Double(max(0, nowServerMs - s.atMs)) / 1000
        return max(0, s.position + elapsedSec * s.rate)
    }

    /// What to do when this client is at `local` seconds and should be at `expected`: nothing when the drift is
    /// under 150 ms; a speed of 0.95 (ahead) or 1.05 (behind) from 150 ms to 2 s (both inclusive); a seek to
    /// `expected` over 2 s.
    ///
    /// Stateless, so a nudge that was begun ends only when the caller says it is in force with `rateActive`: it
    /// then goes on while the drift is 50 ms or more (not only 150 ms) and `.none` means the speed goes back
    /// to 1.0.
    public static func correction(local: Double, expected: Double, rateActive: Bool = false) -> TogetherCorrection {
        let drift = local - expected
        let size = abs(drift)
        if size > seekDriftSec { return .seek(to: expected) }
        let floor = rateActive ? releaseDriftSec : ignoreDriftSec
        if size < floor { return .none }
        return .rate(drift > 0 ? rateSlow : rateFast)
    }

    /// The offset of the server's clock from this device's, in milliseconds (add it to this device's time to
    /// get the server's): the median over `samples` of `serverMs - (sentMs + recvMs) / 2`, so a slow round
    /// trip or two do not move it. 0 without samples.
    public static func estimateOffset(_ samples: [ClockSample]) -> Double {
        if samples.isEmpty { return 0 }
        let offsets = samples.map { Double($0.serverMs) - Double($0.sentMs + $0.recvMs) / 2 }.sorted()
        let mid = offsets.count / 2
        return offsets.count % 2 == 1 ? offsets[mid] : (offsets[mid - 1] + offsets[mid]) / 2
    }
}
