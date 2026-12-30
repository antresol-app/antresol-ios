import Foundation

/// A position the player wants saved (web useProgress.ts).
public struct ProgressEvent: Sendable, Hashable {
    /// On the whole timeline.
    public var positionMs: Int64
    public var durationMs: Int64
    /// Device time of the moment it describes.
    public var at: Date
    /// The player is closing (or the video ended): nothing follows.
    public var isFinal: Bool
    /// Played since the previous event (player time advancing while
    /// playing; seeks and pauses left out), and since when (nil: nothing).
    public var playedMs: Int64
    public var playedFrom: Date?

    public init(positionMs: Int64, durationMs: Int64, at: Date, isFinal: Bool, playedMs: Int64 = 0, playedFrom: Date? = nil) {
        self.positionMs = positionMs
        self.durationMs = durationMs
        self.at = at
        self.isFinal = isFinal
        self.playedMs = playedMs
        self.playedFrom = playedFrom
    }
}

/// When the video player saves its position. Pure: the player feeds it the
/// clock and the position, and hands every event to
/// `ProgressSync.report(_:itemId:userId:api:)` (record, then flush).
///
/// - Every 10 s while playing, when the position moved at least 0.5 s.
/// - On pause and when the app goes to the background, when it moved.
/// - On close: the final position. At the end: the duration.
/// - After the final event nothing is emitted, so a late save can never
///   overwrite it.
/// - Every event carries the time played since the previous one, measured
///   between the calls while playing: the position's advance, at most
///   `maxRate` × the clock's (a seek forward counts that much, a seek back
///   or a pause nothing).
public struct ProgressReporter: Sendable {
    public static let interval: TimeInterval = 10
    public static let minimumMove: Double = 0.5

    public let durationSec: Double
    /// Seconds between two beats while playing (a stream an addon serves
    /// names its own pace).
    public let interval: TimeInterval
    /// A jump to another profile's place that is only being looked at: the
    /// position saved meanwhile is this profile's own (`FamilyHold`).
    public var hold: FamilyHold?
    /// The fastest playback speed (video 2×, audiobooks 3×: book time).
    public let maxRate: Double
    private var lastPositionMs: Int64?
    private var nextTick: Date?
    private var done = false
    /// The last call while playing, and what was played since the last event.
    private var sample: (ms: Int64, at: Date)?
    private var playedMs: Int64 = 0
    private var playedFrom: Date?

    public init(durationSec: Double, interval: TimeInterval = ProgressReporter.interval, maxRate: Double = 2) {
        self.durationSec = durationSec
        self.interval = interval
        self.maxRate = maxRate
    }

    /// Call it often (e.g. every second); it emits on a 10-second beat that
    /// starts when playback starts, like the web's interval.
    public mutating func tick(positionSec: Double, playing: Bool, now: Date) -> ProgressEvent? {
        guard !done else { return nil }
        measure(positionSec: positionSec, now: now, playing: playing)
        guard playing else {
            nextTick = nil
            return nil
        }
        guard let due = nextTick else {
            nextTick = now.addingTimeInterval(interval)
            return nil
        }
        guard now >= due else { return nil }
        nextTick = now.addingTimeInterval(interval)
        return emit(positionSec: positionSec, now: now, final: false)
    }

    public mutating func pause(positionSec: Double, now: Date) -> ProgressEvent? {
        guard !done else { return nil }
        measure(positionSec: positionSec, now: now, playing: false)
        nextTick = nil
        return emit(positionSec: positionSec, now: now, final: false)
    }

    public mutating func background(positionSec: Double, now: Date) -> ProgressEvent? {
        pause(positionSec: positionSec, now: now)
    }

    public mutating func close(positionSec: Double, now: Date) -> ProgressEvent? {
        guard !done else { return nil }
        measure(positionSec: positionSec, now: now, playing: false)
        done = true
        return emit(positionSec: positionSec, now: now, final: true)
    }

    public mutating func finished(now: Date) -> ProgressEvent? {
        guard !done else { return nil }
        measure(positionSec: durationSec, now: now, playing: false)
        done = true
        return emit(positionSec: durationSec, now: now, final: true, held: false)
    }

    private var durationMs: Int64 { Int64((durationSec * 1000).rounded()) }

    /// Adds what was played since the last call while playing (the call
    /// that ends playing, a pause, counts up to its position too).
    private mutating func measure(positionSec: Double, now: Date, playing: Bool) {
        guard positionSec.isFinite else { return }
        let ms = Int64((positionSec * 1000).rounded())
        if let s = sample {
            let advance = ms - s.ms
            let elapsed = now.timeIntervalSince(s.at)
            if advance > 0, elapsed > 0 {
                let add = min(advance, Int64(elapsed * 1000 * maxRate))
                if add > 0 {
                    if playedFrom == nil { playedFrom = s.at }
                    playedMs += add
                }
            }
        }
        sample = playing ? (ms, now) : nil
    }

    private mutating func emit(positionSec at: Double, now: Date, final: Bool, held: Bool = true) -> ProgressEvent? {
        var positionSec = at
        if held, let h = hold {
            let keep = h.position(at: at)
            positionSec = keep.pos
            if keep.release { hold = nil }
        }
        let duration = durationMs
        guard duration > 0, positionSec.isFinite, positionSec > 0 else { return nil }
        let ms = min(Int64((positionSec * 1000).rounded()), duration)
        if !final, let last = lastPositionMs, abs(ms - last) < Int64(Self.minimumMove * 1000) { return nil }
        lastPositionMs = ms
        let event = ProgressEvent(positionMs: ms, durationMs: duration, at: now, isFinal: final,
                                  playedMs: playedMs, playedFrom: playedFrom)
        playedMs = 0
        playedFrom = nil
        return event
    }
}
