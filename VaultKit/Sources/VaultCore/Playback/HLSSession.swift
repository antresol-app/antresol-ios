import Foundation

/// The rules of one HLS session as AVPlayer sees it. The server's EVENT
/// playlist starts at `startSec` and grows by 6-second segments; segments
/// far behind are trimmed, and a session idle for 120 s ends.
public struct HLSSession: Sendable, Hashable {
    public var startSec: Double
    public var segmentSec: Double = 6

    /// How far past the transcoded range a seek may land before a restart is
    /// cheaper than waiting for ffmpeg.
    public static let aheadSlack: Double = 30
    /// Paused longer than this, the server (120 s idle timeout) has likely
    /// ended the session: reload instead of resuming.
    public static let maxPause: TimeInterval = 100

    public init(startSec: Double, segmentSec: Double = 6) {
        self.startSec = startSec
        self.segmentSec = segmentSec
    }

    /// The position on the file's timeline of the player's `playerSec`.
    public func absolute(_ playerSec: Double) -> Double {
        startSec + playerSec
    }

    /// A seek to `target` (absolute) needs a new session (`replaceSession`):
    /// before the start, or more than 30 s past the segments written so far.
    public func needsRestart(target: Double, segmentsReady: Int) -> Bool {
        target < startSec - 1 || target > startSec + Double(segmentsReady) * segmentSec + Self.aheadSlack
    }

    public func needsReloadAfterPause(pausedFor: TimeInterval) -> Bool {
        pausedFor > Self.maxPause
    }
}
