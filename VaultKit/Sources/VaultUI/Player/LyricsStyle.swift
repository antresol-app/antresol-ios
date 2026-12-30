import SwiftUI

/// Lyrics-local look (Apple Music): large bold lines, the active one bright,
/// the rest dimmed and slightly blurred. Colors come from the shared tokens.
enum LyricsStyle {
    static func fade(reduce: Bool) -> Animation? { reduce ? nil : .easeInOut(duration: Tokens.Duration.fade) }
    static let font = Tokens.Typography.pageTitle.bold()
    static let rowSpacing = Tokens.Spacing.s6
    /// The active line rests this far down the view (upper third).
    static let followAnchor: CGFloat = 0.3
    /// The room under the last line, as a share of the view.
    static let tailShare: CGFloat = 0.6
    /// The lines follow the song again this long after a scroll by hand.
    static let pause: Duration = .seconds(4)
    static let inactiveScale: CGFloat = 0.96
    /// An instrumental stretch shorter than this shows no dots.
    static let minGap: Double = 4

    static let scroll = Animation.easeInOut(duration: Tokens.Duration.scroll)
    static let spring = Animation.spring(response: 0.45, dampingFraction: 0.85)

    static func blur(distance: Int) -> CGFloat { CGFloat(min(distance, 4)) * 0.9 }
}

/// A row of the synced list: a sung line, or a «…» for an instrumental gap.
struct LyricsRow: Identifiable, Equatable {
    enum Kind: Equatable { case line(Int), gap(from: Double, to: Double) }
    var id: Int
    var kind: Kind

    /// Empty lines and a long intro become gaps (dots) when long enough.
    static func rows(_ lines: [LRC.Line]) -> [LyricsRow] {
        var out: [LyricsRow] = []
        func add(_ k: Kind) { out.append(LyricsRow(id: out.count, kind: k)) }
        if let f = lines.first, f.time >= LyricsStyle.minGap { add(.gap(from: 0, to: f.time)) }
        for (i, l) in lines.enumerated() {
            if !l.text.isEmpty { add(.line(i)); continue }
            let end = i + 1 < lines.count ? lines[i + 1].time : l.time + 8
            if end - l.time >= LyricsStyle.minGap { add(.gap(from: l.time, to: end)) }
        }
        return out
    }

    /// The row playing at `time`.
    static func activeId(_ rows: [LyricsRow], lines: [LRC.Line], at time: Double) -> Int? {
        activeId(rows, lines: lines, now: LRC.current(lines, at: time), time: time)
    }

    /// The row playing now: the current line, or the gap in progress.
    static func activeId(_ rows: [LyricsRow], lines: [LRC.Line], now: Int?, time: Double) -> Int? {
        for r in rows {
            switch r.kind {
            case .gap(let a, let b) where time >= a && time < b: return r.id
            case .line(let i) where i == now: return r.id
            default: continue
            }
        }
        return nil
    }
}

/// Which row the synced lyrics stand at. A scroll by hand stops the following
/// until `LyricsStyle.pause` after the finger left; then the list goes to the
/// row sung by then.
@MainActor @Observable
final class LyricsFollow {
    private(set) var active: Int?
    /// The row the list was put at when it appeared, until `active` is next reported.
    @ObservationIgnored private var placed: Int?
    @ObservationIgnored private var held = false
    @ObservationIgnored private var resume: Task<Void, Never>?

    var paused: Bool { held || resume != nil }

    func moved(to id: Int?) {
        if id != active { active = id }
    }

    /// The lyrics opened at this row: the view puts the list there itself.
    func place(at id: Int?) {
        placed = id
        moved(to: id)
    }

    /// `active` became `id`: whether the list goes there. Not under a scroll by
    /// hand, and not for the row it was opened at.
    func scrolls(to id: Int?) -> Bool {
        defer { placed = nil }
        return !paused && id != placed
    }

    /// A finger moves the list.
    func hold() {
        stop()
        held = true
    }

    /// The finger left: after the pause `then` gets the row to go to.
    func release(pause: Duration = LyricsStyle.pause, then: @escaping (Int?) -> Void) {
        stop()
        resume = Task {
            try? await Task.sleep(for: pause)
            if Task.isCancelled { return }
            resume = nil
            then(active)
        }
    }

    func stop() {
        held = false
        resume?.cancel()
        resume = nil
    }
}

/// Three dots that fill in over the gap and breathe (still under reduce motion).
struct LyricsDots: View {
    var progress: Double
    var visible: Bool
    var animated: Bool

    var body: some View {
        HStack(spacing: Tokens.Spacing.s2) {
            ForEach(0..<3, id: \.self) { i in
                let lit = progress * 3 > Double(i)
                Circle()
                    .fill(lit ? Tokens.Colors.onMedia : Tokens.Colors.onMedia3)
                    .frame(width: Tokens.Control.dot, height: Tokens.Control.dot)
                    .scaleEffect(animated && visible && lit ? 1.15 : 1)
            }
        }
        .animation(LyricsStyle.fade(reduce: !animated), value: progress > 0.33)
        .animation(LyricsStyle.fade(reduce: !animated), value: progress > 0.66)
        .opacity(visible ? 1 : 0.3)
        .padding(.vertical, Tokens.Spacing.s2)
    }
}
