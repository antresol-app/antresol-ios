import SwiftUI
import VaultCore

/// The signed-in app: «Главная», «Кино», «ТВ», «Музыка», «Книги» and the
/// «Поиск» tab in a `TabView` that becomes a sidebar on iPad and Mac (the
/// system chooses: a tab bar on top in iPad portrait, the sidebar in
/// landscape). On iPhone «Поиск» sits apart at the end of the floating tab
/// bar and turns into the search field, as in the TV and Music apps; the
/// tab bar shrinks while a page scrolls down. Each tab has its own
/// NavigationStack; the toolbar carries the downloads badge and the avatar menu.
struct MainView: View {
    @Bindable var model: AppModel
    @Environment(\.horizontalSizeClass) private var sizeClass
    private var compact: Bool { sizeClass == .compact }
    /// The card zoom of each tab's stack (ZoomTransition).
    @Namespace private var zoomNamespace
    @State private var zooms: [MainTab: ZoomTransition] = [:]
    #if os(iOS)
    @AppStorage("tabs.customization") private var customization = TabViewCustomization()
    #endif

    var body: some View {
        TabView(selection: $model.tab) {
            // An iPhone's tab bar shows five items before «Ещё», the search
            // tab among them (checked on iOS 27: five tabs and «Поиск» put
            // «Книги» and «Поиск» under «Ещё»). So on iPhone the five
            // sections are tabs and «Поиск» is the magnifier in every top
            // bar; iPad and Mac have the search tab, first in the sidebar (the TV app).
            if !compact {
                Tab(MainTab.search.title, systemImage: MainTab.search.systemImage, value: MainTab.search, role: .search) {
                    stack(.search)
                }
                #if os(iOS)
                .customizationID(MainTab.search.rawValue)
                #endif
            }
            ForEach(MainTab.numbered, id: \.self) { tab in
                Tab(tab.title, systemImage: tab.systemImage, value: tab) {
                    stack(tab)
                }
                #if os(iOS)
                .customizationID(tab.rawValue)
                .customizationBehavior(tab == .home ? .disabled : .automatic, for: .sidebar, .tabBar)
                #endif
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        #if os(iOS)
        // «Править» in the sidebar: which sections show and in what order
        .tabViewCustomization($customization)
        .tabViewSidebarBottomBar { SidebarProfile(model: model) }
        // selecting «Поиск» focuses the field, as in Music and TV
        .tabViewSearchActivation(.searchTabSelection)
        // «ТВ» keeps the whole bar: its minimised button sat over the list's numbers and the guide's channels
        .tabBarMinimizeBehavior(model.tab == .tv ? .never : .onScrollDown)
        #endif
        .modifier(NowPlayingDim(model: model))
        #if os(iOS)
        .miniPlayerAccessory(model: model)
        #endif
        .onAppear {
            model.setCompactWidth(compact)
            if zooms.isEmpty {
                zooms = Dictionary(uniqueKeysWithValues: MainTab.allCases.map { ($0, ZoomTransition(namespace: zoomNamespace, tab: $0)) })
            }
        }
        .onChange(of: compact) { _, c in model.setCompactWidth(c) }
        .sheet(isPresented: $model.settingsOpen) {
            if let api = model.api {
                SettingsSheet(model: model,
                              playback: model.me?.isKid == true ? nil : PlaybackPrefsModel(load: { try await api.playbackPrefs() },
                                                                                           save: { try await api.setPreferCleaned($0) }),
                              channels: ChannelPrefsModel(load: { try await api.channelPrefs() },
                                                          save: { try await api.setChannelPrefs($0) }),
                              onClose: { model.settingsOpen = false })
            }
        }
        .sheet(isPresented: $model.pairTVOpen) {
            if let pair = PairTVModel.live(model) {
                PairTVSheet(model: pair, onClose: { model.pairTVOpen = false })
            }
        }
        .addToPlaylistSheet(model: model, host: .main)
        // «Смотреть вместе»: an invitation while the app is open (the player draws its own: on the Mac it is an
        // overlay in this window, and two banners would show)
        .overlay { if model.video == nil { TogetherInvitationLayer(model: model) } }
        // a sheet cannot open under the full-screen player: while one is on screen the choice shows over it
        .sheet(item: Binding(get: { model.pageWayPicker }, set: { if $0 == nil { model.wayPicker = nil } }),
               onDismiss: { model.wayPickerDismissed() }) { picker in
            WayPickerSheet(picker: picker, onClose: { model.closeWayPicker() })
                .halfSheet()
        }
        #if os(iOS)
        .fullScreenCover(isPresented: nowPlayingShown) { nowPlaying }
        // the players clear behind: a swipe down shows the app under the shrinking picture
        .fullScreenCover(isPresented: videoShown) { player.presentationBackground(.clear) }
        .fullScreenCover(isPresented: liveShown) { livePlayer.presentationBackground(.clear) }
        .fullScreenCover(isPresented: readerShown) { readerScreen }
        .fullScreenCover(isPresented: trailerShown) { trailerScreen.presentationBackground(.clear) }
        #else
        .overlay {
            // the full player over the window (the video goes on top of it)
            if model.nowPlayingOpen {
                NowPlayingView(model: model)
                    .ignoresSafeArea()
                    .onExitCommand { model.nowPlayingOpen = false }
                    .transition(.move(edge: .bottom))
            }
        }
        .motion(.spring(duration: Tokens.Duration.sheet), value: model.nowPlayingOpen)
        .overlay {
            // the book over the window
            if model.reader != nil {
                readerScreen
                    .ignoresSafeArea()
                    .onExitCommand { model.reader?.close() }
            }
        }
        .overlay {
            if model.video != nil {
                player.ignoresSafeArea()
            }
        }
        .overlay {
            if model.live != nil {
                livePlayer.ignoresSafeArea()
            }
        }
        .overlay {
            if model.trailer != nil {
                trailerScreen.ignoresSafeArea()
            }
        }
        // the sidebar button, «‹», the window's title and the avatar would sit
        // on the picture or the page and under the player's or the reader's own ✕
        .toolbarVisibility(coversWindow ? .hidden : .automatic, for: .windowToolbar)
        #endif
    }

    /// A player, the reader or «Сейчас играет» is over the whole window (the Mac).
    private var coversWindow: Bool {
        model.video != nil || model.live != nil || model.trailer != nil || model.reader != nil || model.nowPlayingOpen
    }

    /// The open book, full screen.
    @ViewBuilder private var readerScreen: some View {
        if let reader = model.reader {
            ReaderScreen(reader: reader)
                // «Следующий том ›» swaps the reader: a fresh screen loads it
                .id(ObjectIdentifier(reader))
                .onAppear { model.readerAppeared() }
                .onDisappear { model.readerDisappeared(reader) }
                .tint(Tokens.Colors.accent)
        }
    }

    #if os(iOS)
    /// «Сейчас играет» as a cover; clear behind, so a swipe down shows the app under it.
    private var nowPlaying: some View {
        NowPlayingView(model: model).presentationBackground(.clear)
    }
    #endif

    /// The video player over everything.
    @ViewBuilder private var player: some View {
        if let video = model.video {
            VideoPlayerView(controller: video, model: model)
                .tint(Tokens.Colors.accent)
        }
    }

    /// A trailer over everything.
    @ViewBuilder private var trailerScreen: some View {
        if let trailer = model.trailer {
            TrailerPlayerView(player: trailer)
                .id(trailer.id)
                .tint(Tokens.Colors.accent)
        }
    }

    /// A channel live over everything.
    @ViewBuilder private var livePlayer: some View {
        if let live = model.live {
            LivePlayerView(controller: live, model: model)
                .tint(Tokens.Colors.accent)
        }
    }

    #if os(iOS)
    private var trailerShown: Binding<Bool> {
        Binding(get: { model.trailer != nil }, set: { if !$0 { model.trailer?.close() } })
    }

    private var liveShown: Binding<Bool> {
        Binding(get: { model.live != nil }, set: { if !$0 { model.live?.close() } })
    }

    private var readerShown: Binding<Bool> {
        Binding(get: { model.reader != nil }, set: { if !$0 { model.reader?.close() } })
    }

    private var videoShown: Binding<Bool> {
        Binding(get: { model.video != nil }, set: { if !$0 { model.video?.close() } })
    }

    private var nowPlayingShown: Binding<Bool> {
        Binding(get: { model.nowPlayingOpen }, set: { if !$0 { model.nowPlayingOpen = false } })
    }
    #endif

    /// Room a page keeps under its last row while the mini player shows.
    static var miniPlayerClearance: CGFloat { Tokens.Spacing.s6 }

    /// The mini player lives in the tab bar's accessory (iOS 26.1+).
    static var accessory: Bool {
        #if os(iOS)
        if #available(iOS 26.1, *) { return true }
        #endif
        return false
    }

    private func path(_ tab: MainTab) -> Binding<[Route]> {
        Binding(get: { model.paths[tab] ?? [] }, set: { model.paths[tab] = $0 })
    }

    private func stack(_ tab: MainTab) -> some View {
        NavigationStack(path: path(tab)) {
            root(tab)
                #if os(iOS)
                // no bar background on a tab's first screen (iOS 26's frosted band and hairline
                // came in under the buttons once a page scrolled); the soft scroll edge stays so
                // the page does not run under the buttons and the clock
                .toolbarBackground(.hidden, for: .navigationBar)
                .scrollEdgeEffectHidden(tab == .home, for: .top)
                .scrollEdgeEffectStyle(.soft, for: .top)
                // those tabs draw their large title as the page's first row (TabTitle): the
                // bar's own slid up over the clock and fought «Кино»'s pinned switch
                .navigationBarTitleDisplayMode(tab == .home || tab == .search ? .automatic : .inline)
                #endif
                .navigationDestination(for: Route.self) { RouteView(route: $0, model: model) }
                .modifier(TabToolbar(model: model, tab: tab, compact: compact))
                .offlineBanner(model.isOffline)
                .wayNotice(model.wayNotice)
        }
        // a pushed page reads it too: on the stack, not on its first screen
        .environment(\.zoomTransition, zooms[tab])
        // a tab behind another does not reload for every library event (reloadOnLibraryChange)
        .environment(\.tabShown, model.tab == tab)
        // «Сейчас играет» is the tab bar's accessory (only toasts float here)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            MiniPlayerBar(model: model, toastOnly: Self.accessory)
        }
        // the last row of every page scrolls clear above the mini player
        .safeAreaPadding(.bottom, Self.accessory && model.audio.content != nil ? Self.miniPlayerClearance : 0)
        .motion(.spring(duration: Tokens.Duration.standard), value: model.audio.content == nil)
    }

    @ViewBuilder private func root(_ tab: MainTab) -> some View {
        switch tab {
        case .home:
            HomeView(model: model)
        case .video:
            BrowseGridView(kinds: ["movie", "series"], model: model)
        case .tv:
            TVHomeView(model: model)
        case .music:
            MusicHomeView(model: model)
        case .books:
            BooksHomeView(model: model)
        case .search:
            // on the Search tab only (iPhone: the tab turns into the field at
            // the bottom); on the TabView it also drew a field atop every tab
            SearchView(model: model, search: model.search)
                .searchable(text: $model.search.query, prompt: model.search.scope.prompt)
                .searchTextAsTyped()
                .searchScopes($model.search.scope) {
                    ForEach(SearchScope.allCases) { Text($0.title).tag($0) }
                }
                .onSubmit(of: .search) { model.search.submitted() }
        }
    }
}

/// The bar of a tab's first screen: the search (iPhone), the downloads badge
/// and the avatar, which on iPad moves to the sidebar's foot while that is open.
/// Inside the tab: only there is `tabBarPlacement` known.
private struct TabToolbar: ViewModifier {
    @Bindable var model: AppModel
    var tab: MainTab
    var compact: Bool
    #if os(iOS)
    @Environment(\.tabBarPlacement) private var placement
    private var avatarInSidebar: Bool { placement == .sidebar }
    #else
    private var avatarInSidebar: Bool { false }
    #endif

    func body(content: Content) -> some View {
        content
            .toolbar {
                #if os(iOS)
                // iPad: the avatar alone at the bar's end went to a row under the tab bar
                if !compact { ToolbarSpacer(.fixed, placement: .topBarTrailing) }
                // no small title in the bar: with no bar background it floated over the posters
                if tab != .home {
                    ToolbarItem(placement: .principal) {
                        Text(verbatim: "").accessibilityHidden(true)
                    }
                }
                #endif
                if compact {
                    ToolbarItem(placement: .primaryAction) {
                        Button { model.select(.search) } label: { Image(systemName: "magnifyingglass") }
                            .accessibilityLabel(L10n.tabSearch)
                            .barItem()
                    }
                    // «Главная»: the search a round button of its own, the avatar apart at the end
                    if tab == .home && model.downloadsCount > 0 { ToolbarSpacer(.fixed, placement: .primaryAction) }
                }
                // only while something is being saved: an empty item still took its place in the bar
                if model.downloadsCount > 0 {
                    ToolbarItem(placement: .primaryAction) {
                        DownloadsBadge(count: model.downloadsCount) { model.open(.downloads) }
                    }
                }
                if !avatarInSidebar {
                    ToolbarSpacer(.fixed, placement: .primaryAction)
                    // its own circle: the bar's shared glass pads an image into an oval
                    ToolbarItem(placement: .primaryAction) {
                        ProfileMenuButton(model: model)
                    }
                    .sharedBackgroundVisibility(.hidden)
                }
            }
    }
}

/// The strip under the navigation bar while the server is unreachable
/// (signed in, browsing): MainView stays, writes are disabled.
struct OfflineBanner: View {
    var body: some View {
        Toast(text: L10n.offlineBanner, systemImage: "wifi.slash")
            .padding(.top, Tokens.Spacing.s2)
    }
}

/// What a way of an addon did, or why it did not, for a moment over the bottom of the page.
struct WayNoticeToast: View {
    var notice: WayNotice

    var body: some View {
        Toast(text: notice.text, systemImage: notice.isError ? "exclamationmark.triangle" : "checkmark.circle")
            .padding(.horizontal, Tokens.Spacing.gutter)
            .padding(.bottom, Tokens.Spacing.s2)
            .accessibilityIdentifier("way-notice")
    }
}

extension View {
    func wayNotice(_ notice: WayNotice?) -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) {
            if let notice { WayNoticeToast(notice: notice).id(notice.id) }
        }
    }

    func offlineBanner(_ offline: Bool) -> some View {
        safeAreaInset(edge: .top, spacing: 0) {
            if offline { OfflineBanner() }
        }
    }
}

/// The library dims behind the full player and brightens as it is dragged
/// down. Not scaled: any scale on the UIKit tab view moves its pages ~10 pt
/// down until it is exactly 1 again, so the library jumped as a swipe
/// finished. A modifier of its own: the drag is read here, so each of its
/// frames redraws this, not the whole `MainView`.
private struct NowPlayingDim: ViewModifier {
    var model: AppModel

    func body(content: Content) -> some View {
        content
            .brightness(model.nowPlayingOpen ? -0.3 * (1 - model.nowPlayingDrag) : 0)
            .motion(.spring(duration: Tokens.Duration.standard), value: model.nowPlayingOpen)
            .motion(NowPlayingDismiss.settle, value: model.nowPlayingSettle)
    }
}
