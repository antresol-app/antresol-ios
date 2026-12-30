import Foundation

/// «Таймер сна» choices (web SleepMenu.tsx). VaultUI gives them their labels.
public enum SleepOption: Sendable, Hashable {
    /// 5, 10, 15, 30, 45 or 60.
    case minutes(Int)
    /// «До конца главы»: a book's chapter, or the current track.
    case endOfChapter
    case off

    /// In the menu's order (Apple Podcasts).
    public static let all: [SleepOption] = [.endOfChapter, .minutes(60), .minutes(45), .minutes(30), .minutes(15), .minutes(10), .minutes(5), .off]
}

/// The sleep timer (web sleep.ts): after the minutes, or at the end of the
/// chapter, the sound fades out over 10 s and playback pauses.
public struct SleepTimer: Sendable, Hashable {
    public static let fadeSeconds: TimeInterval = 10

    public let option: SleepOption
    /// `.minutes`: when it fires.
    public let endsAt: Date?

    public init(_ option: SleepOption, now: Date) {
        self.option = option
        if case .minutes(let m) = option {
            endsAt = now.addingTimeInterval(TimeInterval(m) * 60)
        } else {
            endsAt = nil
        }
    }

    /// Seconds until the pause; nil when off (or the chapter's end is not
    /// known). «До конца главы» counts listening time: the distance to the
    /// end divided by the speed.
    public func remaining(now: Date, positionMs: Int64, chapterEndMs: Int64?, rate: Double = 1) -> TimeInterval? {
        switch option {
        case .off:
            return nil
        case .minutes:
            return max(0, (endsAt ?? now).timeIntervalSince(now))
        case .endOfChapter:
            guard let chapterEndMs else { return nil }
            return max(0, Double(chapterEndMs - positionMs) / 1000 / (rate > 0 ? rate : 1))
        }
    }

    /// The volume over the last 10 s: a linear fade to 0.
    public static func fadeVolume(remaining: TimeInterval) -> Float {
        guard remaining < fadeSeconds else { return 1 }
        return Float(max(0, remaining) / fadeSeconds)
    }
}
