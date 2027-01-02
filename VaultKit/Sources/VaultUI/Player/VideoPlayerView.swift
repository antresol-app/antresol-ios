import MediaAccessibility
import SwiftUI
import VaultCore
#if os(macOS)
import AppKit
#endif

/// The full-screen player: the picture (or the AirPlay placeholder),
/// subtitles, the chrome that hides after 3 s of playback (not while a track menu is open or VoiceOver is on),
/// the up-next card and the error panel. While on screen the controller is
/// the app's command target (Space, ←/→, ⌘W).
struct VideoPlayerView: View {
    var controller: VideoPlayerController
    var model: AppModel

    static let hideAfter: Duration = .seconds(3)
    /// The open volume closes after this long untouched.
    static let volumeIdle: Duration = .seconds(5)

    /// Whether the controls and the volume capsule show (timers aside).
    @State private var ui = VideoChromeVisibility()
    @State private var scrubbing = false
    /// A track menu is open: the chrome stays up.
    @State private var menu = PlayerMenuHold()
    /// Closes the volume after `volumeIdle` untouched.
    @State private var volumeHold: Task<Void, Never>?
    @State private var hideTask: Task<Void, Never>?
    /// Lets go of the menu after `PlayerMenuHold.holdMax` if its close never came.
    @State private var menuHold: Task<Void, Never>?
    @State private var isFullScreen = false
    /// The Mac window this player is in (the full-screen button acts on it).
    @State private var windowHost = MacWindowHost()
    /// The chrome's bottom panel, measured (it grows with Dynamic Type): the subtitles and the up-next card keep clear of it.
    @State private var bottomPanel: CGFloat = 0
    /// The chrome's top row with its padding (measured; the watch-together capsule sits under it).
    @State private var topRow: CGFloat = Tokens.Control.minHit + Tokens.Spacing.s3
    @Environment(\.scenePhase) private var scenePhase
    @State private var captionStyle = CaptionStyle.current()
    /// «Продолжить на TV»: the TVs, asked once when the player opens.
    @State private var sendTo: SendToTVModel?
    /// «Смотреть вместе»: the sheet that asks the family, the reactions' row, and the microphone's explanation.
    @State private var inviting: TogetherInviteModel?
    @State private var reacting = false
    /// The balance panel («Звук») under the together capsule is open.
    @State private var sounding = false
    @State private var micAlert = false
    /// A skip pill is up: the subtitles keep clear of it.
    @State private var pillShown = false
    /// From the pills to the corner while the controls are hidden: more on iPad and Mac (the TV app).
    private var pillMargin: CGFloat {
        #if os(iOS)
        horizontalSizeClass == .regular && verticalSizeClass == .regular ? Tokens.Spacing.s16 : Tokens.Spacing.s5
        #else
        Tokens.Spacing.s10
        #endif
    }
    /// An iPhone on its side.
    private var lowScreen: Bool {
        #if os(iOS)
        verticalSizeClass == .compact
        #else
        false
        #endif
    }
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    #endif
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.accessibilitySwitchControlEnabled) private var switchControl

    /// What else holds the controls up.
    private var held: Bool {
        VideoChromeVisibility.held(paused: !controller.wantsPlay, scrubbing: scrubbing, menuOpen: menu.open,
                                   failed: controller.error != nil, assistive: voiceOver || switchControl)
    }

    private var shown: Bool {
        #if DEBUG
        if DemoMode.hidesControls { return false }
        #endif
        return ui.shown(held: held)
    }

    var body: some View {
        ZStack {
            Tokens.Colors.stage.ignoresSafeArea()
            picture
                .ignoresSafeArea()
            Color.clear
                .contentShape(Rectangle())
                #if os(macOS)
                // the double click first, or the single tap always wins
                .onTapGesture(count: 2) { windowHost.toggleFullScreen() }
                .onTapGesture { surfaceTapped() }
                .onContinuousHover { phase in
                    if case .active = phase { poke() }
                }
                #else
                .onTapGesture { surfaceTapped() }
                #endif
            chrome
                .opacity(shown ? 1 : 0)
                .allowsHitTesting(shown)
                .motion(.easeInOut(duration: Tokens.Duration.brisk), value: shown)
            // over the chrome's dimming (under it the lines turned grey), at
            // the frame's bottom edge, clear of the controls while they show
            VideoSubtitles(controller: controller, lifted: shown || pillShown, style: captionStyle,
                           liftedInset: shown ? SubtitleOverlay.liftedInset(panel: bottomPanel, pills: controller.upNext != nil)
                               : pillMargin + SkipPills.height + SubtitleOverlay.gap)
                .motion(.easeInOut(duration: Tokens.Duration.brisk), value: shown)
                .onReceive(NotificationCenter.default.publisher(for: Notification.Name(kMACaptionAppearanceSettingsChangedNotification as String))) { _ in
                    captionStyle = .current()
                }
                .onChange(of: scenePhase) { _, p in if p == .active { captionStyle = .current() } }
            // once a second as well: the pill's 8 s alone and the note's 6 s
            // run out while the clock ticks or not (paused, a stall); an
            // automatic skip's 2 s fill is drawn between the ticks
            TimelineView(.periodic(from: .now, by: controller.skipCounting ? 1.0 / 30 : 1)) { context in
                let pill = controller.skipPill(controlsShown: shown, now: context.date)
                SkipPills(pill: pill,
                          note: controller.skipNote(now: context.date),
                          onPill: { controller.activateSkip($0) },
                          onWatchCredits: { controller.dismissCredits() },
                          onUndo: { controller.undoSkip() },
                          tight: shown && lowScreen)
                    .padding(.horizontal, shown ? Tokens.Spacing.s5 : pillMargin)
                    .padding(.bottom, shown ? 0 : pillMargin)
                    // over the panel while the controls show, else in the corner (the TV app)
                    .padding(.bottom, shown ? SubtitleOverlay.liftedInset(panel: bottomPanel, pills: true) : 0)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .motion(.easeInOut(duration: Tokens.Duration.brisk), value: pill == nil)
                    .motion(.easeInOut(duration: Tokens.Duration.brisk), value: shown)
                    .onChange(of: pill != nil, initial: true) { _, on in pillShown = on }
            }
            VideoUpNext(controller: controller, panel: shown ? bottomPanel : nil)
                .motion(.easeInOut(duration: Tokens.Duration.brisk), value: shown)
            if let warning = controller.screenWarning, controller.screenOver == nil {
                ScreenTimeToast(text: L10n.screenTimeWarning(warning))
                    .padding(.top, Tokens.Spacing.s16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .transition(.opacity)
            }
            if let notice = sendTo?.notice {
                SendToTVToast(notice: notice)
                    .id(notice.id)
                    .padding(.top, Tokens.Spacing.s16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .transition(.opacity)
                    .task(id: notice.id) {
                        try? await Task.sleep(for: notice.isError ? SendToTVModel.errorNoticeFor : SendToTVModel.noticeFor)
                        sendTo?.clearNotice(notice.id)
                    }
            }
            togetherOverlay
            TogetherInvitationLayer(model: model)
            if let over = controller.screenOver {
                Tokens.Colors.scrim.ignoresSafeArea()
                ScreenTimePanel(message: over, onClose: { controller.close() })
                    .padding(Tokens.Spacing.s4)
            } else if controller.error != nil {
                Tokens.Colors.scrim.ignoresSafeArea()
                PlayerErrorPanel(title: controller.error ?? L10n.playFailed, detail: controller.errorDetail,
                                 onRetry: { Task { await controller.retry() } },
                                 onClose: { controller.close() })
                    .padding(Tokens.Spacing.s4)
            }
            // the habit's voice is still gathering: a stream instead, the viewer's own pick
            if let instead = controller.instead, controller.screenOver == nil {
                InsteadButton(instead: instead) {
                    controller.close()
                    instead.start()
                }
                .padding(.bottom, shown ? SubtitleOverlay.liftedInset(panel: bottomPanel, pills: true) : pillMargin)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            }
        }
        // opened right after the password, the keyboard's room was still taken from the bottom:
        // the title and the scrubber hung in the middle of the screen
        .ignoresSafeArea(.keyboard)
        // a swipe down closes it as ✕ does (not while the scrubber or a menu holds the finger)
        .swipeDownToClose(enabled: !scrubbing && !menu.open) { controller.close() }
        .preferredColorScheme(.dark)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.playerAria(controller.title))
        // VoiceOver's escape (two-finger Z)
        .accessibilityAction(.escape) { controller.close() }
        .onAppear {
            model.videoAppeared()
            Task { await model.refreshTogetherConfig() }
            if sendTo == nil { sendTo = SendToTVModel(controller: controller) }
            controller.pip.onRestore = { poke() }
            poke()
        }
        .onDisappear {
            hideTask?.cancel()
            menuHold?.cancel()
            volumeHold?.cancel()
            controller.pip.onRestore = nil
            model.videoDisappeared(controller)
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background:
                controller.enteredBackground()
            case .active:
                #if os(iOS)
                // back from the home screen with PiP up: the video returns here
                controller.pip.returnedToApp(playerOpen: !controller.isClosed)
                #endif
            default:
                break
            }
        }
        .onChange(of: controller.wantsPlay) { _, playing in
            if playing { poke() }
        }
        #if os(iOS)
        // a side button (or Control Center) moved the volume: the controls
        // stay as they are, the system HUD shows the level (the TV app)
        .onChange(of: SystemVolume.shared.outsideChanges) {
            ui.systemVolumeChanged()
        }
        #endif
        .tracksMacFullScreen($isFullScreen, host: windowHost)
        // the TVs once; whether what plays can be sent, each time something else loads
        .task(id: SendKey(title: controller.title, subtitle: controller.subtitle, ready: controller.response != nil)) {
            if sendTo == nil { sendTo = SendToTVModel(controller: controller) }
            await sendTo?.load()
        }
        .sheet(isPresented: Binding(get: { sendTo?.picking ?? false }, set: { if !$0 { sendTo?.picking = false } }),
               onDismiss: { poke() }) {
            SendToTVPicker(targets: sendTo?.targets ?? [],
                           onPick: { target in Task { await sendTo?.send(target) } },
                           onClose: { sendTo?.picking = false })
                // as tall as its TVs, not a mostly empty half
                .fittedSheet(rows: sendTo?.targets.count ?? 0)
        }
        .sheet(item: $inviting, onDismiss: { poke() }) { invite in
            TogetherInviteSheetHost(model: invite, onStarted: { inviting = nil }, onClose: { inviting = nil })
                .halfSheet()
        }
        .alert(L10n.togetherMicDenied, isPresented: $micAlert) {
            #if os(iOS)
            Button(L10n.pairOpenSettings) { if let url = L10n.appSettingsURL { openURL(url) } }
            #endif
            Button(L10n.cancel, role: .cancel) {}
        } message: {
            Text(L10n.togetherMicDeniedHint)
        }
        .onChange(of: model.together?.view.micHint) { _, hint in
            if let hint, hint > 0 { micAlert = true }
        }
        // «Озвучка и источник…»: the way's own choice, over the picture (the page's sheet is under this cover)
        .sheet(item: Binding(get: { model.playerWayPicker }, set: { if $0 == nil { model.wayPicker = nil } }),
               onDismiss: { model.wayPickerDismissed(); poke() }) { picker in
            WayPickerSheet(picker: picker, onClose: { model.closeWayPicker() })
                .halfSheet()
        }
    }

    @ViewBuilder private var picture: some View {
        if let route = controller.externalRoute {
            ExternalPlaybackPlaceholder(routeName: route)
        } else {
            PlayerLayerView(player: controller.engine.avPlayer, pip: controller.pip)
        }
    }

    private var chrome: some View {
        var state = controller.chromeState(clock: false)
        state.isFullScreen = isFullScreen
        return PlayerChrome(state: state, clock: { controller.clock }, volumeOpen: ui.volumeOpen, controlsShown: shown, actions: .init(
            close: { controller.close() },
            back: { controller.step(-1); poke() },
            forward: { controller.step(1); poke() },
            togglePlay: { controller.togglePlay(); poke() },
            seek: { t in Task { await controller.seek(to: t) }; poke() },
            scrubbing: { scrubbing = $0 },
            tracks: .init(
                audio: { i in menu.release(); Task { await controller.chooseAudio(i) }; poke() },
                dialogue: { on in menu.release(); Task { await controller.chooseDialogue(on) }; poke() },
                subtitle: { i in menu.release(); Task { await controller.chooseSubtitle(i) }; poke() },
                quality: { q in menu.release(); Task { await controller.chooseQuality(q) }; poke() },
                source: { menu.release(); controller.chooseSource(); poke() },
                autoSkip: { kind, on in controller.setAutoSkip(kind, on); poke() },
                subtitleOffset: { ms in controller.setSubtitleOffset(ms); poke() },
                family: { id in menu.release(); Task { await controller.jumpToFamily(id) }; poke() },
                familyBack: { menu.release(); Task { await controller.returnFromFamily() }; poke() },
                presented: { open in
                    menuHold?.cancel()
                    if open {
                        _ = menu.presented(true)
                        // iOS does not always tell a menu went away: never hold the controls for good
                        menuHold = .after(PlayerMenuHold.holdMax) {
                            menu.release()
                            poke()
                        }
                    } else if menu.presented(false) {
                        poke()
                    }
                }),
            pictureInPicture: { controller.pip.toggle() },
            fullScreen: { windowHost.toggleFullScreen() },
            nextEpisode: { Task { await controller.playNext() }; poke() },
            sendToTV: sendTo?.visible == true ? { Task { await sendTo?.tap() }; poke() } : nil,
            together: togetherTool ? { inviting = TogetherInviteModel(controller: controller, model: model); poke() } : nil,
            volumeOpen: { open in open ? openVolume() : closeVolume() },
            bottomHeight: { bottomPanel = $0 },
            topHeight: { topRow = $0 }
        )) {
            RoutePickerView(player: controller.engine.avPlayer)
        }
        // the scrub previews' sheets load as the server's images do
        .environment(\.apiClient, controller.deps.api)
    }

    /// «Смотреть вместе» is offered: the server has the voice, the player plays a library title (streamed or a saved
    /// copy) and is not in a session.
    private var togetherTool: Bool {
        model.togetherAvailable && model.together == nil && controller.canWatchTogether
            && controller.error == nil && !model.isOffline
    }

    /// The capsule, the waiting card, who speaks and what was done, the floating reactions and the lines about the
    /// session. The capsule hides with the player's buttons (variant A of the mock), and who speaks is told only
    /// while they are hidden; the actions' captions, the reactions and the waiting card stay as they are.
    @ViewBuilder private var togetherOverlay: some View {
        if let together = model.together {
            let state = together.view
            ZStack {
                // a tap anywhere else closes the balance card
                if sounding {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { sounding = false; poke() }
                        .accessibilityHidden(true)
                }
                if let waiting = state.waiting {
                    TogetherWaitCard(names: waiting.names, rows: waiting.rows, canStartWithout: waiting.canStartWithout,
                                     onStartWithout: { together.startWithout() })
                        .padding(Tokens.Spacing.s4)
                }
                VStack(alignment: .center, spacing: Tokens.Spacing.s2) {
                    if shown {
                        TogetherCapsule(members: state.members, speaking: state.speaking, micOn: state.micOn, micDenied: state.micDenied,
                                        offline: state.offline, voiceReady: state.link == .connected, soundOpen: sounding,
                                        balance: Binding(get: { together.balance }, set: { together.setBalance($0); poke() }),
                                        onSound: { sounding.toggle(); reacting = false; poke() },
                                        onMic: { Task { await together.toggleMic() }; poke() },
                                        onReact: { reacting.toggle(); sounding = false; poke() },
                                        onLeave: { model.leaveTogether(videoPlays: true) })
                            .transition(.opacity)
                    } else if let speaker = state.members.first(where: { state.speaking.contains($0.id) && $0.id != together.me.id }) {
                        TogetherNote(text: L10n.togetherSpeaking(speaker.name), member: speaker, speaking: true)
                            .transition(.opacity)
                    }
                    if let caption = state.caption {
                        TogetherNote(text: Self.caption(caption), member: state.members.first { $0.id == caption.memberId })
                            .id(caption.id)
                            .transition(.opacity)
                    }
                    Spacer(minLength: 0)
                }
                // under the chrome's top row while it shows (its measured height: a Mac's title bar and an iPad's
                // window controls move it), centred like the system's SharePlay controls
                .padding(.top, shown ? TogetherCapsule.top(below: topRow) : 0)
                .padding(.horizontal, TogetherCapsule.inset)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                TogetherFloatingReactions(items: state.reactions)
                    .padding(Tokens.Spacing.s5)
                    .padding(.bottom, shown ? bottomPanel : 0)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                // the five, in a row at the bottom right, clear of the chrome's own controls
                if reacting {
                    TogetherReactionPicker(emojis: TogetherProtocol.reactions) { emoji in
                        together.react(emoji)
                        reacting = false
                    }
                    .padding(Tokens.Spacing.s5)
                    .padding(.bottom, shown ? bottomPanel : 0)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .transition(.opacity)
                }
            }
            .motion(.easeInOut(duration: Tokens.Duration.brisk), value: shown)
            .motion(.easeInOut(duration: Tokens.Duration.quick), value: reacting)
            .motion(.easeInOut(duration: Tokens.Duration.quick), value: sounding)
            .motion(.easeInOut(duration: Tokens.Duration.quick), value: state.caption)
            // the row goes with the buttons that opened it
            .onChange(of: shown) { _, visible in
                if !visible { reacting = false; sounding = false }
            }
        }
        if let line = model.together?.view.notice?.text ?? model.togetherNotice?.text {
            Toast(text: line, systemImage: "info.circle")
                .padding(.horizontal, Tokens.Spacing.gutter)
                .padding(.top, Tokens.Spacing.s16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .transition(.opacity)
                .id(line)
                .task(id: model.togetherNotice?.id) {
                    guard let id = model.togetherNotice?.id else { return }
                    try? await Task.sleep(for: AppModel.togetherNoticeFor)
                    model.clearTogetherNotice(id)
                }
        }
    }

    static func caption(_ caption: TogetherCaption) -> String {
        switch caption.kind {
        case .pause: L10n.togetherCaptionPause(caption.name)
        case .play: L10n.togetherCaptionPlay(caption.name)
        case .seek: L10n.togetherCaptionSeek(caption.name)
        case .next: L10n.togetherCaptionNext(caption.name)
        }
    }

    /// What «Продолжить на TV» looks at again when it changes (another episode, another stream, its answer).
    private struct SendKey: Hashable {
        var title: String
        var subtitle: String?
        var ready: Bool
    }

    /// A tap on a touch screen shows or hides the controls; a click on the
    /// Mac plays or pauses (web VideoPlayer surface).
    private func surfaceTapped() {
        #if os(macOS)
        controller.togglePlay()
        poke()
        #else
        // a tap beside an open menu only closes it (the TV app): hiding the
        // controls with it left «…» behind while the menu folded back into it
        if menu.tapped() {
            menuHold?.cancel()
            poke()
            return
        }
        // the open volume closes with the controls (it never pins them)
        volumeHold?.cancel()
        ui.tapped(playing: controller.wantsPlay, held: held)
        if ui.visible { poke() } else { hideTask?.cancel() }
        #endif
    }

    /// Opens the volume (or keeps it open on a touch): it closes after
    /// `volumeIdle` untouched, as a track menu lets go after `PlayerMenuHold.holdMax`.
    private func openVolume() {
        ui.openVolume()
        volumeHold?.cancel()
        volumeHold = .after(Self.volumeIdle) { closeVolume() }
    }

    private func closeVolume() {
        volumeHold?.cancel()
        if ui.closeVolume() { poke() }
    }

    /// Shows the controls and hides them again after 3 s.
    private func poke() {
        ui.show()
        hideTask?.cancel()
        hideTask = .after(Self.hideAfter) { ui.hide() }
    }
}

/// The cues on screen. A view of its own: the cue follows the file's clock, the player's page does not.
private struct VideoSubtitles: View {
    var controller: VideoPlayerController
    var lifted: Bool
    var style: CaptionStyle
    var liftedInset: CGFloat

    var body: some View {
        SubtitleOverlay(lines: controller.activeCueLines, lifted: lifted, style: style, videoSize: controller.videoSize,
                        liftedInset: liftedInset)
    }
}

/// The up-next card in an episode's last seconds (it too follows the clock).
private struct VideoUpNext: View {
    var controller: VideoPlayerController
    /// The chrome's bottom panel, to keep clear of; nil: the chrome is hidden.
    var panel: CGFloat?

    var body: some View {
        if controller.showsUpNext, let next = controller.upNext {
            UpNextCard(code: next.code, title: next.title,
                       onPlay: { Task { await controller.playNext() } },
                       onDismiss: { controller.upNextDismissed = true })
                .padding(Tokens.Spacing.s5)
                .padding(.bottom, panel.map { SubtitleOverlay.liftedInset(panel: $0, pills: true) } ?? 0)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        }
    }
}
