import Foundation

/// A reader's position: the locator and the fraction of the book read.
public struct ReadingPosition: Sendable, Hashable {
    public var locator: String
    public var fraction: Double

    public init(locator: String, fraction: Double) {
        self.locator = locator
        self.fraction = fraction
    }
}

/// What the reader shows about saving.
public enum ProgressPolicyEvent: Sendable, Equatable {
    /// Two saves in a row failed: «Позиция не сохранена — нет связи».
    case saveFailed
    /// A save went through after `saveFailed`: the note goes away.
    case saveRecovered
}

/// When a book reader saves its position (web useReadingProgress.ts): opening
/// a book is not reading it, so the open position is never saved; a move is
/// saved 2 s after the last move; going to the background or closing saves a
/// pending move at once. Pure: the caller passes the time and does the saving
/// (ProgressSync.record, then flush).
public struct ReadingProgressPolicy: Sendable {
    public static let debounce: TimeInterval = 2
    public static let failuresBeforeNote = 2

    /// Where the reader is.
    public private(set) var current: ReadingPosition?
    /// A move not saved yet, and when it is due.
    public private(set) var pending: ReadingPosition?
    public private(set) var nextDue: Date?
    /// The note is up (two failures, no success since).
    public private(set) var failing = false
    private var failures = 0

    public init() {}

    /// The book opened at `position` (no save).
    public mutating func opened(_ position: ReadingPosition) {
        current = position
    }

    /// The reader moved: saved `debounce` seconds after the last move.
    public mutating func moved(_ position: ReadingPosition, now: Date) {
        current = position
        pending = position
        nextDue = now.addingTimeInterval(Self.debounce)
    }

    /// The pending move once its debounce has passed (it is then taken).
    public mutating func due(now: Date) -> ReadingPosition? {
        guard let due = nextDue, now >= due else { return nil }
        return take()
    }

    /// Background or close: the pending move at once, if any.
    public mutating func flush(now: Date) -> ReadingPosition? {
        take()
    }

    /// The outcome of a save.
    public mutating func saved(ok: Bool) -> ProgressPolicyEvent? {
        if ok {
            failures = 0
            guard failing else { return nil }
            failing = false
            return .saveRecovered
        }
        failures += 1
        guard failures >= Self.failuresBeforeNote, !failing else { return nil }
        failing = true
        return .saveFailed
    }

    private mutating func take() -> ReadingPosition? {
        defer {
            pending = nil
            nextDue = nil
        }
        return pending
    }
}
