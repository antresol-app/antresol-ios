import SwiftUI
import VaultCore

/// LRC lyrics (web lrc.ts): «[mm:ss.xx]line» tags, several per line, and
/// an optional «[offset:±ms]». Plain text has no lines with times.
enum LRC {
    struct Line: Equatable {
        var time: Double
        var text: String
    }

    /// Lines by time, or nil for plain lyrics.
    static func parse(_ text: String) -> [Line]? {
        var out: [Line] = []
        // the offset counts wherever it stands (web lrc.ts)
        var shift = 0.0
        if let m = text.firstMatch(of: /(?m)^\s*\[offset:\s*([+-]?\d+)\s*\]\s*$/) { shift = (Double(m.1) ?? 0) / 1000 }
        let tag = /^\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]/
        for raw in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            var rest = Substring(raw.trimmingCharacters(in: .whitespaces))
            var times: [Double] = []
            while let m = rest.prefixMatch(of: tag) {
                let frac = m.3.map { (Double($0) ?? 0) / pow(10, Double($0.count)) } ?? 0
                times.append((Double(m.1) ?? 0) * 60 + (Double(m.2) ?? 0) + frac)
                rest = rest[m.range.upperBound...]
            }
            let line = rest.trimmingCharacters(in: .whitespaces)
            for t in times { out.append(Line(time: max(0, t - shift), text: line)) }
        }
        return out.isEmpty ? nil : out.sorted { $0.time < $1.time }
    }

    /// The line sung at `time` (nil before the first); `offsetMs` is the
    /// track's correction (positive: the lines later).
    static func current(_ lines: [Line], at time: Double, offsetMs: Int = 0) -> Int? {
        let at = time - Double(offsetMs) / 1000
        return lines.lastIndex { $0.time <= at }
    }

    /// The lines with the track's correction added (positive: later; on
    /// top of the LRC's own «[offset:]», already in the times), never
    /// before 0 (web lrc.ts shiftLines).
    static func shifted(_ lines: [Line], offsetMs: Int) -> [Line] {
        guard offsetMs != 0 else { return lines }
        return lines.map { Line(time: max(0, (($0.time * 1000).rounded() + Double(offsetMs)) / 1000), text: $0.text) }
    }

    /// One «Раньше» / «Позже» press, ms (web OFFSET_STEP_MS).
    static let offsetStepMs = 250
    /// The server keeps the correction within ±10 s.
    static let offsetMaxMs = 10_000

    /// `ms` kept within ±offsetMaxMs (a stored value off the step stays
    /// as it is; the buttons step from it).
    static func clampOffset(_ ms: Int) -> Int {
        max(-offsetMaxMs, min(offsetMaxMs, ms))
    }
}

/// The track's lyrics offset as the view edits it: shown at once, sent a
/// moment after the last press (`saveDelay`), put back to what the server
/// has when the save fails (web LyricsView.tsx OffsetControl).
struct LyricsOffsetEditor: Equatable {
    /// What the lines follow now.
    var value = 0
    /// What the server has.
    var saved = 0

    static let saveDelay: Duration = .milliseconds(800)

    init(stored: Int = 0) {
        value = LRC.clampOffset(stored)
        saved = value
    }

    /// A change waits to be sent.
    var pending: Bool { value != saved }

    /// «Раньше» (-1) / «Позже» (+1); false at the bound.
    @discardableResult mutating func step(_ direction: Int) -> Bool { set(value + direction * LRC.offsetStepMs) }

    /// «Сбросить»; false when already zero.
    @discardableResult mutating func reset() -> Bool { set(0) }

    @discardableResult mutating func set(_ ms: Int) -> Bool {
        let next = LRC.clampOffset(ms)
        guard next != value else { return false }
        value = next
        return true
    }

    /// The server stored `ms` for the value sent (`sent`); a newer press
    /// since then is kept.
    mutating func stored(_ ms: Int, sent: Int) {
        saved = ms
        if value == sent { value = ms }
    }

    /// The save of `sent` failed: back to what the server has, unless
    /// pressed again since.
    mutating func failed(sent: Int) {
        if value == sent { value = saved }
    }
}

/// «Текст песни» in place of the cover (Apple Music): synced lines follow
/// the song (the current one bright, a tap seeks there); plain text reads
/// as paragraphs; «Текста нет» otherwise.
struct LyricsView: View {
    var trackId: Int64
    var api: APIClient?
    /// The player's time. Read by the leaves that follow it, not by this view: a tick does not rebuild the lines.
    var clock: () -> Double
    var onSeek: (Double) -> Void
    /// «Раньше» / «Позже» under synced lyrics (adult profiles, not kids).
    var canAdjust = false
    @State private var state: LoadState = .loading
    @State private var offset = LyricsOffsetEditor()
    /// The track `offset` belongs to (trackId moves on before a reload).
    @State private var offsetTrack: Int64 = 0
    @State private var saveTask: Task<Void, Never>?

    enum LoadState: Equatable {
        case loading, none, failed(String), plain(String), synced([LRC.Line])
    }

    var body: some View {
        Group {
            switch state {
            case .loading:
                LoadingView(label: L10n.loading, color: Tokens.Colors.onMedia)
            case .none:
                note(L10n.noLyrics)
            case .failed(let m):
                note(m)
            case .plain(let text):
                ScrollView {
                    Text(text)
                        .font(Tokens.Typography.pageSubtitle.bold())
                        .foregroundStyle(Tokens.Colors.onMedia)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, Tokens.Spacing.s4)
                }
                .scrollIndicators(.hidden)
                .pullDownToClose()
            case .synced(let lines):
                let shifted = LRC.shifted(lines, offsetMs: offset.value)
                VStack(spacing: 0) {
                    SyncedLyrics(lines: shifted, rows: LyricsRow.rows(shifted), clock: clock, onSeek: onSeek)
                    if canAdjust { offsetControl }
                }
            }
        }
        .accessibilityLabel(L10n.lyrics)
        .task(id: trackId) { await load() }
        .onDisappear { flushOffset() }
    }

    /// «Раньше» · «Текст: +0,50 с» · «Позже» · reset (when not zero).
    private var offsetControl: some View {
        HStack(spacing: Tokens.Spacing.s2) {
            offsetButton(systemImage: "chevron.left", title: L10n.lyricsEarlier, label: L10n.lyricsEarlierAria(LRC.offsetStepMs), leading: true) {
                change { $0.step(-1) }
            }
            if offset.value != 0 {
                Text(L10n.lyricsOffsetValue(offset.value))
                    .font(Tokens.Typography.buttonSmall)
                    .monospacedDigit()
                    .foregroundStyle(Tokens.Colors.onMedia2)
                    .lineLimit(1)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            offsetButton(systemImage: "chevron.right", title: L10n.lyricsLater, label: L10n.lyricsLaterAria(LRC.offsetStepMs), leading: false) {
                change { $0.step(1) }
            }
            if offset.value != 0 {
                Button { change { $0.reset() } } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .foregroundStyle(Tokens.Colors.onMedia2)
                }
                .menuButtonStyle(.player)
                .accessibilityLabel(L10n.lyricsOffsetReset)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Tokens.Spacing.s2)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.lyricsOffsetGroup)
    }

    private func offsetButton(systemImage: String, title: String, label: String, leading: Bool,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: Tokens.Spacing.s1) {
                if leading { Image(systemName: systemImage) }
                Text(title)
                if !leading { Image(systemName: systemImage) }
            }
            .foregroundStyle(Tokens.Colors.onMedia2)
        }
        .menuButtonStyle(.player)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(offset.value == 0 ? "" : L10n.lyricsOffsetValue(offset.value))
    }

    /// Applies a press at once and sends it `saveDelay` after the last one.
    private func change(_ edit: (inout LyricsOffsetEditor) -> Bool) {
        guard edit(&offset) else { return }
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: LyricsOffsetEditor.saveDelay)
            guard !Task.isCancelled else { return }
            await save()
        }
    }

    /// The change still waiting goes out when the view goes away.
    private func flushOffset() {
        saveTask?.cancel()
        saveTask = nil
        guard offset.pending, offsetTrack != 0, let api else { return }
        let (id, ms) = (offsetTrack, offset.value)
        Task { _ = try? await api.setLyricsOffset(trackId: id, offsetMs: ms) }
    }

    private func save() async {
        guard offset.pending, offsetTrack != 0, let api else { return }
        let (id, sent) = (offsetTrack, offset.value)
        do {
            let ms = try await api.setLyricsOffset(trackId: id, offsetMs: sent) ?? sent
            if offsetTrack == id { offset.stored(ms, sent: sent) }
        } catch {
            if offsetTrack == id { offset.failed(sent: sent) }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(Tokens.Typography.body)
            .foregroundStyle(Tokens.Colors.onMedia2)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func load() async {
        flushOffset()
        state = .loading
        offset = LyricsOffsetEditor()
        offsetTrack = 0
        guard let api else { state = .none; return }
        do {
            let l = try await api.lyrics(trackId: trackId)
            let text = l.lyrics.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty {
                state = .none
            } else if l.synced, let lines = LRC.parse(text) {
                offset = LyricsOffsetEditor(stored: l.offsetMs)
                offsetTrack = trackId
                state = .synced(lines)
            } else {
                state = .plain(text)
            }
        } catch is CancellationError {
        } catch {
            state = .failed((error as? APIError)?.message ?? L10n.lyricsFailed)
        }
    }
}

/// Synced lines that follow the song: the row sung now is bright and stands in
/// the upper third. A scroll by hand stops that for a moment (`LyricsFollow`).
private struct SyncedLyrics: View {
    var lines: [LRC.Line]
    var rows: [LyricsRow]
    var clock: () -> Double
    var onSeek: (Double) -> Void
    @State private var follow = LyricsFollow()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        GeometryReader { geo in
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: LyricsStyle.rowSpacing) {
                        ForEach(rows) { rowView($0) }
                    }
                    .padding(.top, geo.size.height * LyricsStyle.followAnchor)
                    .padding(.bottom, geo.size.height * LyricsStyle.tailShare)
                }
                .scrollIndicators(.hidden)
                .pullDownToClose()
                .onScrollPhaseChange { old, phase in
                    if phase == .interacting {
                        follow.hold()
                    } else if old == .interacting {
                        follow.release { scroll(proxy, to: $0) }
                    }
                }
                .onChange(of: follow.active) { _, id in
                    if follow.scrolls(to: id) { scroll(proxy, to: id) }
                }
                .onAppear {
                    // the row is bright from the start: no spring on opening
                    var opening = Transaction()
                    opening.disablesAnimations = true
                    withTransaction(opening) {
                        follow.place(at: LyricsRow.activeId(rows, lines: lines, at: clock()))
                    }
                    scroll(proxy, to: follow.active, animated: false)
                }
                .onDisappear { follow.stop() }
                .background { LyricsClock(lines: lines, rows: rows, clock: clock, follow: follow) }
            }
        }
    }

    private func scroll(_ proxy: ScrollViewProxy, to id: Int?, animated: Bool = true) {
        guard let id else { return }
        let anchor = UnitPoint(x: 0.5, y: LyricsStyle.followAnchor)
        if animated {
            Motion.run(LyricsStyle.scroll, reduce: reduceMotion) { proxy.scrollTo(id, anchor: anchor) }
        } else {
            proxy.scrollTo(id, anchor: anchor)
        }
    }

    private func rowView(_ row: LyricsRow) -> some View {
        let isActive = row.id == follow.active
        let distance = follow.active.map { abs(row.id - $0) } ?? 4
        let blur = (reduceMotion || reduceTransparency || isActive) ? 0 : LyricsStyle.blur(distance: distance)
        let dim = reduceTransparency ? Tokens.Colors.onMedia2 : Tokens.Colors.onMedia3
        return Group {
            switch row.kind {
            case .line(let i):
                Button { onSeek(lines[i].time) } label: {
                    Text(lines[i].text)
                        .font(LyricsStyle.font)
                        .foregroundStyle(isActive ? Tokens.Colors.onMedia : dim)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            case .gap(let from, let to):
                LyricsGap(from: from, to: to, visible: isActive, clock: clock)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityHidden(true)
            }
        }
        .scaleEffect(reduceMotion || isActive ? 1 : LyricsStyle.inactiveScale, anchor: .leading)
        .blur(radius: blur)
        .motion(LyricsStyle.spring, value: isActive)
        .id(row.id)
    }
}

/// Follows the player's clock for the lines: it names a row only when it changes.
private struct LyricsClock: View {
    var lines: [LRC.Line]
    var rows: [LyricsRow]
    var clock: () -> Double
    var follow: LyricsFollow

    var body: some View {
        let id = LyricsRow.activeId(rows, lines: lines, at: clock())
        Color.clear
            .onChange(of: id) { _, id in follow.moved(to: id) }
            .accessibilityHidden(true)
    }
}

/// An instrumental gap's dots: they alone follow the clock.
private struct LyricsGap: View {
    var from: Double
    var to: Double
    var visible: Bool
    var clock: () -> Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        LyricsDots(progress: min(1, max(0, (clock() - from) / max(0.1, to - from))), visible: visible, animated: !reduceMotion)
    }
}
