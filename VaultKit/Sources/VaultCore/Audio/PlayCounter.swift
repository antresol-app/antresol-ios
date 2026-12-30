import Foundation

/// When a listen counts as a play (web engine.ts PLAY_COUNT_SEC): 30 s
/// heard, or half of a shorter track. Seeks do not count as heard.
public enum PlayCounter {
    public static let seconds: Double = 30

    public static func shouldCount(listenedSec: Double, durationSec: Double) -> Bool {
        let need = durationSec > 0 ? min(seconds, durationSec / 2) : seconds
        return listenedSec >= need
    }
}
