import SwiftUI
import VaultCore

/// What the chrome shows (VideoPlayerController builds it; snapshots fake it).
struct PlayerChromeState: Equatable {
    var title: String
    var subtitle: String?
    /// Seconds on the whole timeline.
    var time: Double
    var total: Double
    /// Seekable without a new session (drawn lighter than the rest).
    var reachableEnd: Double
    var playing: Bool
    var waiting: Bool
    /// «Часть 1 из 2», or nil.
    var partLabel: String?
    /// The quality pill; nil for a saved copy.
    var qualityLabel: String?
    var canPictureInPicture: Bool
    /// The Mac: «Во весь экран».
    var showsFullScreen: Bool
    var isFullScreen: Bool
    /// The subtitle, audio and quality menus.
    var tracks: TracksModel = .none
    /// An episode: «S1, E1 · Title» is the small line, the series the big one (the TV app).
    var isEpisode = false
    /// «Следующая серия» under the timeline (a series with one after this).
    var hasNextEpisode = false
    /// iOS: the system volume (the Mac has none to set).
    var showsVolume = false
    /// The scrub previews over the timeline while it is dragged; nil: the time alone.
    var trickplay: TrickplayPreview?

    /// The small line over the title, as in the TV app: the episode
    /// («S1, E2 · Title»), or a film's year (and its part); nil: none.
    var contextLine: String? {
        let parts = [subtitle, partLabel].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
    /// The big line: the series, or the film.
    var titleLine: String { title }
}

/// Where the timeline is: it moves twice a second while playing.
struct PlayerClock: Equatable {
    var time: Double
    /// Seekable without a new session.
    var reachableEnd: Double
}

/// The video's timeline, the one view of the player that follows the clock.
private struct VideoScrubber: View {
    var state: PlayerChromeState
    /// nil: the state's own time (snapshots).
    var clock: (() -> PlayerClock)?
    var onSeek: (Double) -> Void
    var onScrubbing: (Bool) -> Void

    var body: some View {
        let now = clock?() ?? PlayerClock(time: state.time, reachableEnd: state.reachableEnd)
        Scrubber(time: now.time, total: state.total, reachableEnd: now.reachableEnd, inlineTimes: true,
                 preview: state.trickplay, onSeek: onSeek, onScrubbing: onScrubbing)
    }
}

/// The player's controls in the Apple TV style: ✕, one glass capsule with
/// PiP and AirPlay, and the volume on top; −10 / play / +10 in round
/// Liquid Glass in the middle (over the dimmed frame, as in the system player); at the bottom «S1, E2 · Title» or a
/// film's year (small) over the series or film (large, one line) with «…» beside it (subtitles, audio, quality), the time on
/// one line with the timeline, and «Следующая серия» under it.
/// A leaf composite (snapshots `app-c-player-chrome`, `-mac`); the route
/// picker comes in as a view so snapshots can stand it in.
struct PlayerChrome<RouteButton: View>: View {
    struct Actions {
        var close: () -> Void = {}
        var back: () -> Void = {}
        var forward: () -> Void = {}
        var togglePlay: () -> Void = {}
        var seek: (Double) -> Void = { _ in }
        var scrubbing: (Bool) -> Void = { _ in }
        var tracks = PlayerMoreMenu.Actions()
        var pictureInPicture: () -> Void = {}
        var fullScreen: () -> Void = {}
        var nextEpisode: () -> Void = {}
        /// «Продолжить на TV»; nil: no button (no TV to send to, offline, nothing a TV could play).
        var sendToTV: (() -> Void)?
        /// «Смотреть вместе»; nil: no button (the server has no voice service, a session is on already, nothing to share).
        var together: (() -> Void)?
        /// The speaker asks to open (true) or close (false) the volume; a
        /// touch on the open slider asks to open again (the idle timer starts over).
        var volumeOpen: (Bool) -> Void = { _ in }
        /// The bottom panel's height (title, timeline, «Следующая серия»
        /// and the padding under them): the subtitles and the up-next card keep clear of it.
        var bottomHeight: (CGFloat) -> Void = { _ in }
        /// The top row's height with its padding: the watch-together capsule sits under it.
        var topHeight: (CGFloat) -> Void = { _ in }
    }

    var state: PlayerChromeState
    /// The live player passes the time here, past `state`, so only the timeline follows it.
    var clock: (() -> PlayerClock)?
    /// The volume slider is open (VideoPlayerView owns it: it closes on a
    /// tap on the picture and after a while untouched).
    var volumeOpen = false
    /// The controls show (VideoPlayerView fades the whole chrome with this). While they
    /// do not, «…» is not in the tree: it is a UIKit button, and one that
    /// UIKit gave its alpha back to after a menu folded into it stayed on the
    /// picture when everything else was gone.
    var controlsShown = true
    var actions: Actions
    /// How far the top row starts to clear an iPad window's controls.
    @State private var windowControls: CGFloat = 0
    @ViewBuilder var routeButton: () -> RouteButton
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// A phone held upright: no room for PiP, AirPlay and the open volume at once.
    private var compact: Bool { sizeClass == .compact }

    var body: some View {
        VStack(spacing: 0) {
            top
            Spacer(minLength: Tokens.Spacing.s4)
            bottom
        }
        // ▶ and ±10 on the centre of the screen, where the picture's centre
        // is (it fills the screen), as in the TV app; between the top row
        // and the taller bottom block they sat above the picture's middle
        .overlay {
            center
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .ignoresSafeArea()
        }
        .background {
            // the frame dims while the controls show (the TV app): the clear
            // glass of ▶ and ±10 needs it over a bright picture
            ZStack {
                Tokens.Colors.scrimLight.ignoresSafeArea()
                VStack(spacing: 0) {
                    LinearGradient(colors: [Tokens.Colors.scrimHeavy, .clear], startPoint: .top, endPoint: .bottom).frame(height: Tokens.Control.scrimTop)
                    Spacer(minLength: 0)
                    LinearGradient(colors: [.clear, Tokens.Colors.scrimHeavy], startPoint: .top, endPoint: .bottom).frame(height: Tokens.Control.scrimBottom)
                }
                // to the screen's edges: under the home indicator (a phone on
                // its side) the picture showed undimmed below the timeline
                .ignoresSafeArea()
            }
            .allowsHitTesting(false)
        }
    }

    private var top: some View {
        HStack(alignment: .center, spacing: Tokens.Spacing.s3) {
            // on a phone the open volume is alone in the row, as in the Apple
            // TV app: ✕ and the PiP/AirPlay capsule fade but keep their
            // places, so nothing in the row moves (a tap on the picture
            // closes the volume and brings them back)
            // ✕ and the capsule are one glass layer (they sample the picture together)
            GlassGroup(spacing: Tokens.Spacing.s1) {
                HStack(spacing: Tokens.Spacing.s3) {
                    Button(action: actions.close) { Image(systemName: "xmark").iconGlyph() }
                        .mediaButtonStyle(.circle)
                        .accessibilityLabel(L10n.closePlayer)
                        .accessibilityShowsLargeContentViewer { Label(L10n.closePlayer, systemImage: "xmark") }
                    // PiP and AirPlay in one capsule, as in the Apple TV app
                    routeCapsule
                    // «Продолжить на TV» beside AirPlay: the other way to the big screen
                    if let sendToTV = actions.sendToTV {
                        tool(SendToTVIcon(), label: L10n.continueOnTV, action: sendToTV)
                    }
                    // «Смотреть вместе»: the other way to the same film, with the family
                    if let together = actions.together {
                        MediaCircleButton(systemImage: "shareplay", label: L10n.togetherTitle, action: together)
                    }
                }
            }
            .opacity(volumeAlone ? 0 : 1)
            .allowsHitTesting(!volumeAlone)
            .accessibilityHidden(volumeAlone)
            Spacer(minLength: 0)
            if state.showsFullScreen {
                // the open track covers it (iPad, Mac): it fades, keeps its place
                tool(state.isFullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                     label: state.isFullScreen ? L10n.exitFullScreen : L10n.fullScreen, action: actions.fullScreen)
                    .opacity(volumeOpen ? 0 : 1)
                    .allowsHitTesting(!volumeOpen)
            }
            // the speaker's fixed place; the open track grows to its left
            // over the row (an overlay: the row's layout never changes)
            if state.showsVolume {
                Color.clear
                    .frame(width: Tokens.Control.minHit, height: Tokens.Control.minHit)
                    .overlay(alignment: .trailing) { volume }
            }
        }
        .buttonStyle(.plain)
        // an iPad window's own controls sit in the top-leading corner
        .clearsWindowControls($windowControls)
        .padding(.horizontal, Tokens.Spacing.s5)
        // and a Mac window's, in its title bar
        .padding(.top, Tokens.Spacing.s3 + MacTitlebar.clearance(fullScreen: state.isFullScreen))
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { actions.topHeight($0) }
        .motion(.snappy(duration: Tokens.Duration.brisk), value: volumeOpen)
    }

    private var routeCapsule: some View {
        PlayerRouteCapsule(canPictureInPicture: state.canPictureInPicture, pictureInPicture: actions.pictureInPicture,
                           routeButton: routeButton)
    }

    /// The speaker, as in the TV app: a tap opens the system volume beside
    /// it (VolumeTrack: a thick capsule, no knob, centred in the capsule).
    /// Only the glass behind them grows to the left; the speaker and the
    /// track each have a fixed place, so neither moves while it animates.
    private var volume: some View {
        let track = compact ? Tokens.Control.videoVolumeCompact : Tokens.Control.videoVolume
        let openWidth = Tokens.Spacing.s5 + track + Tokens.Spacing.s2 + Tokens.Control.minHit
        return ZStack(alignment: .trailing) {
            Capsule(style: .continuous)
                .fill(.clear)
                .frame(width: volumeOpen ? openWidth : Tokens.Control.minHit, height: Tokens.Control.minHit)
                // not interactive glass: its press effect swells the capsule
                .glass(in: Capsule(style: .continuous))
            if volumeOpen {
                // each change keeps it open (the idle timer starts over)
                VolumeTrack(onAdjust: { actions.volumeOpen(true) })
                    .frame(width: track)
                    .padding(.trailing, Tokens.Control.minHit + Tokens.Spacing.s2)
                    .transition(.opacity)
            }
            Button { actions.volumeOpen(!volumeOpen) } label: {
                // its waves show the level; the box never changes size
                VolumeSpeaker()
                    .font(Tokens.Typography.icon)
                    .foregroundStyle(Tokens.Colors.onMedia)
                    .frame(width: Tokens.Control.minHit, height: Tokens.Control.minHit)
                    .contentShape(Rectangle())
            }
            // the track names itself («Громкость»); the button says what it does
            .accessibilityLabel(volumeOpen ? L10n.hideVolume : L10n.showVolume)
        }
        .frame(width: openWidth, height: Tokens.Control.minHit, alignment: .trailing)
    }

    private var center: some View {
        // the system player's transport: Liquid Glass circles (system regular glass: the Liquid Glass setting applies)
        // that light up under the finger, one glass layer for the row; the
        // dimmed frame behind the chrome keeps the white glyphs legible
        GlassGroup(spacing: Tokens.Spacing.s2) {
            HStack(spacing: Tokens.Spacing.s10) {
                Button(action: actions.back) {
                    Image(systemName: "gobackward.10").font(Tokens.Typography.videoSeek).skipSymbolCentred().glassCircle(Tokens.Control.videoSeek)
                }
                .accessibilityLabel(L10n.back10)
                Button(action: actions.togglePlay) {
                    // the symbol follows the tap (wantsPlay), not the buffering
                    PlayPauseIcon(playing: state.playing, waiting: state.waiting, font: Tokens.Typography.videoPlay, size: Tokens.Control.videoPlay)
                        .glassCircle(Tokens.Control.videoPlay)
                }
                .tapFeedback()
                .accessibilityLabel(state.playing ? L10n.pause : L10n.watch)
                Button(action: actions.forward) {
                    Image(systemName: "goforward.10").font(Tokens.Typography.videoSeek).skipSymbolCentred().glassCircle(Tokens.Control.videoSeek)
                }
                .accessibilityLabel(L10n.forward10)
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(Tokens.Colors.onMedia)
    }

    /// The open volume has the row to itself (a phone held upright).
    private var volumeAlone: Bool { compact && volumeOpen }

    private var bottom: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.s2) {
            HStack(alignment: .bottom, spacing: Tokens.Spacing.s3) {
                VStack(alignment: .leading, spacing: Tokens.Spacing.s0_5) {
                    if let context = state.contextLine {
                        Text(context)
                            .font(Tokens.Typography.playerContext)
                            .foregroundStyle(Tokens.Colors.onMedia)
                            .lineLimit(1)
                    }
                    // one line, cut at the end (the TV app): a long name never pushes the timeline down
                    Text(state.titleLine)
                        .font(Tokens.Typography.playerTitle)
                        .foregroundStyle(Tokens.Colors.onMedia)
                        .lineLimit(1)
                }
                // the largest sizes would push the controls off a short screen
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                PlayerMoreMenu(model: state.tracks, qualityLabel: state.qualityLabel, shown: controlsShown, actions: actions.tracks)
                    .equatable()
            }
            VideoScrubber(state: state, clock: clock, onSeek: actions.seek, onScrubbing: actions.scrubbing)
            if state.hasNextEpisode {
                HStack(spacing: Tokens.Spacing.s2) {
                    Button(L10n.upNext, action: actions.nextEpisode)
                        .mediaButtonStyle(.capsule)
                }
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, Tokens.Spacing.s5)
        .padding(.bottom, Tokens.Spacing.s4)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { actions.bottomHeight($0) }
    }

    private func tool(_ systemImage: String, label: String, action: @escaping () -> Void) -> some View {
        tool(Image(systemName: systemImage)
                .font(Tokens.Typography.pageSubtitle)
                .foregroundStyle(Tokens.Colors.onMedia)
                .iconGlyph(),
             label: label, action: action)
    }

    /// A round tool over the picture with a glyph of the palette's own (`SendToTVIcon`).
    private func tool(_ glyph: some View, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { glyph }
            .mediaButtonStyle(.circle)
            .accessibilityLabel(label)
    }
}

/// The timeline: elapsed on the left, remaining on the right, a thin track
/// with the reachable part lighter. Seeks only when the drag ends, so a
/// transcoded stream restarts once (web Scrubber.tsx).
struct Scrubber: View {
    var time: Double
    var total: Double
    var reachableEnd: Double
    /// The video's timeline: «14:21 ─── −11:29» on one line (the TV app);
    /// music keeps the times under the bar.
    var inlineTimes = false
    /// The file's scrub previews: the frame of the dragged time shows above
    /// the bar (web Scrubber.tsx); nil: none.
    var preview: TrickplayPreview? = nil
    /// The full audio player: a thicker bar, cut at the chapters' starts.
    var thick = false
    var cuts: [Double] = []
    /// A song's played part is softer than white (Apple Music).
    var quiet = false
    /// A book: what stands over the finger while the timeline is held (the
    /// chapter at that second). Set, the held bar and its times also grow.
    var chapterTitle: ((Double) -> String?)? = nil
    var onSeek: (Double) -> Void
    var onScrubbing: (Bool) -> Void

    @State private var drag: Double?
    /// Where the finger let go, until the player gets there: the line stays
    /// put instead of springing back to the old time while the seek runs.
    @State private var target: Double?

    /// A book's timeline under the finger.
    private var grown: Bool { chapterTitle != nil && drag != nil }

    /// The player has reached a seek's target (or close enough).
    static func reached(_ time: Double, target: Double) -> Bool { abs(time - target) < 1.5 }
    /// A seek that never gets there (it failed): the line follows the player again.
    static let targetTimeout: Duration = .seconds(10)

    var body: some View {
        let shown = drag ?? target ?? time
        Group {
            if inlineTimes {
                // large Dynamic Type: the times go under the bar rather than squeeze it
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Tokens.Spacing.s3) {
                        Text(L10n.clock(shown))
                            .font(Tokens.Typography.rowDetail)
                            .foregroundStyle(Tokens.Colors.onMedia2)
                            .accessibilityHidden(true)
                        bar
                            .frame(minWidth: Tokens.Control.videoInlineBar)
                        Text("\u{2212}" + L10n.clock(max(total - shown, 0)))
                            .font(Tokens.Typography.rowDetail)
                            .foregroundStyle(Tokens.Colors.onMedia2)
                            .accessibilityHidden(true)
                    }
                    stacked(shown)
                }
            } else {
                stacked(shown)
            }
        }
        .onChange(of: time) { _, t in
            if let target, Self.reached(t, target: target) { self.target = nil }
        }
        // another track or episode: its own time
        .onChange(of: total) { target = nil }
        .task(id: target) {
            guard target != nil, (try? await Task.sleep(for: Self.targetTimeout)) != nil else { return }
            target = nil
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.position)
        .accessibilityValue(L10n.clock(shown) + L10n.partOf + L10n.clock(total))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: onSeek(total > 0 ? min(total, time + VideoPlayerController.skip) : time + VideoPlayerController.skip)
            case .decrement: onSeek(max(0, time - VideoPlayerController.skip))
            @unknown default: break
            }
        }
    }

    /// The bar over «14:21 … −11:29».
    private func stacked(_ shown: Double) -> some View {
        VStack(spacing: Tokens.Spacing.s1) {
            bar
            HStack {
                Text(L10n.clock(shown))
                Spacer()
                Text("\u{2212}" + L10n.clock(max(total - shown, 0)))
            }
            .font(grown ? Tokens.Typography.heldDigits : thick ? Tokens.Typography.smallDigits : Tokens.Typography.rowDetail)
            .foregroundStyle(grown ? Tokens.Colors.onMedia : quiet ? Tokens.Colors.vibrantFaint
                             : thick ? Tokens.Colors.onMedia3 : Tokens.Colors.onMedia2)
            .blendMode(quiet ? .plusLighter : .normal)
            .padding(.horizontal, grown ? -Tokens.Control.trackHeldGrow : 0)
            // the 44 pt touch strip of the bar overlaps the labels' gap
            .padding(.top, -Tokens.Spacing.s3)
            // a held book's times stand a little lower; nothing under them moves
            .offset(y: grown ? Tokens.Spacing.s0_5 : 0)
            .accessibilityHidden(true)
        }
    }

    private var bar: some View {
        let shown = drag ?? target ?? time
        return ThinBar(fraction: fraction(shown), buffered: fraction(reachableEnd), held: drag != nil,
                       thick: thick, cuts: cuts, quiet: quiet,
                       track: !thick ? Tokens.Colors.videoTrack : chapterTitle == nil ? Tokens.Colors.mediaFill : Tokens.Colors.mediaTrack,
                       onChange: { x in
                           // no length, no scale to drag along (the bar would seek to 0)
                           guard total > 0 else { return }
                           if drag == nil { onScrubbing(true) }
                           drag = x * total
                       },
                       onEnd: { x in
                           guard total > 0 else { return }
                           target = x * total
                           drag = nil
                           onScrubbing(false)
                           onSeek(x * total)
                       },
                       // no seek: the line goes back to the player's time
                       onCancel: {
                           guard drag != nil else { return }
                           drag = nil
                           onScrubbing(false)
                       })
            .frame(height: Tokens.Control.minHit)
            .overlay(alignment: .topLeading) { previewOverlay }
            .overlay(alignment: .topLeading) { calloutOverlay }
            // inside the padding, so the overlays measure the grown bar
            .padding(.horizontal, grown ? -Tokens.Control.trackHeldGrow : 0)
            .motion(.easeOut(duration: Tokens.Duration.instant), value: grown)
    }

    /// The chapter and time of the finger, standing on a book's held bar.
    @ViewBuilder private var calloutOverlay: some View {
        if let drag, let chapterTitle, total > 0 {
            GeometryReader { geo in
                let outset = Tokens.Control.calloutOutset
                let thumb = geo.size.width * fraction(drag)
                ScrubCallout(title: chapterTitle(drag), time: L10n.clock(drag), thumb: thumb, track: geo.size.width)
                    .alignmentGuide(.leading) { [shape = ScrubCallout.shape(thumb: thumb, track: geo.size.width)] d in
                        -(shape.placement(width: d.width).x + outset)
                    }
                    .frame(width: geo.size.width + 2 * outset, height: 0, alignment: .bottomLeading)
                    .offset(x: -outset, y: (geo.size.height - Tokens.Control.audioTrackHeld) / 2 - Tokens.Control.calloutGap)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    /// The frame of the dragged time, standing on the bar and kept inside it at its ends.
    @ViewBuilder private var previewOverlay: some View {
        if let drag, let preview, total > 0, let tile = preview.index.tile(at: drag) {
            GeometryReader { geo in
                let card = Tokens.Control.trickplayWidth + 2 * Tokens.Spacing.s1
                let x = min(max(geo.size.width * fraction(drag) - card / 2, 0), max(geo.size.width - card, 0))
                TrickplayCard(preview: preview, tile: tile, time: drag)
                    .fixedSize()
                    .frame(width: geo.size.width, height: 0, alignment: .bottomLeading)
                    .offset(x: x)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private func fraction(_ t: Double) -> Double {
        guard total > 0 else { return 0 }
        return min(max(t / total, 0), 1)
    }
}

/// «Следующая серия · С1, Э2» in the last 30 s of an episode.
struct UpNextCard: View {
    var code: String
    var title: String
    var onPlay: () -> Void
    var onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.s2) {
            Text(L10n.upNextEyebrow(code))
                .font(Tokens.Typography.eyebrow)
                .foregroundStyle(Tokens.Colors.label2)
            Text(title)
                .font(Tokens.Typography.subsection)
                .foregroundStyle(Tokens.Colors.label)
                .lineLimit(2)
            ActionRow {
                ActionButton(L10n.watch, systemImage: "play.fill", role: .primary, size: .compact, action: onPlay)
                ActionButton(L10n.hide, role: .quiet, size: .compact, action: onDismiss)
            }
        }
        .padding(Tokens.Spacing.s4)
        .frame(maxWidth: Tokens.Control.sheetMinWidth, alignment: .leading)
        .glass(in: RoundedRectangle(cornerRadius: Tokens.Radius.card, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.upNext)
    }
}

/// The skip pills over the video, bottom-right above the timeline (web
/// SkipControls): «Пропустить пересказ / вступление», «Следующая серия»
/// (filling while it counts down) beside «Смотреть титры», «Пропустить
/// титры»; the note of an automatic skip with «Вернуть» over them.
/// VideoPlayerController decides what shows (`SkipTracker`).
struct SkipPills: View {
    var pill: SkipPill?
    var note: SkipNote?
    var onPill: (SkipPill) -> Void = { _ in }
    var onWatchCredits: () -> Void = {}
    var onUndo: () -> Void = {}
    /// An iPhone on its side with the controls up: «Смотреть титры» is a ✕, clear of the «+10» button.
    var tight = false

    /// A pill's height.
    static let height = Tokens.Control.minHit

    var body: some View {
        VStack(alignment: .trailing, spacing: Tokens.Spacing.s2) {
            if let note { noteView(note) }
            if let pill { pillView(pill) }
        }
        .buttonStyle(.plain)
        // VoiceOver hears a pill come up (it shows on its own, over a hidden chrome)
        .onChange(of: pill.map(Self.label), initial: true) { _, label in
            if let label { AccessibilityNotification.Announcement(label).post() }
        }
    }

    static func label(_ pill: SkipPill) -> String {
        switch pill {
        case .skip(.recap, _, _): L10n.skipRecap
        case .skip: L10n.skipIntro
        case .next: L10n.upNext
        case .skipCredits: L10n.skipCredits
        }
    }

    @ViewBuilder private func pillView(_ pill: SkipPill) -> some View {
        switch pill {
        case let .next(fill):
            ActionRow {
                if tight {
                    Button(action: onWatchCredits) { Image(systemName: "xmark") }
                        .mediaButtonStyle(.circle)
                        .accessibilityLabel(L10n.watchCredits)
                } else {
                    Button(L10n.watchCredits, action: onWatchCredits).mediaButtonStyle(.capsule)
                }
                Button { onPill(pill) } label: {
                    Label(Self.label(pill), systemImage: "play.fill")
                }
                .buttonStyle(CountdownButtonStyle(fill: fill))
                .keyboardShortcut(.defaultAction)
                .accessibilityLabel(Self.label(pill))
                .accessibilityHint(fill == nil ? "" : L10n.nextStartsByItself)
            }
            .fixedSize()
        case let .skip(_, _, fill), let .skipCredits(_, _, fill):
            // white, the words alone (the TV app); it fills while it waits to skip by itself
            Button(Self.label(pill)) { onPill(pill) }
            .buttonStyle(CountdownButtonStyle(fill: fill))
            .keyboardShortcut(.defaultAction)
            .accessibilityLabel(Self.label(pill))
        }
    }

    private func noteView(_ note: SkipNote) -> some View {
        let text = note.kind == .recap ? L10n.recapSkipped : L10n.introSkipped
        return HStack(spacing: Tokens.Spacing.s2) {
            Text(text)
                .font(Tokens.Typography.buttonSmall)
                .foregroundStyle(Tokens.Colors.label)
                .lineLimit(1)
            // Enter takes it back when no pill holds the key (web: action ??= undo)
            if pill == nil {
                ActionButton(L10n.skipUndo, size: .compact, action: onUndo).keyboardShortcut(.defaultAction)
            } else {
                ActionButton(L10n.skipUndo, size: .compact, action: onUndo)
            }
        }
        .padding(.leading, Tokens.Spacing.s4)
        .padding(Tokens.Spacing.s1)
        .glass(in: Capsule(style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(text)
        .onAppear { AccessibilityNotification.Announcement(text).post() }
    }
}

/// A skip pill: the white capsule, its bright part growing left to right
/// while it counts down to what it does by itself.
private struct CountdownButtonStyle: ButtonStyle {
    /// 0…1 while it counts down; nil: no countdown.
    var fill: Double?

    func makeBody(configuration: Configuration) -> some View {
        let shape = Capsule(style: .continuous)
        configuration.label
            .labelStyle(.titleAndIcon)
            .font(ControlSize.compact.font)
            .lineLimit(1)
            .foregroundStyle(Tokens.Colors.labelInverse)
            .padding(.horizontal, Tokens.Spacing.s4)
            .frame(minHeight: Tokens.Control.minHit)
            .background {
                ZStack(alignment: .leading) {
                    shape.fill(fill == nil ? Tokens.Colors.label : Tokens.Colors.label2)
                    if let fill {
                        GeometryReader { g in
                            Rectangle().fill(Tokens.Colors.label).frame(width: g.size.width * min(max(fill, 0), 1))
                        }
                    }
                }
                .clipShape(shape)
                .opacity(configuration.isPressed ? 0.85 : 1)
            }
            .contentShape(shape)
            .pressScale(configuration.isPressed)
    }
}

/// «Не удалось воспроизвести» (or what failed) with the reason, «Повторить»
/// and ✕.
struct PlayerErrorPanel: View {
    var title = L10n.playFailed
    var detail: String?
    var onRetry: () -> Void
    var onClose: () -> Void

    var body: some View {
        VStack(spacing: Tokens.Spacing.s3) {
            Image(systemName: "exclamationmark.triangle")
                .font(Tokens.Typography.heroSymbol)
                .foregroundStyle(Tokens.Colors.label2)
            Text(title)
                .font(Tokens.Typography.pageSubtitle.weight(.semibold))
                .foregroundStyle(Tokens.Colors.label)
                .multilineTextAlignment(.center)
            if let detail, !detail.isEmpty {
                Text(detail)
                    .font(Tokens.Typography.meta)
                    .foregroundStyle(Tokens.Colors.label2)
                    .multilineTextAlignment(.center)
            }
            ActionButton(L10n.retry, role: .primary, size: .compact, action: onRetry)
                .padding(.top, Tokens.Spacing.s2)
        }
        .padding(Tokens.Spacing.s6)
        .frame(maxWidth: Tokens.Control.panelWidth)
        // ✕ in the corner, as everywhere else (never a «Закрыть» word button)
        .overlay(alignment: .topTrailing) {
            IconButton(systemImage: "xmark", label: L10n.close, size: .compact, action: onClose)
                .padding(Tokens.Spacing.s2)
        }
        .glass(in: RoundedRectangle(cornerRadius: Tokens.Radius.sheet, style: .continuous))
        .accessibilityAddTraits(.isModal)
    }
}

/// A kid's «Экранное время» is over (or outside the allowed hours): the
/// server's friendly message, no retry; ✕ closes the player.
struct ScreenTimePanel: View {
    var message: String
    var onClose: () -> Void

    var body: some View {
        VStack(spacing: Tokens.Spacing.s3) {
            Image(systemName: "moon.stars")
                .font(Tokens.Typography.heroSymbol)
                .foregroundStyle(Tokens.Colors.accent)
            Text(L10n.screenTimeOverTitle)
                .font(Tokens.Typography.pageSubtitle.weight(.semibold))
                .foregroundStyle(Tokens.Colors.label)
                .multilineTextAlignment(.center)
            Text(message)
                .font(Tokens.Typography.meta)
                .foregroundStyle(Tokens.Colors.label2)
                .multilineTextAlignment(.center)
        }
        .padding(Tokens.Spacing.s6)
        .frame(maxWidth: Tokens.Control.panelWidth)
        .overlay(alignment: .topTrailing) {
            IconButton(systemImage: "xmark", label: L10n.close, size: .compact, action: onClose)
                .padding(Tokens.Spacing.s2)
        }
        .glass(in: RoundedRectangle(cornerRadius: Tokens.Radius.sheet, style: .continuous))
        .accessibilityAddTraits(.isModal)
    }
}

/// «Осталось 5 минут — скоро пора отдохнуть»: the toast before a kid's
/// screen time ends.
struct ScreenTimeToast: View {
    var text: String

    var body: some View {
        Label(text, systemImage: "clock")
            .font(Tokens.Typography.meta)
            .foregroundStyle(Tokens.Colors.label)
            .padding(.horizontal, Tokens.Spacing.s4)
            .padding(.vertical, Tokens.Spacing.s2)
            .glass(in: Capsule())
            .accessibilityAddTraits(.updatesFrequently)
    }
}

/// PiP and AirPlay in one glass capsule, as in the Apple TV app (the video
/// and the live player's top row).
struct PlayerRouteCapsule<RouteButton: View>: View {
    var canPictureInPicture: Bool
    var pictureInPicture: () -> Void
    @ViewBuilder var routeButton: () -> RouteButton

    var body: some View {
        HStack(spacing: 0) {
            if canPictureInPicture {
                Button(action: pictureInPicture) {
                    Image(systemName: "pip.enter")
                        .font(Tokens.Typography.pageSubtitle)
                        .foregroundStyle(Tokens.Colors.onMedia)
                        .frame(width: Tokens.Control.minHit + Tokens.Spacing.s2, height: Tokens.Control.minHit)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.pictureInPicture)
            }
            routeButton()
                .frame(width: Tokens.Control.minHit + Tokens.Spacing.s2, height: Tokens.Control.minHit)
                .opticallyCentered("route.capsule")
        }
        .padding(.horizontal, Tokens.Spacing.s1)
        .glass(in: Capsule(style: .continuous), interactive: true)
    }
}

extension Task where Success == Void, Failure == Never {
    /// A timer of the players' chrome: `action` after `delay`, unless the
    /// task is cancelled first (each restart cancels the one before).
    static func after(_ delay: Duration, _ action: @escaping @MainActor () -> Void) -> Task {
        Task { @MainActor in
            try? await Task<Never, Never>.sleep(for: delay)
            guard !Task<Never, Never>.isCancelled else { return }
            action()
        }
    }
}
