import SwiftUI
import VaultCore
#if os(macOS)
import AppKit
#endif

/// What the live chrome shows (LivePlayerView builds it; snapshots fake it).
struct LiveChromeState: Equatable {
    var channel: Channel
    var program: ChannelProgram?
    var next: ChannelProgram?
    var now: Date
    var canZap: Bool
    /// The channel strip: the list channel up / down walks, by number.
    var guide: [Channel] = []
    var canPictureInPicture = false
    /// The Mac: «Во весь экран».
    var showsFullScreen = false
    var isFullScreen = false
    /// «Аудио и субтитры»: the programme's entries (nil: not known yet) and the ones playing.
    var audio: [ChannelTrack]?
    var subtitles: [ChannelTrack]?
    var audioSelected: ChannelTrack?
    var subtitleSelected: ChannelTrack?
    /// «Качество» (the film player's rows; empty: no section) and the pick's name.
    var qualities: [TracksModel.QualityRow] = []
    var qualityLabel: String?
    /// More than 10 s behind the live edge (a pause): «В эфир» instead of «ПРЯМОЙ ЭФИР».
    var behindLive = false
    /// A phone on its side: «Выйти из полноэкранного режима» at the bottom-right (it turns the phone upright).
    var phoneFullScreen = false

    /// «23:15–23:45».
    var timeRange: String? {
        program.map { ChannelLines.clock($0.start) + "–" + ChannelLines.clock($0.end) }
    }

    /// «Далее 23:45 · Смешные люди · S1 E6».
    var nextLine: String? {
        next.map { L10n.tvNextAt(ChannelLines.clock($0.start), $0.fullTitle) }
    }

    var tracks: LiveTracks {
        LiveTracks(audio: audio, subtitles: subtitles, audioSelected: audioSelected?.name, subtitleSelected: subtitleSelected?.name,
                   qualities: qualities, qualityLabel: qualityLabel)
    }
}

/// What of the live chrome is up: the controls with the channel banner, by
/// the film player's own rules (`VideoChromeVisibility`: up on a poke, gone
/// `LivePlayerView.hideAfter` later unless held — the channel starting,
/// failed or paused, a menu open —, a tap hides them while playing and shows
/// them otherwise), and the channel guide at the leading side (TiviMate's
/// list: «Каналы» or a swipe from the left), which holds the controls until
/// it is closed, a channel is picked or the picture tapped.
struct LiveOverlay: Equatable {
    var chrome = VideoChromeVisibility()
    var guide = false

    /// A tap on the picture: an open guide goes with the controls; otherwise the film player's tap.
    mutating func tapped(playing: Bool, held: Bool) {
        if guide {
            guide = false
            chrome.hide()
        } else {
            chrome.tapped(playing: playing, held: held)
        }
    }
    /// A poke (a control used, the Mac's pointer, the picture came): the controls up.
    mutating func show() { chrome.show() }
    /// «Каналы», a swipe: the guide in or out, the controls up.
    mutating func guideToggled() {
        guide.toggle()
        chrome.show()
    }
    /// A new channel: its banner comes up (the guide folds away after a pick).
    mutating func zapped() {
        guide = false
        chrome.show()
    }
    /// The timer ran out: the controls go, an open guide stays (and holds them).
    mutating func timedOut() { chrome.hide() }

    /// The banner and the buttons show.
    func showsBanner(held: Bool) -> Bool { guide || chrome.shown(held: held) }
    func showsGuide() -> Bool { guide }
    /// Up without a hold (the next tap hides them while playing).
    var visible: Bool { guide || chrome.visible }
}

/// The play / pause circle in the middle of the picture (the system
/// player's), shown on a tap for a few seconds and kept while paused.
struct LiveTransport: View {
    var playing: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: playing ? "pause.fill" : "play.fill")
        }
        .mediaButtonStyle(.transport)
        .accessibilityLabel(playing ? L10n.pause : L10n.play)
        .accessibilityIdentifier("live-play-pause")
    }
}

/// The channel's info (Apple TV's live banner): «10 · Комедии» with LIVE,
/// the programme, its time with the thin progress and «до 21:40», and
/// what is next — copy over the picture's dimmed foot, no tile, no card.
struct LiveBanner: View {
    var state: LiveChromeState
    /// «В эфир» (shown while behind the live edge).
    var goLive: () -> Void = {}
    /// The channel's star right after the name and its badge (nil: none).
    var favorite: (() -> Void)?
    /// A phone on its side: «Выйти из полноэкранного режима» at the end of
    /// the last row (the film player's «…» place), its circle centred on the
    /// programme's time and progress. The star is not above it: it sits by the
    /// name at the header's start, so the trailing column is this button's alone.
    var fullScreen: (() -> Void)?
    #if os(iOS)
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    private var short: Bool { verticalSizeClass == .compact }
    #else
    private let short = false
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.s1) {
            HStack(spacing: Tokens.Spacing.s2) {
                ChannelLogo(url: state.channel.logoUrl, fallback: state.channel.logoAlt, name: state.channel.name,
                            height: Tokens.Control.channelLogoBanner, onMedia: true)
                Text(L10n.channelLabel(number: state.channel.number, name: state.channel.name))
                    .font(Tokens.Typography.cardTitle.monospacedDigit())
                    .foregroundStyle(Tokens.Colors.onMedia2)
                    .lineLimit(1)
                // a long name gives way first: the badge and the star stay whole
                if state.behindLive {
                    GoLiveBadge(action: goLive).fixedSize().layoutPriority(1)
                } else {
                    Badge.live.fixedSize().layoutPriority(1)
                }
                if let favorite {
                    LiveFavoriteButton(on: state.channel.favorite, action: favorite)
                        // the 44-pt target, not the row's height; its side inset is the
                        // glyph's air, so the star sits a name-to-badge step from the badge
                        .padding(.vertical, -Tokens.Spacing.s3)
                        .padding(.leading, -Tokens.Spacing.s2)
                        .fixedSize()
                        .layoutPriority(1)
                }
                // keeps the row leading-aligned: the star follows the name, not the edge
                Spacer(minLength: 0)
            }
            if let program = state.program {
                Text(program.title)
                    .font(Tokens.Typography.pageTitle)
                    .foregroundStyle(Tokens.Colors.onMedia)
                    .lineLimit(short ? 1 : 2)
                if let subtitle = program.subtitle {
                    Text(subtitle)
                        .font(Tokens.Typography.subsection)
                        .foregroundStyle(Tokens.Colors.onMedia2)
                        .lineLimit(1)
                }
                HStack(spacing: Tokens.Spacing.s3) {
                    if let range = state.timeRange {
                        Text(range)
                            .font(Tokens.Typography.rowDetail)
                            .foregroundStyle(Tokens.Colors.onMedia2)
                            .fixedSize()
                    }
                    ThinProgress(value: program.progress(at: state.now), onMedia: true)
                        .frame(maxWidth: Tokens.Control.progressWidth)
                    Text(L10n.tvUntil(ChannelLines.clock(program.end)))
                        .font(Tokens.Typography.rowDetail)
                        .foregroundStyle(Tokens.Colors.onMedia2)
                        .fixedSize()
                    exitFullScreen
                }
                .padding(.top, Tokens.Spacing.s0_5)
                if let next = state.nextLine, !short {
                    Text(next)
                        .font(Tokens.Typography.rowSubtitle)
                        .foregroundStyle(Tokens.Colors.onMedia2)
                        .lineLimit(1)
                }
            } else {
                HStack(spacing: Tokens.Spacing.s3) {
                    Text(L10n.tvNothing)
                        .font(Tokens.Typography.subsection)
                        .foregroundStyle(Tokens.Colors.onMedia2)
                    exitFullScreen
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // the largest sizes would push it off a short screen
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        // «В эфир» stays a button of its own
        .accessibilityElement(children: state.behindLive || favorite != nil || fullScreen != nil ? .contain : .combine)
        .accessibilityIdentifier("live-info")
    }

    @ViewBuilder private var exitFullScreen: some View {
        if let fullScreen {
            Spacer(minLength: 0)
            LiveFullScreenButton(isFullScreen: true, glass: true, action: fullScreen)
        }
    }
}

/// The live player held upright (the TV app's, YouTube's): under the
/// picture and its info, the list it walks fills the rest of the screen as
/// the «ТВ» list's rows — number, still, logo and name, what is on with its
/// thin progress; the channel on screen is tinted and kept in view.
struct LiveChannelList: View {
    var channels: [Channel]
    var current: Int64
    var now: Date
    var onChoose: (Channel) -> Void
    /// The programmes' stills at the rows' end (not in the narrow side guide).
    var stills = true

    /// The row at the top when the list comes to the channel on screen: two
    /// before it, so it shows with its neighbours (the first rows: from the top).
    private var anchorRow: Int64 {
        guard let i = channels.firstIndex(where: { $0.id == current }) else { return current }
        return channels[max(0, i - 2)].id
    }

    /// The widest number (the most digits; 8 is the widest digit): the
    /// number column fits it, so the rows start at the info's margin.
    private var widestNumber: Int? {
        channels.map { String($0.number).count }.max().map { Int(String(repeating: "8", count: $0)) ?? 0 }
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(channels) { channel in
                        let on = channel.id == current
                        Button { onChoose(channel) } label: {
                            ChannelListRow(channel: channel, now: now, playing: on, still: stills, numberWidest: widestNumber)
                                // the info's margin above it (LivePlayerView.uprightInfo), not the page gutter
                                .padding(.horizontal, Tokens.Spacing.s4)
                                .padding(.vertical, Tokens.Spacing.s2)
                                .background(on ? Tokens.Colors.fill4 : Color.clear)
                        }
                        .buttonStyle(.plain)
                        .id(channel.id)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollIndicators(.hidden)
            // rows come to rest whole at the top edge (none cut under the info)
            .scrollTargetBehavior(.viewAligned)
            .onAppear { proxy.scrollTo(anchorRow, anchor: .top) }
            .onChange(of: current) { proxy.scrollTo(anchorRow, anchor: .top) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.tvChannelList)
        .accessibilityIdentifier("live-channel-list")
    }
}

/// The channel guide at the leading side over the picture (a phone on its
/// side, iPad, Mac; TiviMate's list): the list's rows on glass, the
/// channel on screen tinted and in view; a pick switches and folds it.
struct LiveSideGuide: View {
    var channels: [Channel]
    var current: Int64
    var now: Date
    var onChoose: (Channel) -> Void

    var body: some View {
        LiveChannelList(channels: channels, current: current, now: now, onChoose: onChoose, stills: false)
            .padding(.vertical, Tokens.Spacing.s2)
            .frame(width: Tokens.Control.liveSideGuideWidth)
            .frame(maxHeight: .infinity)
            .glass(in: RoundedRectangle(cornerRadius: Tokens.Radius.sheet, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: Tokens.Radius.sheet, style: .continuous))
            .accessibilityIdentifier("live-side-guide")
    }
}

/// «Аудио и субтитры» of a channel: the programme's voices
/// («Русский — LostFilm») and subtitle languages from the API, the playing
/// ones ticked. Equatable: the chrome re-renders every few seconds, and a
/// menu rebuilt while open flickers.
struct LiveTracks: Equatable {
    var audio: [ChannelTrack]?
    var subtitles: [ChannelTrack]?
    var audioSelected: String?
    var subtitleSelected: String?
    /// «Качество», as the film player's «…» lists it (empty: none).
    var qualities: [TracksModel.QualityRow] = []
    /// «Авто · 720p».
    var qualityLabel: String?

    /// More entries than a phone's menu shows at once (a channel carries up
    /// to 8 voices and 6 subtitle languages): «Аудио» and «Субтитры» become
    /// submenus, each naming its pick (the system player's own layout).
    var nested: Bool { (audio?.count ?? 0) + (subtitles.map { $0.count + 1 } ?? 0) > LiveTracksMenu.flatLimit }
}

struct LiveTracksMenu: View, Equatable {
    var tracks: LiveTracks
    var chooseAudio: (ChannelTrack) -> Void = { _ in }
    var chooseSubtitle: (ChannelTrack?) -> Void = { _ in }
    var chooseQuality: (String) -> Void = { _ in }
    var presented: (Bool) -> Void = { _ in }

    /// The most entries shown flat, in two sections.
    static let flatLimit = 8

    static func == (a: LiveTracksMenu, b: LiveTracksMenu) -> Bool { a.tracks == b.tracks }

    private var subtitlesOn: Bool { tracks.subtitleSelected != nil }

    /// An entry's lines: the voice as the title, its language under it
    /// («Русский — LostFilm» → «LostFilm» / «Русский»), so a long list of
    /// one language's studios reads at a glance and stays one line each.
    static func lines(_ t: ChannelTrack) -> (title: String, detail: String?) {
        let parts = t.label.components(separatedBy: " — ")
        guard parts.count >= 2, let first = parts.first, !first.isEmpty else { return (t.label, nil) }
        let rest = parts.dropFirst().joined(separator: " — ")
        return rest.isEmpty ? (t.label, nil) : (rest, first)
    }

    private var audioPick: ChannelTrack? { tracks.audio?.first { $0.name == tracks.audioSelected } }
    private var subtitlePick: ChannelTrack? { tracks.subtitles?.first { $0.name == tracks.subtitleSelected } }

    var body: some View {
        Menu {
            Group {
                if tracks.audio == nil && tracks.subtitles == nil {
                    Text(L10n.tvTracksUnknown)
                } else if tracks.audio?.isEmpty != false && tracks.subtitles?.isEmpty != false {
                    Text(L10n.tvTracksNone)
                }
                if tracks.nested {
                    if let audio = tracks.audio, !audio.isEmpty {
                        Menu {
                            audioItems(audio)
                        } label: {
                            Text(L10n.audioHeading)
                            Text(audioPick?.label ?? "")
                        }
                        .accessibilityIdentifier("live-tracks-audio")
                    }
                    if let subs = tracks.subtitles, !(subs.isEmpty && tracks.audio?.isEmpty != false) {
                        Menu {
                            subtitleItems(subs)
                        } label: {
                            Text(L10n.subtitlesHeading)
                            Text(subtitlePick?.label ?? L10n.subtitlesOff)
                        }
                        .accessibilityIdentifier("live-tracks-subtitles")
                    }
                    if !tracks.qualities.isEmpty {
                        Menu {
                            qualityItems
                        } label: {
                            Text(L10n.quality)
                            Text(tracks.qualityLabel ?? "")
                        }
                        .accessibilityIdentifier("live-tracks-quality")
                    }
                } else {
                    if let audio = tracks.audio, !audio.isEmpty {
                        Section(L10n.audioHeading) { audioItems(audio) }
                    }
                    if let subs = tracks.subtitles, !(subs.isEmpty && tracks.audio?.isEmpty != false) {
                        Section(L10n.subtitlesHeading) { subtitleItems(subs) }
                    }
                    if !tracks.qualities.isEmpty {
                        Section(L10n.quality) { qualityItems }
                    }
                }
            }
            .onAppear { presented(true) }
            .onDisappear { presented(false) }
        } label: {
            Image(systemName: subtitlesOn ? "captions.bubble.fill" : "captions.bubble")
                .opticallyCentered("captions.bubble")
                .font(Tokens.Typography.pageSubtitle)
                .foregroundStyle(Tokens.Colors.onMedia)
                .iconGlyph()
        }
        .mediaButtonStyle(.circle)
        .menuIndicator(.hidden)
        .menuOrder(.fixed)
        .fixedSize()
        .accessibilityLabel(L10n.tvAudioAndSubtitles)
        .accessibilityValue([audioPick?.label, subtitlePick?.label, tracks.qualityLabel].compactMap { $0 }.joined(separator: ", "))
        .accessibilityIdentifier("live-tracks")
    }

    /// The voices, a cleaned one not a row of its own: «Очищенный перевод»
    /// under them turns it on for the chosen voice (the film player's switch).
    @ViewBuilder private func audioItems(_ audio: [ChannelTrack]) -> some View {
        let current = audio.first { $0.name == tracks.audioSelected }
        let cleanedOn = current?.cleanedOf != nil
        let baseName = current?.cleanedOf ?? tracks.audioSelected
        let twin = { (name: String?) in audio.first { $0.cleanedOf != nil && $0.cleanedOf == name } }
        ForEach(audio.filter { $0.cleanedOf == nil }) { t in
            toggle(t, on: t.name == baseName) { chooseAudio((cleanedOn ? twin(t.name) : nil) ?? t) }
        }
        if let tw = twin(baseName) {
            Toggle(L10n.cleanedToggle, isOn: Binding(get: { cleanedOn }, set: { _ in
                chooseAudio(cleanedOn ? (audio.first { $0.name == baseName } ?? tw) : tw)
            }))
        }
    }

    /// The film player's «Качество» rows (PlayerMoreMenu): the title, its detail line.
    @ViewBuilder private var qualityItems: some View {
        ForEach(tracks.qualities) { q in
            Toggle(isOn: Binding(get: { q.checked }, set: { _ in if !q.checked { chooseQuality(q.id) } })) {
                Text(q.title)
                if let detail = q.detail, !detail.isEmpty { Text(detail) }
            }
            .disabled(q.disabled)
        }
    }

    @ViewBuilder private func subtitleItems(_ subs: [ChannelTrack]) -> some View {
        Toggle(L10n.subtitlesOff, isOn: Binding(get: { !subtitlesOn }, set: { _ in if subtitlesOn { chooseSubtitle(nil) } }))
        ForEach(subs) { t in
            toggle(t, on: t.name == tracks.subtitleSelected) { chooseSubtitle(t) }
        }
    }

    private func toggle(_ t: ChannelTrack, on: Bool, action: @escaping () -> Void) -> some View {
        let l = Self.lines(t)
        return Toggle(isOn: Binding(get: { on }, set: { _ in if !on { action() } })) {
            Text(l.title)
            if let detail = l.detail { Text(detail) }
        }
        .accessibilityLabel(t.label)
    }
}

/// What the live chrome's controls do (LivePlayerView wires them).
struct LiveActions {
    var close: () -> Void = {}
    var choose: (Channel) -> Void = { _ in }
    var pictureInPicture: () -> Void = {}
    var fullScreen: () -> Void = {}
    var favorite: () -> Void = {}
    var chooseAudio: (ChannelTrack) -> Void = { _ in }
    var chooseSubtitle: (ChannelTrack?) -> Void = { _ in }
    var chooseQuality: (String) -> Void = { _ in }
    /// A menu opened (true) or closed: the chrome stays up meanwhile.
    var menuPresented: (Bool) -> Void = { _ in }
    /// «В эфир».
    var goLive: () -> Void = {}
    /// «Каналы»: the side guide in or out.
    var toggleGuide: () -> Void = {}
}

/// The live player's top bar: ✕ on the leading side; «Аудио и субтитры»,
/// AirPlay and Picture in Picture on the trailing side (and «Во весь
/// экран» on the Mac); the star is in the banner. Four controls at most:
/// it fits the narrowest phone (320 pt) at any text size, so nothing ever
/// pushes the player wider than the screen. Channel up / down is a
/// vertical swipe on the picture, the channel strip and ↑/↓ — not buttons.
struct LiveTopBar<RouteButton: View>: View {
    var state: LiveChromeState
    var actions: LiveActions
    @ViewBuilder var routeButton: () -> RouteButton
    /// How far the row starts to clear an iPad window's controls.
    @State private var windowControls: CGFloat = 0

    var body: some View {
        HStack(alignment: .center, spacing: Tokens.Spacing.s3) {
            Button(action: actions.close) { Image(systemName: "xmark").iconGlyph() }
                .mediaButtonStyle(.circle)
                .accessibilityLabel(L10n.closePlayer)
            if state.guide.count > 1 {
                Button(action: actions.toggleGuide) { Image(systemName: "list.bullet").iconGlyph() }
                    .mediaButtonStyle(.circle)
                    .accessibilityLabel(L10n.tvChannelList)
                    .accessibilityIdentifier("live-guide-button")
            }
            Spacer(minLength: 0)
            GlassGroup(spacing: Tokens.Spacing.s1) {
                HStack(spacing: Tokens.Spacing.s3) {
                    LiveTracksMenu(tracks: state.tracks, chooseAudio: actions.chooseAudio,
                                   chooseSubtitle: actions.chooseSubtitle, chooseQuality: actions.chooseQuality,
                                   presented: actions.menuPresented)
                        .equatable()
                    routeButton()
                        .frame(width: Tokens.Control.minHit, height: Tokens.Control.minHit)
                        .glass(in: Circle())
                    if state.canPictureInPicture {
                        MediaCircleButton(systemImage: "pip.enter", label: L10n.pictureInPicture, action: actions.pictureInPicture)
                    }
                    if state.showsFullScreen {
                        Button(action: actions.fullScreen) {
                            Image(systemName: state.isFullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                                .iconGlyph()
                        }
                        .mediaButtonStyle(.circle)
                        .accessibilityLabel(state.isFullScreen ? L10n.exitFullScreen : L10n.fullScreen)
                    }
                }
            }
        }
        .buttonStyle(.plain)
        // the row never asks for more than the screen: its controls are fixed, the gap gives
        .frame(maxWidth: .infinity)
        // an iPad window's own controls sit in the top-leading corner
        .clearsWindowControls($windowControls)
        // the film player's top row (PlayerChrome): the same insets from the
        // safe area as the info at the bottom, so both share their edges
        .padding(.horizontal, Tokens.Spacing.s5)
        .padding(.top, Tokens.Spacing.s3 + MacTitlebar.clearance(fullScreen: state.isFullScreen))
        .padding(.bottom, Tokens.Spacing.s2)
    }
}

/// The live player's chrome over the picture (a phone on its side, iPad,
/// Mac): the top bar, the channel's info at the bottom and, at the
/// leading side under the bar, the channel guide (TiviMate's list). Each
/// part shows as the player says (`controls`, `banner`, `guide`); the
/// banner slides in from the bottom, the guide from the leading edge.
/// A phone held upright lays the parts out around the picture instead
/// (LivePlayerView). A leaf composite (snapshots `app-c-live-chrome`,
/// `app-c-live-guide`).
struct LiveChrome<RouteButton: View>: View {
    typealias Actions = LiveActions

    var state: LiveChromeState
    var controls = true
    var banner = true
    var guide = false
    var actions: Actions
    @ViewBuilder var routeButton: () -> RouteButton
    @Environment(\.horizontalSizeClass) private var sizeClass
    private var compact: Bool { sizeClass == .compact }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var showsGuide: Bool { guide && state.guide.count > 1 }

    var body: some View {
        VStack(spacing: 0) {
            LiveTopBar(state: state, actions: actions, routeButton: routeButton)
                .opacity(controls ? 1 : 0)
                .allowsHitTesting(controls)
            HStack(alignment: .bottom, spacing: Tokens.Spacing.s4) {
                if showsGuide {
                    LiveSideGuide(channels: state.guide, current: state.channel.id, now: state.now, onChoose: actions.choose)
                        .transition(reduceMotion ? .opacity : .move(edge: .leading).combined(with: .opacity))
                }
                VStack(spacing: 0) {
                    Spacer(minLength: Tokens.Spacing.s4)
                    bottom
                }
            }
            // the guide's edge under ✕
            .padding(.leading, showsGuide ? Tokens.Spacing.s5 : 0)
            .padding(.bottom, Tokens.Spacing.s4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            // the frame dims while the controls show, as in the film player
            Tokens.Colors.scrimLight
                .ignoresSafeArea()
                .opacity(controls ? 1 : 0)
                .allowsHitTesting(false)
        }
        .background {
            VStack(spacing: 0) {
                LinearGradient(colors: [Tokens.Colors.scrimHeavy, .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: Tokens.Control.scrimTop)
                    .opacity(controls ? 1 : 0)
                Spacer(minLength: 0)
                LinearGradient(colors: [.clear, Tokens.Colors.scrim, Tokens.Colors.scrimHeavy], startPoint: .top, endPoint: .bottom)
                    .frame(height: Tokens.Control.liveScrimBanner)
                    .opacity(banner ? 1 : 0)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }
        // the controls come and go as the film player's (VideoPlayerView): one fade
        .motion(.easeInOut(duration: Tokens.Duration.brisk), value: controls)
        .motion(.easeInOut(duration: Tokens.Duration.brisk), value: banner)
        // a new channel's banner slides in
        .motion(.spring(duration: Tokens.Duration.sheet), value: state.channel.id)
        .motion(.spring(duration: Tokens.Duration.sheet), value: guide)
    }

    private var bottom: some View {
        HStack(alignment: .bottom, spacing: Tokens.Spacing.s3) {
            if banner {
                // shown and hidden with the controls: the film player's fade, no slide
                ZStack {
                    // the phone's full screen is its side: «back upright» at the
                    // info's last row's trailing edge (the star is by the name)
                    LiveBanner(state: state, goLive: actions.goLive, favorite: actions.favorite,
                               fullScreen: state.phoneFullScreen ? actions.fullScreen : nil)
                        // a new channel's banner slides in, the old one fades
                        .id(state.channel.id)
                        .transition(reduceMotion ? .opacity : .asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity),
                                                                          removal: .opacity))
                }
                .frame(maxWidth: compact || showsGuide || state.phoneFullScreen ? .infinity : Tokens.Control.liveBannerWidth,
                       alignment: .leading)
                .transition(.opacity)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Tokens.Spacing.s5)
    }
}

/// A channel live, full screen: the picture (two while a zap holds the
/// last frame under the new channel's start), the chrome that fades 3 s
/// after the last poke while it plays (the film player's timer and tap), «Канал запускается…» while the
/// channel starts and the server's words with «Повторить» when it cannot
/// be shown — always inside the picture. A tap shows the controls (and on
/// a picture over the whole screen the banner with the mini-guide), or
/// hides them; a vertical swipe (touch) or ↑/↓ (Mac) switches the channel.
/// A phone held upright puts the controls on the picture at the top and
/// the channel's info and the list under it (the TV app's); «Во
/// весь экран» or turning the phone shows the picture over the whole screen.
struct LivePlayerView: View {
    var controller: LivePlayerController
    var model: AppModel

    /// The film player's timing: the controls go 3 s after the last poke
    /// (an open menu holds them as there, `PlayerMenuHold`).
    static let hideAfter = VideoPlayerView.hideAfter

    @State private var overlay = LiveOverlay()
    /// The centre play / pause came with a tap (it goes with the controls; kept while paused).
    @State private var transportShown = false
    @State private var hideTask: Task<Void, Never>?
    /// Lets go of the menu after `PlayerMenuHold.holdMax` if its close never came.
    @State private var menuHold: Task<Void, Never>?
    @State private var isFullScreen = false
    /// The Mac window this player is in (the full-screen button acts on it).
    @State private var windowHost = MacWindowHost()
    @Environment(\.scenePhase) private var scenePhase

    private var failed: String?? {
        if case .failed(let message) = controller.phase { return .some(message) }
        return nil
    }

    /// A menu is open: the chrome stays up (the film player's hold).
    @State private var menu = PlayerMenuHold()
    /// The swipe down that closes the player.
    @State private var swipe = SwipeDown()

    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.accessibilitySwitchControlEnabled) private var switchControl
    /// The controls and the centre play / pause stay up: hidden they are out of reach.
    private var assistive: Bool { voiceOver || switchControl }

    /// The banner stays while the channel starts, fails or is paused, a menu is open or VoiceOver is on.
    private var held: Bool {
        VideoChromeVisibility.held(paused: controller.phase != .playing || !controller.wantsPlay, menuOpen: menu.open, assistive: assistive)
    }

    private var controlsShown: Bool { overlay.showsBanner(held: held) }

    private var layers: [PlayerEngine] {
        // the next channel under the held picture: it shows once the held one goes
        [controller.incoming, controller.engine].compactMap { $0 }
    }

    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    /// A phone held upright: the picture at the top with its controls on
    /// it, the channel's info and the list under it.
    private var upright: Bool { sizeClass == .compact && verticalSizeClass == .regular }
    /// A phone on its side: the picture over the whole screen.
    private var phoneSideways: Bool { PhoneRotation.isPhone && !upright }
    #else
    private let upright = false
    private let phoneSideways = false
    #endif

    /// Upright: the controls on the picture show (a tap, a zap, a pause, a menu).
    private var uprightControls: Bool { controlsShown }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .top) {
                Tokens.Colors.stage.ignoresSafeArea()
                VStack(spacing: 0) {
                    // one picture view whatever the layout (no new layer on rotation, PiP keeps its source)
                    pictureArea
                        .modifier(SwipeDownGesture(state: swipe, enabled: !overlay.showsGuide() && !menu.open) { controller.close() })
                        .frame(height: upright ? geo.size.width * 9 / 16 : nil)
                        .frame(maxHeight: upright ? nil : .infinity)
                        .ignoresSafeArea(.all, edges: upright ? [] : .all)
                    if upright { uprightInfo }
                }
                if !upright {
                    chrome
                    if transportVisible { transport }
                    failurePanel
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .ignoresSafeArea(.keyboard)
        // a swipe down on the picture closes it as ✕ does (the TV app); not over the open side
        // guide or the upright list under the picture, which scroll
        .modifier(SwipeDownMotion(state: swipe))
        .preferredColorScheme(.dark)
        #if os(iOS)
        // the picture over the whole screen: the status bar and the home indicator step aside with the controls
        .statusBarHidden(phoneSideways)
        .persistentSystemOverlays(phoneSideways && !controlsShown ? .hidden : .automatic)
        #endif
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.playerAria(L10n.channelLabel(number: controller.channel.number, name: controller.channel.name)))
        // VoiceOver's escape (two-finger Z): the side guide, then the player
        .accessibilityAction(.escape) {
            if overlay.showsGuide() { overlay.guideToggled(); restartTimer() } else { controller.close() }
        }
        .onAppear {
            model.liveAppeared()
            controller.pip.onRestore = { poke() }
            zapped()
            #if DEBUG
            // demo screenshots: `-VaultLiveGuide 1` opens the side guide
            if UserDefaults.standard.bool(forKey: "VaultLiveGuide") { overlay.guideToggled() }
            #endif
        }
        .onDisappear {
            hideTask?.cancel()
            menuHold?.cancel()
            controller.pip.onRestore = nil
            model.liveDisappeared(controller)
        }
        .onChange(of: controller.channel.id) { zapped() }
        // the picture came: the channel and the programme stay up a moment over it
        .onChange(of: controller.phase) { _, phase in if phase == .playing { restartTimer() } }
        .onChange(of: upright) { poke() }
        .onChange(of: scenePhase) { _, phase in
            #if os(iOS)
            // back from the home screen with PiP up: the picture returns here
            if phase == .active { controller.pip.returnedToApp(playerOpen: !controller.isClosed) }
            #endif
        }
        #if os(macOS)
        .onExitCommand { controller.close() }
        #endif
        .tracksMacFullScreen($isFullScreen, host: windowHost)
    }

    /// The picture with what goes over it: the held frame's dim, the
    /// gestures, upright its controls, «Канал запускается…» and the server's refusal.
    private var pictureArea: some View {
        ZStack {
            Tokens.Colors.stage
            pictures
            if controller.isHolding {
                // the last frame, dimmed, under the new channel's banner
                Tokens.Colors.scrim.allowsHitTesting(false)
            }
            surface
            if upright && failed == nil && uprightControls {
                videoControls
                    .transition(.opacity)
            }
            if controller.phase == .starting {
                LoadingView(label: L10n.tvStarting, captionAfter: .zero, color: Tokens.Colors.onMedia)
                    .allowsHitTesting(false)
            }
            if failed != nil {
                // a swipe beside the panel still switches the channel
                Tokens.Colors.scrim.allowsHitTesting(false)
                // upright the panel sits in the picture; over it (iPad, a phone on its side)
                // it goes above the chrome, whose dim would grey it out
                if upright { failurePanel }
            }
        }
        .clipped()
        // the film player's fade
        .motion(.easeInOut(duration: Tokens.Duration.brisk), value: uprightControls)
    }

    /// Upright: the controls on the picture (`LiveVideoControls`).
    private var videoControls: some View {
        TimelineView(.periodic(from: .now, by: 5)) { context in
            LiveVideoControls(state: state(at: context.date), actions: actions, playing: controller.wantsPlay,
                              transport: controller.phase == .playing && !controller.isHolding,
                              togglePlay: { controller.togglePlay(); poke() }) {
                RoutePickerView(player: controller.engine.avPlayer)
            }
        }
    }

    /// The centre play / pause: with the controls after a tap (with VoiceOver always), and while paused.
    private var transportVisible: Bool {
        controller.phase == .playing && !controller.isHolding && ((transportShown || assistive) && controlsShown || !controller.wantsPlay)
    }

    private var transport: some View {
        LiveTransport(playing: controller.wantsPlay) {
            controller.togglePlay()
            transportShown = true
            poke()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .transition(.opacity)
    }

    /// Why the channel does not show, with «Повторить» and ✕.
    @ViewBuilder private var failurePanel: some View {
        if let message = failed {
            let ext = controller.channel.external
            PlayerErrorPanel(title: ext ? (message ?? L10n.tvExtFailed) : L10n.tvFailed,
                             detail: ext ? L10n.tvExtFailedHint : (message == L10n.tvFailed ? nil : message),
                             onRetry: { controller.retry(); poke() },
                             onClose: { controller.close() })
                .padding(Tokens.Spacing.s4)
        }
    }

    /// Upright: the channel's info under the picture (its star by the
    /// name in the header), then the list's channels as the «ТВ» list's rows.
    private var uprightInfo: some View {
        TimelineView(.periodic(from: .now, by: 5)) { context in
            let s = state(at: context.date)
            VStack(alignment: .leading, spacing: 0) {
                LiveBanner(state: s, goLive: actions.goLive, favorite: actions.favorite)
                    .padding(.horizontal, Tokens.Spacing.s4)
                    .padding(.vertical, Tokens.Spacing.s3)
                if s.guide.count > 1 {
                    LiveChannelList(channels: s.guide, current: s.channel.id, now: s.now, onChoose: actions.choose)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    /// The picture, and the next channel's under it while a zap holds the last frame.
    private var pictures: some View {
        ForEach(layers, id: \.layerID) { engine in
            layer(engine)
        }
    }

    private func layer(_ engine: PlayerEngine) -> some View {
        let next = engine === controller.incoming
        let live = controller
        var ready: (@MainActor () -> Void)?
        if next { ready = { [weak live] in live?.firstFrame(of: engine) } }
        return PlayerLayerView(player: engine.avPlayer, pip: controller.pip, onReadyForDisplay: ready)
    }

    private var chrome: some View {
        TimelineView(.periodic(from: .now, by: 5)) { context in
            LiveChrome(state: state(at: context.date),
                       controls: controlsShown,
                       banner: controlsShown,
                       guide: overlay.showsGuide(),
                       actions: actions) {
                RoutePickerView(player: controller.engine.avPlayer)
            }
        }
    }

    private var actions: LiveActions {
        .init(close: { controller.close() },
              choose: { controller.choose($0); zapped() },
              pictureInPicture: { controller.pip.toggle() },
              fullScreen: { toggleFullScreen() },
              favorite: { controller.toggleFavorite(); poke() },
              chooseAudio: { controller.chooseAudio($0); menu.release(); poke() },
              chooseSubtitle: { controller.chooseSubtitle($0); menu.release(); poke() },
              chooseQuality: { controller.chooseQuality($0); menu.release(); poke() },
              menuPresented: { open in
                  // VideoPlayerView's: iOS does not always tell a menu went away, never hold the controls for good
                  menuHold?.cancel()
                  if open {
                      _ = menu.presented(true)
                      menuHold = .after(PlayerMenuHold.holdMax) {
                          menu.release()
                          poke()
                      }
                  } else if menu.presented(false) {
                      poke()
                  }
              },
              goLive: { controller.goLive(); poke() },
              toggleGuide: { overlay.guideToggled(); restartTimer() })
    }

    /// The Mac: the window's full screen. A phone: its side (the picture
    /// over the whole screen) and back upright.
    private func toggleFullScreen() {
        #if os(iOS)
        PhoneRotation.request(landscape: upright)
        #else
        windowHost.toggleFullScreen()
        #endif
    }

    private func state(at now: Date) -> LiveChromeState {
        let air = controller.onAir(at: now)
        #if os(macOS)
        let showsFullScreen = true
        #else
        let showsFullScreen = false
        #endif
        return LiveChromeState(channel: controller.channel, program: air.now, next: air.next, now: now,
                               canZap: controller.canZap, guide: controller.stripChannels,
                               canPictureInPicture: controller.pip.isPossible,
                               showsFullScreen: showsFullScreen, isFullScreen: isFullScreen,
                               audio: controller.audioTracks(at: now), subtitles: controller.subtitleTracks(at: now),
                               audioSelected: controller.selectedAudio(at: now), subtitleSelected: controller.selectedSubtitle(at: now),
                               qualities: controller.qualityRows, qualityLabel: controller.qualityLabel,
                               behindLive: controller.isBehindLive, phoneFullScreen: phoneSideways)
    }

    /// A tap shows the controls (over the whole screen: the banner with
    /// the mini-guide), or hides them; a click on the Mac plays or pauses,
    /// a double click goes full screen, the pointer brings everything up; a
    /// swipe up switches to the next channel (down closes the player).
    private var surface: some View {
        Color.clear
            .contentShape(Rectangle())
            #if os(macOS)
            .onTapGesture(count: 2) { windowHost.toggleFullScreen() }
            .onTapGesture { controller.togglePlay(); poke() }
            .onContinuousHover { phase in
                if case .active = phase { poke() }
            }
            #else
            .onTapGesture { surfaceTapped() }
            .gesture(DragGesture(minimumDistance: Tokens.Spacing.s5).onEnded { drag in
                let dy = drag.translation.height, dx = drag.translation.width
                // over the whole picture a sideways swipe brings the channel guide in (→) or takes it away (←)
                if !upright, abs(dx) > Tokens.Control.zapSwipe, abs(dx) > abs(dy) {
                    if (dx > 0) != overlay.showsGuide() { overlay.guideToggled(); restartTimer() }
                    return
                }
                // up: the next channel; down closes the player (swipeDownToClose), as in the TV app
                guard dy < 0, abs(dy) > Tokens.Control.zapSwipe, abs(dy) > abs(dx) else { return }
                controller.zap(1)
                zapped()
            })
            #endif
    }

    /// A tap on the picture, as in the film player (VideoPlayerView.surfaceTapped):
    /// beside an open menu it only closes it; otherwise it hides the controls
    /// while playing and shows them (with the centre play / pause) otherwise.
    private func surfaceTapped() {
        if menu.tapped() {
            menuHold?.cancel()
            poke()
            return
        }
        overlay.tapped(playing: controller.wantsPlay, held: held)
        if overlay.visible {
            transportShown = true
            restartTimer()
        } else {
            hideTask?.cancel()
            transportShown = false
        }
    }

    /// A new channel: its banner slides in, then fades.
    private func zapped() {
        overlay.zapped()
        restartTimer()
    }

    /// Shows the controls (at least the banner) and hides them again after 3 s.
    private func poke() {
        overlay.show()
        restartTimer()
    }

    private func restartTimer() {
        hideTask?.cancel()
        hideTask = .after(Self.hideAfter) {
            overlay.timedOut()
            transportShown = false
        }
    }
}

private extension PlayerEngine {
    var layerID: ObjectIdentifier { ObjectIdentifier(self) }
}
