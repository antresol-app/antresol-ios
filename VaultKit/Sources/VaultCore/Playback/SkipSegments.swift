import Foundation

/// A skip segment of a file (`POST /api/play` `segments`): the recap, the
/// intro or the credits, in seconds on the file's timeline (the clock of the
/// subtitles: `VideoPlayerController.fileTime`).
public struct PlaySegment: Codable, Sendable, Hashable {
    public enum Kind: String, Codable, Sendable, Hashable {
        case recap, intro, credits
    }

    /// recap | intro | credits; anything else is left alone.
    public var kind: String
    public var startSec: Double
    public var endSec: Double

    public init(kind: String, startSec: Double, endSec: Double) {
        self.kind = kind
        self.startSec = startSec
        self.endSec = endSec
    }

    public init(_ kind: Kind, startSec: Double, endSec: Double) {
        self.init(kind: kind.rawValue, startSec: startSec, endSec: endSec)
    }

    public var known: Kind? { Kind(rawValue: kind) }
}

/// «Пропускать сам»: the profile's choice, kept by the server for every
/// device (`PlaybackPrefs.autoSkip`, `PUT /api/me/playback-prefs/auto-skip`).
/// The recap and the intro are skipped by themselves; at the credits the
/// player goes on to the next episode (or ends the film). Each off by default.
public struct AutoSkip: Codable, Sendable, Hashable {
    public var recap: Bool
    public var intro: Bool
    public var credits: Bool

    public init(recap: Bool = false, intro: Bool = false, credits: Bool = false) {
        self.recap = recap
        self.intro = intro
        self.credits = credits
    }

    enum CodingKeys: String, CodingKey { case recap, intro, credits }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        recap = try c.decodeIfPresent(Bool.self, forKey: .recap) ?? false
        intro = try c.decodeIfPresent(Bool.self, forKey: .intro) ?? false
        credits = try c.decodeIfPresent(Bool.self, forKey: .credits) ?? false
    }

    public func skips(_ kind: PlaySegment.Kind) -> Bool {
        switch kind {
        case .recap: recap
        case .intro: intro
        case .credits: credits
        }
    }

    /// Whether `kind` is on (an unknown kind never is).
    public func isOn(_ kind: String) -> Bool {
        PlaySegment.Kind(rawValue: kind).map(skips) ?? false
    }

    public mutating func set(_ kind: PlaySegment.Kind, _ on: Bool) {
        switch kind {
        case .recap: recap = on
        case .intro: intro = on
        case .credits: credits = on
        }
    }

    /// At least one kind is on (the profile has chosen).
    public var any: Bool { recap || intro || credits }
}

/// The timing rules of the skip pills (web skipSegments.ts).
public enum SkipSegments {
    /// Shorter segments are not offered (a stray chapter mark).
    public static let minSegmentSec: Double = 3
    /// The pill shows this long after playback enters a segment, even with the controls hidden.
    public static let pillAlone: TimeInterval = 8
    /// «Следующая серия» fills over this long of playing, then plays it.
    public static let nextCountdownSec: Double = 10
    /// An automatic skip waits this long of playing, its pill filling, before it jumps.
    public static let autoSkipDelaySec: Double = 2
    /// A gap between two ticks longer than this is a stall, not playback: it
    /// counts for no more than this much toward the countdown.
    public static let maxTickGapSec: Double = 1
    /// Credits ending this long before the file does leave a scene after them: no autoplay.
    public static let postCreditsSec: Double = 20
    /// The note after an automatic skip («Вступление пропущено · Вернуть») stays this long.
    public static let skippedNote: TimeInterval = 6

    /// The segments the player uses: known kinds, at least `minSegmentSec`, in time order.
    public static func usable(_ segs: [PlaySegment]?) -> [PlaySegment] {
        (segs ?? [])
            .filter { $0.known != nil && $0.startSec.isFinite && $0.endSec.isFinite && $0.endSec - $0.startSec >= minSegmentSec }
            .sorted { $0.startSec < $1.startSec }
    }

    /// The segment playback is in at `t` (its last quarter second counts as
    /// out: a seek to its end lands there).
    public static func segment(_ segs: [PlaySegment], at t: Double) -> PlaySegment? {
        segs.first { t >= $0.startSec && t < $0.endSec - 0.25 }
    }

    /// A scene follows the credits: they end well before the file does.
    public static func postCreditsScene(_ credits: PlaySegment, durationSec: Double) -> Bool {
        durationSec > 0 && durationSec - credits.endSec > postCreditsSec
    }

    /// The credits run to the end of the file: skipping them ends it.
    public static func creditsToEnd(_ credits: PlaySegment, durationSec: Double) -> Bool {
        durationSec <= 0 || durationSec - credits.endSec < 1
    }

    /// How far «Следующая серия» has filled (0…1) after `playedSec` of playback
    /// in the credits. Playing time, not file position: a seek forward inside
    /// the credits does not fill it (and a pause or a stall does not either).
    public static func countdown(playedSec: Double) -> Double {
        min(1, max(0, playedSec / nextCountdownSec))
    }

    /// A skip pill shows for `pillAlone` after the segment starts, then only with the controls.
    public static func pillVisible(entered: Date, now: Date, controlsShown: Bool) -> Bool {
        controlsShown || now.timeIntervalSince(entered) < pillAlone
    }
}

/// What a skip pill on screen offers. A `fill` (0…1) counts down to what
/// the pill does by itself.
public enum SkipPill: Sendable, Equatable {
    /// «Пропустить пересказ / вступление»: seeks to the segment's end. It
    /// fills only while it waits to skip by itself.
    case skip(PlaySegment.Kind, to: Double, fill: Double? = nil)
    /// «Следующая серия» beside «Смотреть титры». `fill` when it plays the
    /// next episode by itself; nil with a scene after the credits.
    case next(fill: Double?)
    /// «Пропустить титры» (the last episode, a film): to the credits' end,
    /// or, when they run to the end of the file, as if the file ended.
    case skipCredits(to: Double, endsFile: Bool, fill: Double? = nil)
}

/// What the player does for a pill or by itself.
public enum SkipAction: Sendable, Equatable {
    /// Seek to these seconds of the file.
    case seek(Double)
    /// Play the next episode.
    case next
    /// The file ended (the credits ran to its end and were skipped).
    case end
}

/// «Вступление пропущено · Вернуть» after an automatic skip.
public struct SkipNote: Sendable, Equatable {
    public var kind: PlaySegment.Kind
    /// «Вернуть» seeks here (the segment's start).
    public var back: Double
    public var shownAt: Date

    public init(kind: PlaySegment.Kind, back: Double, shownAt: Date) {
        self.kind = kind
        self.back = back
        self.shownAt = shownAt
    }
}

/// The skip pills of one file (web SkipControls.tsx), pure: the player
/// feeds it the file clock on every tick and acts on what comes back; the
/// chrome asks it what to show. A new file starts a new tracker; the parts
/// of a movie share one (`setPart`), so what was skipped by itself stays
/// decided for the whole file. «Следующая серия» fills with the time the
/// credits have really played, and an automatic skip waits the same way
/// (the tvOS and Android apps count the same).
public struct SkipTracker: Sendable {
    public private(set) var segments: [PlaySegment]
    /// The file's duration, seconds (0: unknown).
    public var durationSec: Double
    /// There is a next episode (and this is its last part).
    public var hasNext: Bool
    /// The part the segments belong to.
    public private(set) var part = 0
    /// «Смотреть титры» was chosen (until the next part or file).
    public private(set) var creditsDismissed = false
    private var note: SkipNote?
    private var entered: (key: String, at: Date)?
    /// Playing time spent in the segment entered: what fills «Следующая серия».
    /// A seek inside the credits moves the position, not this.
    private var playedSec: Double = 0
    /// The tick that last counted as playing (nil after a pause, a stall or a segment change).
    private var lastPlayingTick: Date?
    /// Playing time an automatic skip has waited in the segment entered; nil: none is waiting.
    private var waitedSec: Double?
    /// Segments skipped by themselves once (or taken back): never again in this file.
    private var autoDone: Set<String> = []
    private var nexted = false

    public init(segments: [PlaySegment]? = nil, durationSec: Double = 0, hasNext: Bool = false) {
        self.segments = SkipSegments.usable(segments)
        self.durationSec = durationSec
        self.hasNext = hasNext
    }

    /// The segments of `part` (a session of it started). Another part
    /// starts afresh for «Смотреть титры» (web: until the next part); the
    /// automatic skips stay decided for the whole file.
    public mutating func setPart(_ part: Int, segments segs: [PlaySegment]?, durationSec: Double, hasNext: Bool) {
        if part != self.part {
            self.part = part
            creditsDismissed = false
            entered = nil
            playedSec = 0
            lastPlayingTick = nil
            waitedSec = nil
            nexted = false
        }
        segments = SkipSegments.usable(segs)
        self.durationSec = durationSec
        self.hasNext = hasNext
    }

    public func active(at t: Double) -> PlaySegment? { SkipSegments.segment(segments, at: t) }

    private func segmentKey(_ s: PlaySegment) -> String { "\(part):\(s.kind):\(s.startSec)" }

    /// The file has a usable segment (the «Пропускать сам» menu shows only then).
    public var hasSegments: Bool { !segments.isEmpty }

    /// An automatic skip is waiting: its pill fills.
    public var isCounting: Bool { waitedSec != nil }

    /// The note of an automatic skip while it shows.
    public func note(now: Date) -> SkipNote? {
        guard let note, now.timeIntervalSince(note.shownAt) < SkipSegments.skippedNote else { return nil }
        return note
    }

    /// «Следующая серия» is offered at `t` (the up-next card waits meanwhile).
    public func offersNext(at t: Double) -> Bool {
        hasNext && !creditsDismissed && active(at: t)?.known == .credits
    }

    /// The clock moved (every tick): what the player must do now — an
    /// automatic skip of a recap or an intro, or the credits' automatic way
    /// on (the next episode, or the end of the film or last episode), each
    /// `autoSkipDelaySec` of playing after its segment starts; or the next
    /// episode once the countdown has filled. `playing` is real playback
    /// (not paused, not stalled): only that fills.
    public mutating func advance(time t: Double, now: Date, playing: Bool, autoSkip: AutoSkip) -> SkipAction? {
        if let n = note, now.timeIntervalSince(n.shownAt) >= SkipSegments.skippedNote { note = nil }
        guard let seg = active(at: t), let kind = seg.known else {
            entered = nil
            playedSec = 0
            lastPlayingTick = nil
            waitedSec = nil
            return nil
        }
        let key = segmentKey(seg)
        if entered?.key != key {
            entered = (key, now)
            playedSec = 0
            lastPlayingTick = nil
            waitedSec = nil
        }
        // the time played since the tick before
        let delta = lastPlayingTick.map { min(max(0, now.timeIntervalSince($0)), SkipSegments.maxTickGapSec) } ?? 0
        if playing {
            playedSec += delta
            lastPlayingTick = now
        } else {
            lastPlayingTick = nil
        }
        // a scene after the credits, or «Смотреть титры»: the viewer stays
        let waits = autoSkip.skips(kind) && !autoDone.contains(key)
            && (kind != .credits || (!creditsDismissed && !SkipSegments.postCreditsScene(seg, durationSec: durationSec)))
        if waits {
            // the tick that finds a pause still counts the time up to it
            let waited = waitedSec.map { $0 + delta } ?? 0
            waitedSec = waited
            guard playing, waited >= SkipSegments.autoSkipDelaySec else { return nil }
            waitedSec = nil
            autoDone.insert(key)
            switch kind {
            case .recap, .intro:
                note = SkipNote(kind: kind, back: seg.startSec, shownAt: now)
                return .seek(seg.endSec)
            case .credits:
                guard hasNext else { return .end }
                guard !nexted else { return nil }
                nexted = true
                return .next
            }
        }
        waitedSec = nil
        if case let .next(fill?) = pill(time: t, now: now, controlsShown: true), fill >= 1, !nexted {
            nexted = true
            return .next
        }
        return nil
    }

    /// How far a waiting automatic skip has filled at `now`: between two ticks too.
    private func waitFill(now: Date) -> Double? {
        guard let waitedSec else { return nil }
        let since = lastPlayingTick.map { min(max(0, now.timeIntervalSince($0)), SkipSegments.maxTickGapSec) } ?? 0
        return min(1, (waitedSec + since) / SkipSegments.autoSkipDelaySec)
    }

    /// The pill to show at `t` (nil: none).
    public func pill(time t: Double, now: Date, controlsShown: Bool) -> SkipPill? {
        guard let seg = active(at: t), let kind = seg.known else { return nil }
        let key = segmentKey(seg)
        // not yet seen by `advance`: it has just been entered
        let mine = entered?.key == key ? entered : nil
        // a waiting automatic skip shows whatever the time
        let wait = mine == nil ? nil : waitFill(now: now)
        let alone = wait != nil || SkipSegments.pillVisible(entered: mine?.at ?? now, now: now, controlsShown: controlsShown)
        switch kind {
        case .recap, .intro:
            return alone ? .skip(kind, to: seg.endSec, fill: wait) : nil
        case .credits:
            if hasNext {
                guard !creditsDismissed else { return nil }
                if let wait { return .next(fill: wait) }
                guard !SkipSegments.postCreditsScene(seg, durationSec: durationSec) else { return .next(fill: nil) }
                // just entered, not yet seen by `advance`: nothing has played in it
                return .next(fill: mine == nil ? 0 : SkipSegments.countdown(playedSec: playedSec))
            }
            return alone ? .skipCredits(to: seg.endSec, endsFile: SkipSegments.creditsToEnd(seg, durationSec: durationSec), fill: wait) : nil
        }
    }

    /// A tap on the pill: what the player does (nil: «Следующая серия» was already taken).
    public mutating func activate(_ pill: SkipPill) -> SkipAction? {
        // a tap while it waits is that segment's skip: it does not skip by itself again
        if waitedSec != nil, let key = entered?.key {
            autoDone.insert(key)
            waitedSec = nil
        }
        switch pill {
        case let .skip(_, to, _): return .seek(to)
        case .next:
            guard !nexted else { return nil }
            nexted = true
            return .next
        case let .skipCredits(to, endsFile, _): return endsFile ? .end : .seek(to)
        }
    }

    /// «Смотреть титры».
    public mutating func dismissCredits() {
        creditsDismissed = true
        waitedSec = nil
    }

    /// «Вернуть»: where to seek back to (the segment is not skipped again).
    public mutating func undo() -> Double? {
        defer { note = nil }
        return note?.back
    }
}
