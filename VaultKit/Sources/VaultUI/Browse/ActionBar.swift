import SwiftUI
import VaultCore

/// What the item page's action row says and allows (web ActionBar.tsx): the
/// main «Смотреть» / «Продолжить с 12:34» / «Смотреть С1, Э3» button and the
/// state of «Хочу посмотреть», «Отметить как …» and «На это устройство».
struct ActionBarState: Equatable {
    /// The server's «watched» threshold (progress.finishedPercent).
    static let finished = 0.92

    var item: ItemDetail
    var offline: Bool
    /// A Family member's own mark to go back to («Вернуться к своей отметке»); nil for anyone else.
    var own: OwnMarkReturn? = nil
    /// Where the profile is now in an addon's title the library lacks (`x/app/own` → `current`).
    var ownCurrent: AddonPlace? = nil

    /// The Family whose watching the profile's place here is, when the page offers an own mark.
    var family: String? { own?.family }

    /// The second button: «Вернуться к своей отметке С1, Э2 0:43»; nil without a mark.
    var ownLabel: String? { own.map { L10n.backToMyMark($0.place) } }

    /// The ways' main button of a title the library lacks: «Продолжить с 12:00 · Семья» at the Family's place, else «Смотреть».
    var wayLabel: String {
        guard let family, let current = ownCurrent else { return L10n.watch }
        if current.episode > 0 {
            return L10n.viaFamily(L10n.playEpisode(resume: true, code: L10n.episodeCode(season: current.season, episode: current.episode)),
                                  family: family)
        }
        guard current.positionMs > 0 else { return L10n.watch }
        return L10n.viaFamily(L10n.resumeFrom(L10n.clock(Double(current.positionMs) / 1000)), family: family)
    }

    var isShow: Bool { item.kind == "series" || item.kind == "season" }

    /// The episode «Смотреть» starts on a series page.
    var episode: Episode? {
        guard isShow else { return nil }
        if let next = item.next { return next }
        let all = item.seasons.flatMap(\.episodes)
        let regular = all.filter { $0.seasonNo > 0 }
        return regular.first { !$0.watched } ?? regular.first ?? all.first
    }

    /// Seconds of the whole film (all parts) or of the episode.
    var totalSeconds: Double {
        if isShow { return Double(episode?.durationMs ?? 0) / 1000 }
        let files = Self.playbackParts(item.files).reduce(0.0) { $0 + Double($1.durationMs ?? 0) / 1000 }
        return files > 0 ? files : Double((item.runtime ?? 0) * 60)
    }

    var progress: Double { isShow ? (episode?.progress ?? 0) : item.progress }

    /// The resume point in seconds, or 0 to start from the beginning (web timeline.ts resumeSec).
    var resumeSeconds: Double {
        let total = totalSeconds
        guard progress > 0, progress < Self.finished, total > 0 else { return 0 }
        let t = progress * total
        return t < 10 ? 0 : t.rounded(.down)
    }

    var watched: Bool {
        isShow
            ? !item.seasons.isEmpty && item.seasons.allSatisfy { $0.episodes.allSatisfy(\.watched) }
            : item.progress >= Self.finished
    }

    var playLabel: String {
        if isShow, let ep = episode {
            let label = L10n.playEpisode(resume: resumeSeconds > 0, code: EpisodeText.code(ep))
            // a Family member's place is the Family's: the button names it («Продолжить С1, Э5 · Семья»)
            if let family, resumeSeconds > 0 { return L10n.viaFamily(label, family: family) }
            return label
        }
        guard resumeSeconds > 0 else { return L10n.watch }
        if let family { return L10n.viaFamily(L10n.resumeFrom(L10n.clock(resumeSeconds)), family: family) }
        // «Продолжить · осталось 40 мин» (the TV app), else «Продолжить с 12:34»
        let left = L10n.humanMinutes((totalSeconds - resumeSeconds) / 60)
        return left.isEmpty ? L10n.resumeFrom(L10n.clock(resumeSeconds)) : L10n.resumeLeft(left)
    }

    /// The pill's own words: «Продолжить» / «Смотреть» for a film (the time
    /// left goes under the row), «Продолжить С1, Э3» for a series.
    /// A Family member's movie keeps the Family on the pill in its short form, «Продолжить · Семья» (the time
    /// goes to the line under the row, `remaining`): «Продолжить с 12:00 · Семья» does not fit beside «+» and «…»
    /// on a phone, and the attribution must never drop.
    var pillLabel: String {
        if isShow { return playLabel }
        if let family, resumeSeconds > 0 { return L10n.viaFamily(L10n.resume, family: family) }
        return resumeSeconds > 0 ? L10n.resume : L10n.watch
    }

    /// The pill's fallback where the long one does not fit on a line
    /// («Продолжить» for «Продолжить · осталось 1 ч 40 мин», «Смотреть» for
    /// «Смотреть С1, Э2» beside «Трейлер» on a narrow phone; the episode
    /// list marks it «Далее» and VoiceOver still reads the long one).
    var shortPlayLabel: String {
        // the Family's place stays named: «Продолжить · Семья»
        if let family, resumeSeconds > 0 { return L10n.viaFamily(L10n.resume, family: family) }
        if isShow, episode != nil { return resumeSeconds > 0 ? L10n.resume : L10n.watch }
        guard resumeSeconds > 0 else { return playLabel }
        return L10n.resume
    }

    /// The id the player opens: the episode for a series.
    var playTarget: Int64 { episode?.id ?? item.id }

    /// «Осталось 1 ч 24 мин», or nil.
    var remaining: String? {
        let total = totalSeconds, resume = resumeSeconds
        guard resume > 0, total > 0 else { return nil }
        let text = L10n.humanMinutes((total - resume) / 60)
        guard !text.isEmpty else { return nil }
        // a Family member's movie: the pill is «Продолжить · Семья», so the place it resumes at is said here
        if family != nil, !isShow { return L10n.clock(resume) + " · " + L10n.remaining(text) }
        return L10n.remaining(text)
    }

    /// A series page's pill while its episode is under way: the time left beside
    /// a small bar in the white capsule («▶ ▬── 32 мин», the TV app), with the
    /// Family's name when the place is the Family's. nil: the pill has words
    /// («Смотреть С1, Э1»), and a film keeps its line under the row (`remaining`).
    var progressPillTitle: String? {
        guard isShow, resumeSeconds > 0 else { return nil }
        let left = L10n.humanMinutes((totalSeconds - resumeSeconds) / 60)
        guard !left.isEmpty else { return nil }
        return family.map { L10n.viaFamily(left, family: $0) } ?? left
    }

    /// The line under the row: a film's time left (a series says it in its pill).
    var remainingLine: String? { progressPillTitle == nil ? remaining : nil }

    /// The current episode under the row of a series page: «С1, Э2 · Пилот» and its story.
    var episodeLead: String? {
        guard isShow, let ep = episode else { return nil }
        return EpisodeText.code(ep) + " · " + EpisodeText.title(ep)
    }

    var watchedLabel: String { watched ? L10n.markUnwatched : L10n.markWatched }
    var showsPlay: Bool { item.actions.play }
    var showsWatchlist: Bool { item.id > 0 }
    /// «…» is the library item's: a title the library lacks has nothing in it.
    var showsMore: Bool { item.id > 0 }
    /// A movie or an episode (a series page has no single file to save).
    var showsToDevice: Bool { item.actions.toDevice && !isShow }
    var showsFromStart: Bool { resumeSeconds > 0 }
    /// Both write to the server.
    var watchedDisabled: Bool { offline }
    var watchlistDisabled: Bool { offline }

    /// The files that play (VaultCore `PlaybackParts`: numbered parts in
    /// order, Latin and Russian words; otherwise the first version).
    static func playbackParts(_ files: [MediaFile]) -> [MediaFile] {
        PlaybackParts.select(files)
    }
}

/// The action row of the item page, as in the TV app: ONE row — the
/// «Смотреть» / «Продолжить» pill (one line, never cut) and at most two
/// round buttons, «+» («Хочу посмотреть») and «…» — then, for a film in
/// progress, a thin bar with «Осталось 1 ч 36 мин» under it. A series under
/// way has the bar and the time left inside its pill («▶ ▬── 32 мин»). «…» holds the rest: the trailers, the addons' ways
/// (to watch and to keep), saving to the device, «Смотреть сначала» and
/// «Отметить как просмотренное». A title the library lacks has the split
/// «Смотреть ▾» of its ways instead of the pill. A leaf composite (snapshot
/// `app-c-action-bar`).
struct ActionBar: View {
    var state: ActionBarState
    var inWatchlist: Bool
    var busy = false
    var problem: String?
    var onPlay: (_ fromStart: Bool) -> Void = { _ in }
    var onToggleWatchlist: () -> Void = {}
    var onToggleWatched: () -> Void = {}
    /// «На это устройство»: where the save stands, with no progress in it
    /// (`DownloadCenter.phase(for:)`): the «…» menu is rebuilt by every change
    /// of what it reads, and a download changes its progress every second.
    var saveState: SaveState = .none
    var appliedQuality: QualityInfo?
    var onSaveAction: (SaveText.Action) -> Void = { _ in }
    /// «Трейлер»: the title's trailers (none: no row in «…»).
    var trailers: [Trailer] = []
    var onTrailer: (Trailer) -> Void = { _ in }
    /// What the profile's addons offer for this title (nil, or empty: nothing).
    var ways: WayBar?
    /// «Вернуться к своей отметке» (shown with `state.own`), and whether it is under way.
    var onOwnMark: () -> Void = {}
    var ownBusy = false
    /// The pill stretches across the row (a phone); else it fits its label.
    var fill = true

    /// How many trailers the page offers: the best few, as the web's «Ещё»
    /// (the server sorts them best first).
    static let maxTrailers = 3

    /// The trailers shown: the first `maxTrailers` of the server's order.
    static func shownTrailers(_ all: [Trailer]) -> [Trailer] { Array(all.prefix(maxTrailers)) }

    private var activeWays: WayBar? { ways.flatMap { $0.isEmpty ? nil : $0 } }

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.s3) {
            row
            if let instead = activeWays?.offers?.instead {
                InsteadButton(instead: instead, fill: fill) { instead.start() }
            }
            if let ownLabel = state.ownLabel {
                // a Family member's own mark, from before the Family's watching moved its place
                ActionButton(ownLabel, systemImage: "arrow.uturn.backward", role: .secondary, fill: fill, busy: ownBusy, action: onOwnMark)
                    .disabled(ownBusy || state.offline)
                    .fixedSize(horizontal: !fill, vertical: false)
                    .accessibilityIdentifier("item-own-mark")
            }
            if let remaining = state.remainingLine {
                // the time left, quietly under the row (the TV app's bar under «Продолжить»)
                HStack(spacing: Tokens.Spacing.s2) {
                    ProgressBar(value: state.progress)
                        .frame(maxWidth: Tokens.Control.progressWidth)
                    Text(remaining)
                        .font(Tokens.Typography.caption)
                        .foregroundStyle(Tokens.Colors.label2)
                        .lineLimit(1)
                        .fixedSize()
                }
                .accessibilityElement(children: .combine)
            }
            if let problem {
                Text(problem)
                    .font(Tokens.Typography.caption)
                    .foregroundStyle(Tokens.Colors.red)
            }
        }
        .announces(problem)
    }

    /// The main button: the page's own pill, else the ways' split «Смотреть ▾».
    @ViewBuilder private var main: some View {
        if state.showsPlay, let left = state.progressPillTitle {
            // a series under way: «▶ ▬── 32 мин», the time left inside the capsule
            PlayProgressButton(title: left, systemImage: "play.fill", fraction: state.progress,
                               accessibilityLabel: [state.playLabel, state.remaining].compactMap { $0 }.joined(separator: ", "),
                               fill: fill) { onPlay(false) }
                .accessibilityIdentifier("item-play")
        } else if state.showsPlay {
            if fill {
                // the label never wraps or cuts: «Продолжить С1, Э3» where it fits, else «Продолжить»
                ViewThatFits(in: .horizontal) {
                    pill(state.pillLabel)
                    pill(state.shortPlayLabel).accessibilityLabel(state.playLabel)
                }
            } else {
                LabelWidth(minWidth: Tokens.Control.actionRowMaxWidth * 0.6) { pill(state.pillLabel) }
            }
        } else if let ways = activeWays, ways.current != nil {
            WaySplitButton(bar: ways, fill: fill, title: state.wayLabel)
        }
    }

    /// The one thing an addon keeps of a title the library lacks («Скачать»): a button of its own, one tap away.
    private var directKeep: WayEntry? {
        guard !state.showsPlay, let keep = activeWays?.keep, keep.count == 1 else { return nil }
        return keep.first
    }

    /// The row: «Скачать» is a circle of its own where there is room for it beside «…», else a row of that menu. A
    /// menu is never there for one row only.
    @ViewBuilder private var row: some View {
        if let keep = directKeep, hasMore(without: keep), fill {
            ViewThatFits(in: .horizontal) {
                // the least the pill needs, whatever its second line says: the circles do not move when it changes
                line(keep: keep, mainWidth: Tokens.Control.mainPillWidth)
                line(keep: nil)
            }
        } else {
            line(keep: directKeep)
        }
    }

    private func line(keep: WayEntry?, mainWidth: CGFloat? = nil) -> some View {
        PlayRow {
            if let mainWidth {
                main.frame(minWidth: 0, idealWidth: mainWidth + Tokens.Spacing.s3 + Tokens.Control.height, maxWidth: .infinity)
            } else {
                main
            }
        } circles: {
            buttons(keep: keep)
        }
    }

    /// The round buttons beside the main one: «+», «Скачать» and «…».
    @ViewBuilder private func buttons(keep: WayEntry?) -> some View {
        if state.showsWatchlist {
            IconButton(systemImage: inWatchlist ? "checkmark" : "plus",
                       label: L10n.wantToWatch,
                       action: onToggleWatchlist)
                .disabled(state.watchlistDisabled)
                .tapFeedback()
                .accessibilityAddTraits(inWatchlist ? .isSelected : [])
        }
        if let keep, let ways = activeWays { keepButton(keep, ways) }
        if hasMore(without: keep) { more(without: keep) }
    }

    /// «Скачать»: a tap opens its choice; under way, its progress, with «Отменить» behind it.
    @ViewBuilder private func keepButton(_ entry: WayEntry, _ ways: WayBar) -> some View {
        Group {
            if let look = ways.look(entry), look.cancellable {
                Menu { keepItem(entry, ways) } label: { keepGlyph(entry, ways) }
                    .menuIndicator(.hidden)
            } else {
                Button { ways.tap(entry) } label: { keepGlyph(entry, ways) }
                    .disabled(ways.locked || ways.busy != nil || ways.look(entry) != nil)
            }
        }
        .iconButtonStyle()
        .tint(Tokens.Colors.label)
        .accessibilityLabel(entry.way.label)
        .accessibilityValue(ways.look(entry)?.text ?? "")
        .accessibilityIdentifier("way-keep")
    }

    @ViewBuilder private func keepGlyph(_ entry: WayEntry, _ ways: WayBar) -> some View {
        if let fraction = ways.look(entry)?.fraction {
            SaveIcon(state: .downloading(fraction))
        } else if ways.look(entry) != nil || ways.busy == entry.id {
            ProgressView().controlSize(.small).iconGlyph()
        } else {
            Image(systemName: WayIcon.systemImage(entry.way.icon, role: entry.way.role)).iconGlyph()
        }
    }

    private func pill(_ title: String) -> some View {
        ActionButton(title, systemImage: "play.fill", role: .primary, fill: true) { onPlay(false) }
    }

    static let trailerSymbol = "movieclapper"

    /// A chooser row: the trailer's own name, else «Трейлер».
    static func trailerTitle(_ t: Trailer) -> String {
        let name = t.name.trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? L10n.trailer : name
    }

    /// «…» has something: the library item's own rows, a trailer, a way that has no button of its own (`keep` has).
    private func hasMore(without keep: WayEntry?) -> Bool {
        if state.showsMore || !Self.shownTrailers(trailers).isEmpty { return true }
        guard let ways = activeWays else { return false }
        return ways.keep.contains { $0.id != keep?.id } || (state.showsPlay && !ways.watch.isEmpty)
    }

    /// «…»: what is not worth a button of its own.
    private func more(without keep: WayEntry?) -> some View {
        Menu {
            trailerItems
            wayItems(without: keep)
            if state.showsToDevice {
                SaveMenuItems(state: saveState, applied: appliedQuality, offline: state.offline, perform: onSaveAction)
            }
            if state.showsMore {
                Section {
                    if state.showsFromStart {
                        Button { onPlay(true) } label: { Label(L10n.watchFromStart, systemImage: "arrow.counterclockwise") }
                    }
                    Button(action: onToggleWatched) { Label(state.watchedLabel, systemImage: "checkmark.circle") }
                        .disabled(state.watchedDisabled || busy)
                }
            }
        } label: {
            moreGlyph(without: keep)
        }
        .iconButtonStyle()
        // the TV app's menu icons are white, not the accent
        .tint(Tokens.Colors.label)
        .menuIndicator(.hidden)
        .accessibilityLabel(L10n.more)
        .accessibilityValue(state.showsToDevice && saveState != .none ? SaveText.phase(saveState) : "")
        .accessibilityIdentifier("item-more")
    }

    /// «Трейлер» (one), or the trailers by name (several; the viewer's language first).
    @ViewBuilder private var trailerItems: some View {
        let trailers = Self.shownTrailers(trailers)
        if trailers.count == 1, let only = trailers.first {
            Section {
                Button { onTrailer(only) } label: { Label(L10n.trailer, systemImage: Self.trailerSymbol) }
                    .accessibilityIdentifier("item-trailer")
            }
        } else if trailers.count > 1 {
            Section(L10n.trailers) {
                ForEach(trailers) { t in
                    Button { onTrailer(t) } label: { Label(Self.trailerTitle(t), systemImage: Self.trailerSymbol) }
                }
            }
        }
    }

    /// The addons' ways: to watch (where the page plays itself; else they are the split
    /// button's) and to keep, a running transfer with its words and «Отменить».
    @ViewBuilder private func wayItems(without own: WayEntry?) -> some View {
        if let ways = activeWays {
            let waiting = ways.locked || ways.busy != nil
            if state.showsPlay, !ways.watch.isEmpty {
                WayMenuItems(entries: ways.watch, choosing: ways.watch, run: ways.run)
                    .disabled(waiting)
            }
            ForEach(ways.keep.filter { $0.id != own?.id }) { keepItem($0, ways) }
        }
    }

    @ViewBuilder private func keepItem(_ entry: WayEntry, _ ways: WayBar) -> some View {
        if let look = ways.look(entry) {
            Section(look.text ?? entry.way.label) {
                if look.cancellable {
                    Button(role: .destructive) { ways.cancel(entry) } label: { Label(L10n.cancel, systemImage: "xmark") }
                }
            }
        } else {
            Button { ways.tap(entry) } label: {
                Label(entry.way.label, systemImage: WayIcon.systemImage(entry.way.icon, role: entry.way.role))
            }
            .disabled(ways.locked || ways.busy != nil)
            .accessibilityIdentifier("way-keep")
        }
    }

    /// «…», or what is under way: a way's transfer, else the save's progress.
    @ViewBuilder private func moreGlyph(without own: WayEntry?) -> some View {
        let kept = activeWays?.keep.filter { $0.id != own?.id } ?? []
        if let ways = activeWays, let look = kept.lazy.compactMap({ ways.look($0) }).first {
            if let fraction = look.fraction {
                SaveIcon(state: .downloading(fraction))
            } else {
                ProgressView().controlSize(.small).iconGlyph()
            }
        } else if let ways = activeWays, let busy = ways.busy, kept.contains(where: { $0.id == busy }) {
            ProgressView().controlSize(.small).iconGlyph()
        } else {
            Image(systemName: saveSymbol).iconGlyph()
        }
    }

    /// «…», or the save's progress while a copy is on its way or done.
    private var saveSymbol: String {
        switch saveState {
        case .preparing, .downloading, .done, .interrupted, .failed: state.showsToDevice ? SaveText.systemImage(saveState) : "ellipsis"
        case .none: "ellipsis"
        }
    }
}

/// One child at its one-line width, never narrower than `minWidth` and
/// never wider than the offer (the wide page's play pill).
private struct LabelWidth: Layout {
    var minWidth: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        var width = max(child.sizeThatFits(.unspecified).width, minWidth)
        if let offer = proposal.width { width = min(width, offer) }
        return CGSize(width: width, height: child.sizeThatFits(ProposedViewSize(width: width, height: proposal.height)).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
    }
}
