import SwiftUI
import VaultCore

/// «Телегид» (the TV app's guide, TiviMate): channels down, time across.
/// The channel column (number, name, star) stays on the left, the time
/// ruler (every 5 to 60 minutes, `tick`) on top; a programme is a block as wide as it is
/// long, the past dimmed, the one on air lit, the red line at now. The time
/// is dragged by finger (reaching either end of the loaded window brings the
/// next one, the same moment staying in place); a floating «◷ Сейчас»
/// appears only while now is out of view and brings it back. A block opens
/// its details; a channel opens live.
struct GuideGrid: View {
    var guide: GuideModel
    var filter: ChannelFilter
    /// The exclusive categories: their channels only under them.
    var exclusive: Set<String> = []
    var lastChannel: Int64?
    var compact: Bool
    var onPick: (PickedProgram) -> Void
    var onWatch: (Channel) -> Void
    var onFavorite: (Int64, Bool) -> Void
    var api: APIClient?
    /// The channel list: its logos for rows the guide sent without one.
    var channels: [Channel] = []

    @State private var position = ScrollPosition(edge: .leading)
    /// What the horizontal scroll moves every frame; only the views that draw with it read it, so a drag does
    /// not build the grid again.
    @State private var scroll = GuideScroll()
    /// The window the scroll was placed for (a new one scrolls to its now or start).
    @State private var placedFor: Date?
    /// The first row on screen and how many fit (the vertical scroll says so,
    /// once per row passed): only those and a screenful around them are built.
    @State private var firstRow = 0
    @State private var fitRows = GuideRows.assumedFit
    /// The time at the visible start when a neighbouring window was asked for:
    /// the new window is placed so that it stays where it was.
    @State private var anchor: Date?
    /// The text's size (up to `Tokens.Control.guideTypeLimit`, set by «ТВ»): the rows, the ruler, the column and
    /// the time scale grow with it, so the words stay inside their cells.
    @ScaledMetric(relativeTo: .footnote) private var scaledUnit: CGFloat = 1
    private var textScale: CGFloat { max(1, scaledUnit) }

    /// How wide a minute is: the platform's scale, wider while the
    /// window's programmes are short (a channel of 20-minute episodes), so
    /// a typical block still holds its title. The median is the model's,
    /// taken when the window arrived.
    private var minute: CGFloat {
        let base = compact ? Tokens.Control.guideMinuteNarrow : Tokens.Control.guideMinute
        guard let median = guide.medianMinutes else { return base * textScale }
        return min(Tokens.Control.guideMinuteMax, max(base, Tokens.Control.guideBlockIdeal / CGFloat(median))) * textScale
    }

    /// The ruler's step: the shortest of 5, 10, 15, 30, 60 minutes that leaves room for its time.
    private func tick(_ minute: CGFloat) -> TimeInterval {
        let m = [5.0, 10, 15, 30, 60].first { CGFloat($0) * minute >= Tokens.Control.guideTickMin } ?? 60
        return m * 60
    }
    /// The column grows less than the rows: the time beside it must stay readable (names take two lines).
    private var column: CGFloat {
        (compact ? Tokens.Control.guideColumnPhone : Tokens.Control.guideColumn) * min(textScale, Tokens.Control.guideColumnScaleLimit)
    }
    private var rowHeight: CGFloat { ((compact ? Tokens.Control.guideRowPhone : Tokens.Control.guideRow) * textScale).rounded() }
    private var rulerHeight: CGFloat { (Tokens.Control.guideRuler * textScale).rounded() }

    var body: some View {
        VStack(spacing: 0) {
            if let window = guide.window {
                // the clock moves the now line, the blocks' state and «Сейчас» (each in its own
                // NowClock): the grid around them is not built again for it
                grid(window)
                    .overlay(alignment: .bottom) { NowClock(every: Self.clockStep) { nowButton(window, now: $0) } }
            } else if let error = guide.error {
                EmptyStateView(title: L10n.tvLoadFailed, message: error, systemImage: "icloud.slash") { reload() }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                LoadingView()
            }
        }
        .task {
            await load()
            // the clock moves the now line by itself; the server's schedule is read now and then
            while !Task.isCancelled {
                try? await Task.sleep(for: GuideModel.refresh)
                guard !Task.isCancelled, let api else { return }
                await guide.load(api: api, quiet: true)
            }
        }
    }

    // MARK: moving in time

    /// «◷ Сейчас», floating over the grid only while now is out of view (or
    /// out of the window): back to it.
    @ViewBuilder private func nowButton(_ w: ChannelEPGWindow, now: Date) -> some View {
        GuideNowButton(scroll: scroll, scale: scale(w), now: now, busy: guide.loading) { self.now() }
    }

    /// The now line is in the visible part of the grid (a view not measured yet counts as in view).
    static func showsNow(_ scale: GuideScale, now: Date, scrollX: CGFloat, viewWidth: CGFloat) -> Bool {
        guard viewWidth > 0 else { return true }
        guard now >= scale.from && now < scale.to else { return false }
        let x = scale.x(now)
        return x >= scrollX && x <= scrollX + viewWidth
    }

    private func now() {
        guard let api else { return }
        anchor = nil
        if guide.holdsNow(Date()), let w = guide.window {
            scrollToNow(w, now: Date())
        } else {
            placedFor = nil
            Task { await guide.jumpToNow(api: api) }
        }
    }

    /// The finger reached an end of the window: the neighbouring one comes, overlapping
    /// this one, the time at the visible start kept in place.
    private func edge(_ w: ChannelEPGWindow, offset: CGFloat, content: CGFloat, container: CGFloat) {
        guard let api, !guide.loading, container > 0, content > container else { return }
        let scale = scale(w)
        let atStart = offset <= 0.5 && guide.canGoEarlier
        let atEnd = offset >= content - container - 0.5 && guide.canGoLater
        guard atStart || atEnd else { return }
        anchor = w.from.addingTimeInterval(Double(offset / scale.minute) * 60)
        Task { await guide.shift(atEnd ? 1 : -1, api: api) }
    }

    private func reload() { Task { await load() } }

    private func load() async {
        guard let api else { return }
        await guide.load(api: api, quiet: guide.window != nil)
    }

    // MARK: the grid

    private func scale(_ w: ChannelEPGWindow) -> GuideScale { GuideScale(from: w.from, to: w.to, minute: minute) }

    private func grid(_ w: ChannelEPGWindow) -> some View {
        // one time → x mapping for this layout: the ruler, every block and the now line
        let scale = scale(w)
        let width = scale.width
        // the window's rows, already in channel order (`GuideModel.arranged`)
        let rows = guide.rows(filter: filter, exclusive: exclusive, channels: channels)
        // the rows built now; the others are their height in empty space (every row is `guideRow` tall)
        let built = GuideRows.built(first: firstRow, fit: fitRows, count: rows.count)
        let above = CGFloat(built.lowerBound) * rowHeight
        let below = CGFloat(rows.count - built.upperBound) * rowHeight
        return VStack(spacing: 0) {
            // the ruler follows the grid's horizontal scroll; it never widens the page
            // over the grid only (a time over the channel column read as cut off)
            Color.clear
                .frame(maxWidth: .infinity)
                .frame(height: rulerHeight)
                .overlay(alignment: .topLeading) {
                    GuideRuler(scroll: scroll, scale: scale, step: tick(scale.minute), width: width, column: column, height: rulerHeight)
                }
                .clipped()
                .padding(.leading, column)
            Divider().overlay(Tokens.Colors.separator)
            if rows.isEmpty {
                EmptyStateView(systemImage: "star", title: L10n.tvNoFavorites, message: L10n.tvNoFavoritesHint)
            } else {
                ScrollView(.vertical) {
                    HStack(alignment: .top, spacing: 0) {
                        VStack(spacing: 0) {
                            Color.clear.frame(height: above)
                            ForEach(rows[built]) { channelCell($0) }
                            Color.clear.frame(height: below)
                        }
                        .frame(width: column)
                        ScrollView(.horizontal, showsIndicators: false) {
                            ZStack(alignment: .topLeading) {
                                VStack(spacing: 0) {
                                    Color.clear.frame(height: above)
                                    ForEach(rows[built]) {
                                        GuideRow(scroll: scroll, channel: $0, window: w, scale: scale, column: column,
                                                 height: rowHeight, blockText: Tokens.Control.guideBlockText * textScale, onPick: onPick)
                                    }
                                    Color.clear.frame(height: below)
                                }
                                NowClock(every: Self.clockStep) { now in
                                    if now >= w.from && now < w.to {
                                        nowLine(height: CGFloat(rows.count) * rowHeight)
                                            .offset(x: scale.x(now))
                                    }
                                }
                            }
                            .frame(width: width, alignment: .leading)
                            // the time origin as laid out, in the guide's space
                            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(Self.space)).minX } action: { scroll.originX = $0 }
                        }
                        .scrollPosition($position)
                        .onScrollGeometryChange(for: CGRect.self) {
                            CGRect(x: $0.contentOffset.x, y: $0.contentSize.width, width: $0.containerSize.width, height: 0)
                        } action: { _, g in
                            scroll.x = g.minX
                            scroll.viewWidth = g.width
                        }
                        .onScrollPhaseChange { old, phase, context in
                            // a drag let go at an end of the window: the next window, as the finger asks
                            // (not the scroll placed by the app: that one never pages)
                            guard phase == .idle, old == .interacting || old == .decelerating else { return }
                            let g = context.geometry
                            edge(w, offset: g.contentOffset.x, content: g.contentSize.width, container: g.containerSize.width)
                        }

                    }
                    .padding(.bottom, Tokens.Spacing.s10)
                }
                // a scroll comes to rest on a row's top: the first row under the times is never cut
                .scrollTargetBehavior(GuideRowSnap(row: rowHeight))
                .onScrollGeometryChange(for: GuideRows.Seen.self) {
                    GuideRows.seen(offset: $0.contentOffset.y, height: $0.containerSize.height, row: rowHeight)
                } action: { _, seen in
                    firstRow = seen.first
                    fitRows = seen.fit
                }
            }
        }
        .coordinateSpace(.named(Self.space))
        .onAppear { place(w, now: Date()) }
        .onChange(of: w.from) { place(w, now: Date()) }
    }

    /// A new window scrolls to the time kept from the last (dragged past its end), else a
    /// little before now (when it holds now), else its start.
    private func place(_ w: ChannelEPGWindow, now: Date) {
        guard placedFor != w.from else { return }
        placedFor = w.from
        if let anchor, anchor >= w.from && anchor < w.to {
            self.anchor = nil
            position.scrollTo(x: scale(w).x(anchor))
        } else if now >= w.from && now < w.to {
            scrollToNow(w, now: now)
        } else {
            position.scrollTo(x: 0)
        }
    }

    private func scrollToNow(_ w: ChannelEPGWindow, now: Date) {
        // half an hour of the past stays in view, as the TV app's guide does
        let scale = scale(w)
        position.scrollTo(x: max(0, scale.x(now) - min(30 * scale.minute, Tokens.Control.guideTickMin)))
    }

    static let space = "guide"
    /// Seconds between the clock's ticks.
    static let clockStep: TimeInterval = 30

    private func nowLine(height: CGFloat) -> some View {
        Rectangle()
            .fill(Tokens.Colors.red)
            .frame(width: Tokens.Stroke.selection, height: height)
            .overlay(alignment: .top) {
                Circle().fill(Tokens.Colors.red)
                    .frame(width: Tokens.Control.dot / 1.5, height: Tokens.Control.dot / 1.5)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func channelCell(_ c: ChannelEPG) -> some View {
        let current = c.id == lastChannel
        return Button { onWatch(c.channel) } label: {
            Group {
                if compact {
                    // the number and the logo, the name under them on up to two lines (whole
                    // words: the column is wide enough for «Документальное»)
                    VStack(alignment: .leading, spacing: Tokens.Spacing.s1) {
                        HStack(spacing: Tokens.Spacing.s1) {
                            Text(String(c.number))
                                .font(Tokens.Typography.channelNumberSmall)
                                .foregroundStyle(current ? Tokens.Colors.accent : Tokens.Colors.label2)
                            ChannelLogo(url: c.logoUrl, fallback: c.logoAlt, name: c.name, height: Tokens.Control.channelLogoSmall)
                            if c.favorite {
                                Image(systemName: "star.fill").font(Tokens.Typography.badge).foregroundStyle(Tokens.Colors.label3)
                            }
                        }
                        Text(c.name)
                            .font(Tokens.Typography.small)
                            .foregroundStyle(Tokens.Colors.label)
                            .lineLimit(2)
                            .minimumScaleFactor(0.85)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    HStack(spacing: Tokens.Spacing.s2) {
                        Text(String(c.number))
                            .font(Tokens.Typography.channelNumberSmall)
                            .foregroundStyle(current ? Tokens.Colors.accent : Tokens.Colors.label2)
                            .frame(width: Tokens.Control.channelNumberWidth * textScale, alignment: .trailing)
                        ChannelLogo(url: c.logoUrl, fallback: c.logoAlt, name: c.name)
                        Text(c.name)
                            .font(Tokens.Typography.cardTitle)
                            .foregroundStyle(Tokens.Colors.label)
                            // two lines where there is room for the row: «Все фильмы», not «Все филь…»
                            .lineLimit(2)
                            .truncationMode(.tail)
                        Spacer(minLength: 0)
                        if c.favorite {
                            Image(systemName: "star.fill").font(Tokens.Typography.small).foregroundStyle(Tokens.Colors.label3)
                        }
                    }
                }
            }
            .padding(.horizontal, compact ? Tokens.Spacing.s3 : Tokens.Spacing.s2)
            .frame(width: column, height: rowHeight, alignment: .leading)
            .background(current ? Tokens.Colors.fill4 : Tokens.Colors.bg)
            .overlay(alignment: .bottom) { Rectangle().fill(Tokens.Colors.separator).frame(height: Tokens.Stroke.hairline) }
            .overlay(alignment: .trailing) { Rectangle().fill(Tokens.Colors.separator).frame(width: Tokens.Stroke.hairline) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button { onWatch(c.channel) } label: { Label(L10n.tvWatchChannel, systemImage: "play.fill") }
            Button { onFavorite(c.id, !c.favorite) } label: {
                Label(c.favorite ? L10n.tvRemoveFavorite : L10n.tvAddFavorite, systemImage: c.favorite ? "star.slash" : "star")
            }
        }
        .accessibilityLabel(L10n.channelLabel(number: c.number, name: c.name))
        .accessibilityValue(c.favorite ? L10n.tvFavorite : "")
        .accessibilityHint(L10n.tvWatchChannel)
    }
}

/// Where the guide's horizontal scroll is. Written on every frame of a drag, so it is read only by the small views
/// that move with it (the ruler, the rows' sticky titles, «Сейчас»), never by the grid's own body.
@MainActor @Observable
final class GuideScroll {
    /// Where the grid's time origin (the window's start) is, in the guide's own space: the ruler is drawn from it,
    /// so ticks, blocks and the now line share one time → x mapping whatever the scroll, the column or the
    /// content insets.
    var originX: CGFloat = 0
    /// The scroll's offset and how wide its view is.
    var x: CGFloat = 0
    var viewWidth: CGFloat = 0
}

/// «◷ Сейчас» while now is out of view.
private struct GuideNowButton: View {
    var scroll: GuideScroll
    var scale: GuideScale
    var now: Date
    var busy: Bool
    var action: () -> Void

    var body: some View {
        if !GuideGrid.showsNow(scale, now: now, scrollX: scroll.x, viewWidth: scroll.viewWidth) {
            ChipButton(L10n.tvNow, systemImage: "clock", busy: busy, action: action)
                .padding(.bottom, Tokens.Spacing.s4)
                .transition(.opacity)
                .accessibilityIdentifier("guide-now")
        }
    }
}

/// Every half hour (closer for short programmes): «21:30» and a tick. A time whose label would start left of the
/// grid's visible part is not drawn (it read «:50», cut).
private struct GuideRuler: View {
    var scroll: GuideScroll
    var scale: GuideScale
    var step: TimeInterval
    var width: CGFloat
    var column: CGFloat
    var height: CGFloat

    var body: some View {
        let visibleX = max(0, column - scroll.originX)
        let ticks = scale.ticks(every: step).filter { GuideScale.showsTick(at: scale.x($0), visibleX: visibleX) }
        ZStack(alignment: .topLeading) {
            ForEach(ticks, id: \.self) { t in
                HStack(spacing: Tokens.Spacing.s1) {
                    Rectangle().fill(Tokens.Colors.separator).frame(width: Tokens.Stroke.regular, height: height)
                    Text(ChannelLines.clock(t))
                        .font(Tokens.Typography.smallDigits)
                        .foregroundStyle(Tokens.Colors.label2)
                        .fixedSize()
                }
                .offset(x: scale.x(t))
            }
        }
        .frame(width: width, height: height, alignment: .leading)
        .offset(x: scroll.originX - column)
        .accessibilityHidden(true)
    }
}

/// One channel's programmes along the time.
private struct GuideRow: View {
    var scroll: GuideScroll
    var channel: ChannelEPG
    var window: ChannelEPGWindow
    var scale: GuideScale
    var column: CGFloat
    var height: CGFloat
    /// The narrowest block that still gets words.
    var blockText: CGFloat
    var onPick: (PickedProgram) -> Void

    var body: some View {
        // where the grid's visible part starts, in the grid's own x
        let visibleX = max(0, column - scroll.originX)
        ZStack(alignment: .topLeading) {
            Color.clear
            // a programme on air lights and a past one dims as time passes: one clock for the row's blocks
            NowClock(every: GuideGrid.clockStep) { now in
                ZStack(alignment: .topLeading) {
                    ForEach(channel.programs) { p in
                        let start = max(p.start, window.from), end = min(p.end, window.to)
                        if end > start {
                            let x = scale.x(start), width = scale.x(end) - x
                            block(p, now: now, width: width,
                                  sticky: GuideScale.stickyInset(blockX: x, width: width, visibleX: visibleX),
                                  shown: x + width - max(x, visibleX))
                                .offset(x: x)
                        }
                    }
                }
            }
        }
        .frame(height: height)
        .overlay(alignment: .bottom) { Rectangle().fill(Tokens.Colors.separator).frame(height: Tokens.Stroke.hairline) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.channelLabel(number: channel.number, name: channel.name))
    }

    /// `sticky`: how far the title and time stand in from the block's
    /// start, so a programme begun before the visible part keeps its
    /// label at the grid's visible edge (TV guides do), not cut off.
    /// `shown`: how much of the block is on screen; a sliver too narrow to read keeps no words.
    private func block(_ p: ChannelProgram, now: Date, width: CGFloat, sticky: CGFloat, shown: CGFloat) -> some View {
        let onAir = p.isOn(at: now), past = p.end <= now
        let shape = RoundedRectangle(cornerRadius: Tokens.Radius.badge, style: .continuous)
        let inner = max(0, width - Tokens.Spacing.s0_5)
        let range = ChannelLines.clock(p.start) + "–" + ChannelLines.clock(p.end)
        let words = inner >= blockText && shown >= blockText
        return Button { onPick(PickedProgram(channel: channel.channel, program: p)) } label: {
            VStack(alignment: .leading, spacing: Tokens.Spacing.s0_5) {
                if words {
                    Text(p.title)
                        .font(Tokens.Typography.guideTitle)
                        .foregroundStyle(Tokens.Colors.label)
                        .lineLimit(1)
                    Text(p.subtitle ?? range)
                        .font(Tokens.Typography.smallDigits)
                        .foregroundStyle(Tokens.Colors.label2)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, Tokens.Spacing.s2)
            .padding(.leading, sticky)
            .frame(width: inner, height: height - Tokens.Spacing.s1, alignment: .leading)
            // no progress bar per programme: the red now line says where now is
            .background(onAir ? Tokens.Colors.fill2 : Tokens.Colors.fill4, in: shape)
            .clipShape(shape)
            .opacity(past ? Tokens.Opacity.past : 1)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .padding(.top, Tokens.Spacing.s0_5)
        .accessibilityLabel(p.fullTitle)
        .accessibilityValue(range + (onAir ? ", " + L10n.tvOnAir : ""))
    }
}

/// A programme's details (from the guide): the still, the channel with its
/// star, the title, time, genres and rating, the overview, and «Смотреть»
/// while it is on air.
struct ProgramDetailSheet: View {
    var channel: Channel
    var program: ChannelProgram
    var favorite: Bool
    var onWatch: () -> Void
    var onFavorite: (Bool) -> Void
    var onClose: () -> Void
    @State private var starred: Bool?
    @Environment(\.horizontalSizeClass) private var sizeClass
    private var compact: Bool { sizeClass == .compact }

    private var isFavorite: Bool { starred ?? favorite }

    var body: some View {
        SheetChrome(title: "", onCancel: onClose) {
            Button {
                let on = !isFavorite
                starred = on
                onFavorite(on)
            } label: {
                Image(systemName: isFavorite ? "star.fill" : "star")
            }
            .accessibilityLabel(isFavorite ? L10n.tvRemoveFavorite : L10n.tvAddFavorite)
        } content: {
            TimelineView(.periodic(from: .now, by: 15)) { context in
                content(now: context.date)
            }
            .background(Tokens.Colors.bgRaised)
        }
        .halfSheet()
        .presentationBackground(Tokens.Colors.bgRaised)
        .frame(minWidth: Tokens.Control.sheetMinWidth, minHeight: Tokens.Control.sheetMinHeight)
    }

    private func titles(heading: Font) -> some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.s1) {
            HStack(spacing: Tokens.Spacing.s1) {
                ChannelLogo(url: channel.logoUrl, fallback: channel.logoAlt, height: Tokens.Control.channelLogoSmall)
                Text(L10n.channelLabel(number: channel.number, name: channel.name))
                    .font(Tokens.Typography.captionStrong)
                    .foregroundStyle(Tokens.Colors.label2)
            }
            Text(program.title)
                .font(heading)
                .foregroundStyle(Tokens.Colors.label)
                .fixedSize(horizontal: false, vertical: true)
            if let subtitle = program.subtitle {
                Text(subtitle)
                    .font(Tokens.Typography.subsection)
                    .foregroundStyle(Tokens.Colors.label2)
            }
        }
    }

    private func content(now: Date) -> some View {
        let onAir = program.isOn(at: now)
        let meta = ([program.year.map(String.init)] + program.genres.prefix(3).map { Optional($0) } + [program.rating])
            .compactMap { $0 }.joined(separator: " · ")
        return ScrollView {
            VStack(alignment: .leading, spacing: Tokens.Spacing.s3) {
                // the still beside the titles on a phone (the TV app's info card), above them wider
                if compact {
                    HStack(alignment: .top, spacing: Tokens.Spacing.s3) {
                        ProgramStill(program: program, radius: Tokens.Radius.thumb)
                            .frame(width: Tokens.Control.programStillCompact)
                        titles(heading: Tokens.Typography.section)
                    }
                } else {
                    ProgramStill(program: program, radius: Tokens.Radius.card)
                        .frame(maxWidth: Tokens.Control.programStill)
                    titles(heading: Tokens.Typography.pageTitle)
                }
                HStack(spacing: Tokens.Spacing.s2) {
                    Text(ChannelLines.clock(program.start) + "–" + ChannelLines.clock(program.end))
                        .font(Tokens.Typography.rowDetail)
                        .foregroundStyle(Tokens.Colors.label2)
                    if onAir {
                        Badge.live
                        ThinProgress(value: program.progress(at: now))
                            .frame(maxWidth: Tokens.Control.channelProgressWidth)
                    }
                }
                if onAir {
                    ActionButton(L10n.watch, systemImage: "play.fill", role: .primary, fill: true, action: onWatch)
                        .frame(maxWidth: Tokens.Control.actionRowMaxWidth)
                        .padding(.vertical, Tokens.Spacing.s2)
                }
                if !meta.isEmpty {
                    Text(meta)
                        .font(Tokens.Typography.meta)
                        .foregroundStyle(Tokens.Colors.label2)
                }
                if let overview = program.overview {
                    Text(overview)
                        .font(Tokens.Typography.body)
                        .foregroundStyle(Tokens.Colors.label)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Tokens.Spacing.gutter)
            .padding(.bottom, Tokens.Spacing.s8)
        }
    }
}

/// Ends a vertical scroll of the guide on a row boundary (the top row
/// whole under the ruler), except at the very end of the content.
struct GuideRowSnap: ScrollTargetBehavior {
    var row: CGFloat

    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        guard row > 0 else { return }
        let maxY = max(0, context.contentSize.height - context.containerSize.height)
        let y = (target.rect.minY / row).rounded() * row
        target.rect.origin.y = min(max(0, y), maxY)
    }
}

/// Which of the guide's rows are built: a list of several hundred channels
/// (an external IPTV source) is not laid out whole. Every row has one
/// height, so the rows left out are empty space of that height.
nonisolated enum GuideRows {
    /// What the vertical scroll shows: the first row at its top and how many fit.
    struct Seen: Equatable, Sendable {
        var first: Int
        var fit: Int
    }

    /// The rows that fit before the scroll has said (a tall iPad's worth).
    static let assumedFit = 24

    static func seen(offset: CGFloat, height: CGFloat, row: CGFloat) -> Seen {
        guard row > 0 else { return Seen(first: 0, fit: assumedFit) }
        return Seen(first: Int((max(0, offset) / row).rounded(.down)), fit: height > 0 ? Int((height / row).rounded(.up)) + 1 : assumedFit)
    }

    /// The rows on screen and as many again above and below, within `count`.
    static func built(first: Int, fit: Int, count: Int) -> Range<Int> {
        guard count > 0 else { return 0..<0 }
        let fit = max(1, fit), first = min(max(0, first), count - 1)
        return max(0, first - fit)..<min(count, first + 2 * fit)
    }
}

/// The guide's one time → x mapping: the window's start is x = 0, a minute
/// is `minute` points. Blocks, the now line and the ruler's ticks all go
/// through it.
struct GuideScale: Equatable {
    /// The least room a sticky label keeps (its title's first letters).
    static let stickyMinimum = Tokens.Control.guideStickyLabel

    /// How far a block's label moves in so it starts at the visible edge
    /// `visibleX` while the block begins left of it; never so far that
    /// less than `stickyMinimum` of the block is left for it.
    /// A ruler time is drawn only when its tick and label start inside the visible grid.
    static func showsTick(at x: CGFloat, visibleX: CGFloat) -> Bool { x >= visibleX - 0.5 }

    static func stickyInset(blockX: CGFloat, width: CGFloat, visibleX: CGFloat) -> CGFloat {
        guard visibleX > blockX else { return 0 }
        return max(0, min(visibleX - blockX, width - stickyMinimum))
    }

    var from: Date
    var to: Date
    var minute: CGFloat
    var calendar = Calendar.current

    func x(_ date: Date) -> CGFloat { CGFloat(date.timeIntervalSince(from) / 60) * minute }

    var width: CGFloat { x(to) }

    /// The ruler's times in the window, on the local clock's whole steps
    /// (every 30 minutes, say: :00 and :30 of the viewer's time zone).
    func ticks(every step: TimeInterval) -> [Date] {
        guard step > 0, to > from else { return [] }
        let day = calendar.startOfDay(for: from)
        var t = day.addingTimeInterval((from.timeIntervalSince(day) / step).rounded(.up) * step)
        var out: [Date] = []
        while t <= to {
            out.append(t)
            t = t.addingTimeInterval(step)
        }
        return out
    }
}
