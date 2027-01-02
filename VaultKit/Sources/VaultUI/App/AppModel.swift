import Foundation
import Observation
import os
import VaultCore
#if os(iOS)
import Intents
import UIKit
#else
import SystemConfiguration
#endif

/// The process's app delegate. SwiftUI's delegate adaptor installs its own
/// object as `UIApplication.shared.delegate` and forwards to ours, so that
/// property never is the `AppPlatform`; the delegate registers itself here
/// when the process starts (the app tests reach the engine through it).
@MainActor
public enum AppPlatforms {
    public private(set) static weak var current: AppPlatform?

    public static func register(_ platform: AppPlatform) {
        current = platform
    }
}

/// The quality sheet's subject: a movie, or an episode of a series page.
public struct QualityAsk: Equatable, Sendable {
    /// The item page that shows the sheet (`homePage`: Home, for a «Продолжить» card's «Сохранить на устройство»).
    public var pageId: Int64
    /// The movie or episode to save (the series or season page for a season).
    public var itemId: Int64
    public var title: String
    /// «Скачать сезон N»: the season's id.
    public var seasonId: Int64?
    /// A season: the episode whose tracks the voice-over choice lists, and how many episodes it saves.
    public var trackSource: Int64?
    public var episodes = 1
    /// A season: its series (whose own choice of voice-overs the ask sheet starts from).
    public var seriesId: Int64?

    /// Home's page id: no item page has a negative one.
    public static let homePage: Int64 = -1

    public init(pageId: Int64, itemId: Int64, title: String, seasonId: Int64? = nil, trackSource: Int64? = nil, episodes: Int = 1,
                seriesId: Int64? = nil) {
        self.pageId = pageId
        self.itemId = itemId
        self.title = title
        self.seasonId = seasonId
        self.trackSource = trackSource
        self.episodes = episodes
        self.seriesId = seriesId
    }
}

/// Why «Скачать сезон N» did not start.
public struct SeasonProblem: Equatable, Sendable {
    public var title: String
    public var message: String
}

/// The series a series or season page belongs to.
public struct SeriesRef: Equatable, Sendable {
    public var id: Int64
    public var title: String

    public static func of(_ item: ItemDetail) -> SeriesRef {
        if item.kind == "season" {
            let fromEpisode = item.seasons.lazy.flatMap(\.episodes).first?.card.seriesId
            return SeriesRef(id: item.card.seriesId ?? fromEpisode ?? item.id, title: item.title)
        }
        return SeriesRef(id: item.id, title: item.title)
    }
}

/// The songs «Добавить в плейлист» adds (one sheet at a time).
struct PlaylistAsk: Identifiable, Equatable {
    let id = UUID()
    var trackIds: [Int64]
    /// Straight to the name field («Новый плейлист» from «Плейлисты»).
    var create = false
}

/// The app delegate adaptor (iOS `UIApplicationDelegateAdaptor`, macOS
/// `NSApplicationDelegateAdaptor`). It makes the download engine at launch,
/// before any scene, so a background relaunch has one too.
public protocol AppPlatform: AnyObject {
    /// nil in previews and demo mode.
    var downloadEngine: DownloadEngine? { get }
}

/// The app's state: which server, which profile, which screen.
@MainActor @Observable
public final class AppModel {
    public enum Phase: Equatable, Sendable {
        case launching
        case address
        case profiles
        case main
        /// The server cannot be reached.
        case offline
        /// The server refuses this profile here (a passwordless profile
        /// outside the home network). The token is kept: at home it works again.
        case blocked(String)
        /// Launch failed for another reason (a 502 from a proxy, a bad
        /// answer…): the message and «Повторить».
        case failed(String)
    }

    public var phase: Phase = .launching {
        // «Добавить в плейлист…» belongs to the main screen: an ask left when
        // it goes must not pop up when it comes back
        didSet {
            if case .main = phase {
                followPendingWidgetLink()
                // with no window there is nobody else to open the stream after a sign-in
                if carConnected, isLive { startEvents() }
            } else {
                playlistAsk = nil
            }
            if phase != .profiles { strangerAtHome = false }
        }
    }
    /// The picker is up because another server answered at the address of the signed-in profile, whose token stays:
    /// once its own server answers there, the profile opens again (`refreshAddress`).
    @ObservationIgnored private var strangerAtHome = false
    /// The signed-in profile (nil on the address and profile screens).
    public var account: ServerAccount? {
        didSet {
            downloadCenter.show(account)
            publishWidgetSession()
        }
    }
    /// The home screen widgets (AppModel+Widgets); nil in the demo and in tests.
    @ObservationIgnored public var widgets: (any WidgetBridge)?
    /// A widget's tap that came before the main screen.
    @ObservationIgnored var pendingWidgetLink: WidgetLink?
    public var me: Me?
    public var api: APIClient?
    public var addressError: String?
    public var isOffline = false
    public var profiles: [ProfileSummary] = []
    public var profilesError: String?
    /// The profile list could not load because the server does not answer:
    /// the picker shows the profiles this device knows, disabled, with «Нет связи с сервером».
    public private(set) var profilesOffline = false
    /// The password sheet's error, shown verbatim.
    public var signInError: String?
    /// The protected profile whose password is being asked for.
    public var passwordFor: ProfileSummary?
    /// «Сменить профиль» is open over a live session: this profile keeps its
    /// token, client and screens until another one signs in; «Назад» (or
    /// picking it again) returns to them.
    public private(set) var switchingFrom: ServerAccount?
    /// The running `/api/me` check after a 401 from another endpoint.
    @ObservationIgnored var sessionCheck: Task<Void, Never>?
    public var busy = false
    #if DEBUG
    /// Set when the app runs with `-VaultDemo 1`.
    public var demo: DemoMode?
    #endif
    /// False while the app runs on the captured demo data (Debug builds
    /// only): no event stream, no autoplay, no keyboard focus.
    var isLive: Bool {
        #if DEBUG
        demo == nil
        #else
        true
        #endif
    }
    /// «Политика конфиденциальности», the support page («Справка») and
    /// «Как установить сервер» (Info.plist); nil hides the link.
    public var privacyPolicyURL: URL? = AppLinks.privacyPolicy()
    public var supportURL: URL? = AppLinks.support()
    public var installURL: URL? = AppLinks.install()
    public weak var platform: AppPlatform? {
        didSet { if let engine = platform?.downloadEngine { attach(engine) } }
    }
    /// Opens a URL outside the app; RootView sets it from the environment.
    @ObservationIgnored public var openURL: @MainActor (URL) -> Void = { _ in }
    /// Each series' last chosen tracks, while the app runs (the video players share it).
    @ObservationIgnored private let trackMemory = TrackMemory()

    // MARK: browse state

    /// The selected tab of MainView.
    public var tab: MainTab = .home
    /// Each tab's navigation path.
    public var paths: [MainTab: [Route]] = [:]
    /// Главная: nil until the first load.
    public var home: Home?
    public var homeError: String?
    /// Bumped when the library changed (`library.updated`, a burst of them once, see
    /// `libraryDebounce`); open screens reload quietly.
    public private(set) var libraryVersion = 0
    /// Bumped when the interface language changes: the root view is built
    /// anew in it (RootView), and pages reload the server's texts.
    public private(set) var uiLanguageVersion = 0
    /// The profile's interface language as the server keeps it (nil: not read yet, or an older server).
    public private(set) var uiLanguage: UILanguage?
    /// «Поиск»: kept across tab switches.
    var search = SearchModel()
    /// «Настройки» (the profile menu, SettingsSheet): «Просмотр», «Язык
    /// интерфейса», «Адрес вне дома», «О приложении».
    public var settingsOpen = false
    /// «Экономия трафика» (Настройки): this device's video plays at 480p (`DataSaver`); the next play reads it.
    public var dataSaver: Bool {
        didSet { defaults.set(dataSaver, forKey: DataSaver.key) }
    }
    /// «Озвучки» (Настройки → Загрузки): which voice-overs a downloaded video carries (this device's).
    public var downloadAudioMode: DownloadAudioMode {
        didSet { DownloadAudio.setMode(downloadAudioMode, defaults) }
    }
    /// «Войти на телевизоре» (the profile menu): approve a TV's QR sign-in.
    public var pairTVOpen = false
    /// «На это устройство»: the saved items of the signed-in profile.
    public let downloadCenter: DownloadCenter
    /// Items being saved; 0 hides the toolbar badge.
    public var downloadsCount: Int { downloadCenter.activeCount }
    /// Opening a saved item from the offline home failed.
    public var savedError: String?
    /// «Сохранить офлайн» of a movie or an episode: the quality sheet is up.
    public var qualitySheet: QualityAsk?
    /// «Скачать сезон N» could not start (no room, the server did not answer).
    public var seasonProblem: SeasonProblem?
    /// The player or reader that takes the Mac keyboard commands (weak).
    /// The target must set it back to nil when it closes: a weak reference
    /// that just drops does not run `didSet`, and `hasCommandTarget` would
    /// keep Space and ←/→ enabled.
    @ObservationIgnored public weak var commandTarget: CommandTarget? {
        didSet { commandTargetChanged() }
    }
    /// Whether a player or reader is registered and takes plain keys right
    /// now (Space and ←/→ are enabled only then, so they never steal keys
    /// from a text field: not while the reader's «Поиск по книге» or another
    /// of its sheets is up).
    public private(set) var hasCommandTarget = false

    /// Re-reads the target (registered, or its `takesPlainKeys` changed).
    public func commandTargetChanged() {
        let has = commandTarget?.takesPlainKeys ?? false
        guard has != hasCommandTarget else { return }
        hasCommandTarget = has
        #if os(macOS)
        MenuBarRefresh.soon()
        #endif
    }
    /// How long to wait before reopening `/api/events`; every failed attempt in
    /// a row doubles it (up to `eventRetryLimit`), an open stream resets it.
    @ObservationIgnored public var eventRetryDelay: Duration = .seconds(5)
    @ObservationIgnored public var eventRetryLimit: Duration = .seconds(120)
    @ObservationIgnored private var eventTask: Task<Void, Never>?
    /// The event stream is open or being retried (tests read it).
    var eventsRunning: Bool { eventTask != nil }
    /// A scan sends an event per file: a burst moves `libraryVersion` once, this long after
    /// its first event (so each screen reloads once, not once per file).
    @ObservationIgnored var libraryDebounce: Duration = .milliseconds(1500)
    @ObservationIgnored private var libraryBump: Task<Void, Never>?
    /// The event loop's wait between two tries, and whether the server proved
    /// reachable again meanwhile (`noteOnline`): then it tries at once and
    /// starts the backoff over.
    @ObservationIgnored private var eventPause: Task<Void, Never>?
    @ObservationIgnored private var eventsReachable = false

    // MARK: playback state

    /// Bumped when a player closed (its final position is saved): the item page reloads.
    public private(set) var progressVersion = 0
    /// The video on screen (full screen on iOS, over the window on the Mac).
    public private(set) var video: VideoPlayerController?
    // MARK: «Смотреть вместе»

    /// Joins the voice room of a session (the app target gives the LiveKit one, `VaultVoice`); nil: no voice is
    /// built in (the demo, the tests) and the feature stays hidden.
    @ObservationIgnored public var togetherRoom: TogetherRoomConnector?
    /// The server has the voice service (`GET /api/me/together/config`): the player offers «Смотреть вместе».
    var togetherAvailable = false
    /// The session this device is in; its player is the one on screen.
    var together: TogetherController?
    /// The invitation the banner shows (the app is open); «Позже» hides it, it is not declined.
    var togetherInvitation: TogetherInvitation?
    /// A line about the session over the player: left, ended, could not join.
    var togetherNotice: TogetherNotice?
    @ObservationIgnored var togetherHidden: Set<Int64> = []
    @ObservationIgnored var togetherNoticeKey = 0
    /// What a `together.*` event tells, for tests to wait on.
    @ObservationIgnored var togetherTask: Task<Void, Never>?

    /// Opening the item for `video` (tests await it).
    @ObservationIgnored public private(set) var videoTask: Task<Void, Never>?
    /// A «ТВ» channel live on screen (full screen on iOS, over the window on the Mac).
    public private(set) var live: LivePlayerController?
    /// A trailer on screen (full screen on iOS, over the window on the Mac).
    private(set) var trailer: TrailerPlayer?
    /// What the profile's addons offer for titles (`AppModel+Ways`).
    public let ways = WayCatalog()
    /// A kid profile's requests to a parent («Попросить»).
    let requests = KidRequestsModel()
    /// Shared by the title pages and Главная's hero.
    let watchlist = WatchlistMarks()
    /// This profile asks a parent for what the library lacks: a kid's, while the server has requests open.
    var canRequest: Bool { me?.isKid == true && me?.canRequest == true }
    /// The way each title's main button plays with, picked in its menu.
    @ObservationIgnored let wayDefaults: WayDefaults
    /// The step-by-step choice of a way, in a sheet.
    var wayPicker: WayPickerModel?
    /// The last run made from it: a way chosen by hand, which a title page's offers take note of.
    var chooserRun: ChooserRun?
    /// The way whose run is under way, and for which title or episode.
    var wayBusy: WayRun?
    /// An online card of Главная is being started (its ways looked up, a member's place taken, its way asked for):
    /// another tap on any online card waits for it to resolve.
    var onlineStarting = false
    /// The words of what a way did (or why it did not), over the page for a moment.
    var wayNotice: WayNotice?
    /// Bumped when a way did something that changes where the ways stand (a transfer began or was cancelled).
    var wayStamp = 0
    /// A stream that waits for the step sheet to finish closing before its player opens.
    @ObservationIgnored var wayPendingStream: WayStream?
    /// When each way's first list was last asked for in the background (`warmWays`), by way and title.
    @ObservationIgnored var warmedWays: [String: Date] = [:]
    /// The one audio player (music and audiobooks).
    public let audio = AudioPlayer()
    /// Opening what `.playAudio` asked for (tests await it).
    @ObservationIgnored public private(set) var audioTask: Task<Void, Never>?
    /// The open book (full screen; music keeps playing).
    public private(set) var reader: ReaderModel?
    /// Where readers get book bytes (the demo serves its bundled book).
    @ObservationIgnored public var makeBookSource: @MainActor (APIClient) -> BookSource = { ServerBookSource(api: $0) }
    /// «Сейчас играет» is open (from the mini player).
    public var nowPlayingOpen = false
    /// 0…1: how far the full player is dragged down (the library behind comes forward).
    public var nowPlayingDrag: CGFloat = 0
    /// Counts released swipes: the library animates to where the release
    /// sends it (the player is another window, so its withAnimation does
    /// not reach MainView; the library jumped).
    public var nowPlayingSettle = 0
    /// «Очередь» is on in «Сейчас играет».
    public var queueOpen = false
    /// Stars changed in this session, by track id: every song menu, the
    /// player and «Избранное» read a song's star through `shown(_:)`.
    var starOverrides: [Int64: Bool] = [:]
    /// Bumped by every star toggle: a `refreshStar` answer that comes after
    /// one is stale and must not undo it.
    @ObservationIgnored var starWrites = 0
    /// «Добавить в плейлист…»: the sheet is up for these songs.
    var playlistAsk: PlaylistAsk?

    /// The sheet of ask `id` is done: it goes, unless a newer ask (the sheet
    /// was swiped away while its request ran, then opened for another song)
    /// replaced it.
    func endPlaylistAsk(_ id: UUID) {
        if playlistAsk?.id == id { playlistAsk = nil }
    }
    /// Bumped when «Добавить в плейлист» changed a playlist: open playlist screens reload.
    var playlistsVersion = 0
    /// One plays queue per account (server + profile).
    @ObservationIgnored private var playSyncs: [String: PlaySync] = [:]
    @ObservationIgnored private var annotationSyncs: [String: AnnotationSync] = [:]
    /// The player engine of a new video (tests swap in a fake).
    @ObservationIgnored public var makePlayerEngine: @MainActor () -> PlayerEngine = { AVPlayerEngine() }
    /// Saved copies on this device (the downloads library).
    @ObservationIgnored public var localMedia: LocalMedia = NoLocalMedia()
    /// One progress queue per account (server + profile).
    @ObservationIgnored private var syncs: [String: ProgressSync] = [:]
    /// Asks for the media key ahead of «Смотреть» (an item page opened): the
    /// player then finds it ready instead of asking on the way to the first
    /// frame. One request while the key is stale, none otherwise; a failure
    /// is the player's to report.
    @discardableResult
    func warmMediaKey() -> Task<Void, Never>? {
        guard let api, !serverUnavailable else { return nil }
        let keys = mediaKeyProvider(api)
        return Task { _ = try? await keys.key() }
    }

    /// The media key provider of the current client.
    @ObservationIgnored private var mediaKeys: (client: ObjectIdentifier, provider: MediaKeyProvider)?
    /// Where the progress queues live (Application Support unless a test or the demo says otherwise).
    @ObservationIgnored let supportDirectory: URL?
    /// The kept answers of the main screens (`ResponseCache`), per profile; nil keeps none.
    @ObservationIgnored let responseCache: ResponseCache?

    @ObservationIgnored let defaults: UserDefaults
    /// Tells the server what this app runs on, once per token (`reportPlatformIfNeeded`).
    @ObservationIgnored let platformReporter: PlatformReporter
    @ObservationIgnored let tokens: TokenStore
    @ObservationIgnored let accounts: AccountStore
    @ObservationIgnored let session: URLSession
    @ObservationIgnored let plainSession: URLSession
    /// The resolvers' latest `/api/health` answers by address (`refreshAddress` takes them).
    @ObservationIgnored private let probed = OSAllocatedUnfairLock<[URL: (health: Health, date: Date?)]>(initialState: [:])
    /// The server being signed in to (known before any profile is).
    @ObservationIgnored private var server: (id: String, addresses: [URL])?
    /// The id the server answered with last, and at which address (`refreshAddress`, `connect`).
    /// A stored account's id can be stale (the server's database was made anew at the same
    /// address): a sign-in takes the id of the server that issues the token from here.
    @ObservationIgnored private var lastAnswer: (url: URL, serverId: String)?
    /// One resolver and one clock per server, shared by every client made for
    /// it: a profile switch or a new sign-in keeps the home/away choice and
    /// the clock correction.
    @ObservationIgnored private var resolvers: [String: AddressResolver] = [:]
    @ObservationIgnored private var clocks: [String: ServerClock] = [:]
    /// Whether the server answers (path changes, scene activation, a retry every 30 s while offline).
    @ObservationIgnored private(set) var connectivity: Connectivity?
    @ObservationIgnored private var attachedEngine: DownloadEngine?
    /// `launch()` is running (its own address refresh must not start another launch).
    @ObservationIgnored private var launchDepth = 0
    /// The one run of `start()` (once per process); a second caller waits for it.
    @ObservationIgnored private var startTask: Task<Void, Never>?
    /// A CarPlay screen is connected: the app is in use even with no window.
    public private(set) var carConnected = false
    /// The window is on screen (`windowBecameActive`, `windowWentBackground`).
    @ObservationIgnored private var windowShown = false
    /// The running back-online reconcile (one at a time; tests await it).
    @ObservationIgnored public private(set) var reconcileTask: Task<Void, Never>?
    @ObservationIgnored private let log = Logger(subsystem: AppIdentifiers.logSubsystem, category: "app")

    public init(defaults: UserDefaults, tokens: TokenStore = TokenStores.platformDefault(),
                session: URLSession = .vault, plainSession: URLSession = .ephemeralNoCredentials,
                supportDirectory: URL? = nil, responseCache: ResponseCache? = nil) {
        // the server answers in the interface language (its texts, live TMDB lookups)
        APIClient.language = L10n.interfaceLanguage
        self.defaults = defaults
        dataSaver = DataSaver.isOn(defaults)
        downloadAudioMode = DownloadAudio.mode(defaults)
        platformReporter = PlatformReporter(defaults: defaults)
        wayDefaults = WayDefaults(defaults: defaults)
        self.tokens = tokens
        self.accounts = AccountStore(defaults: defaults)
        self.session = session
        self.plainSession = plainSession
        self.supportDirectory = supportDirectory
        self.responseCache = responseCache
        downloadCenter = DownloadCenter(defaults: defaults, tokens: tokens)
        downloadCenter.serverNow = { [weak self] account in await self?.serverNow(account) }
        downloadCenter.smartAdmit = { [weak self] in await self?.admitSmart($0) ?? [] }
    }

    // MARK: launch

    /// The app's start: launch, then the network watch and the events
    /// stream. Once per process: AppModel is the process's one model, and a
    /// re-created window must not launch again (that would replace the
    /// client and the media key provider under the screens on display). The
    /// window and the car both call it; a later caller waits for the first.
    public func start() async {
        if let startTask { return await startTask.value }
        let task = Task { await performStart() }
        startTask = task
        await task.value
    }

    private func performStart() async {
        #if DEBUG
        if let demo { return await demo.apply(to: self) }
        #endif
        // before launch: the monitor's first report is then the path launch probes on,
        // and a change of path while launch runs is seen (and probed after it)
        await startWatchingNetwork(duringLaunch: true)
        await launch()
        let reached = phase == .main && !isOffline
        if let connectivity { Task { await connectivity.launched(reached: reached) } }
        startEvents()
    }

    /// The stored account plus its token → `me()`; an account without a
    /// token → the profile picker; nothing → the address screen.
    public func launch() async {
        switchingFrom = nil
        launchDepth += 1
        defer { launchDepth -= 1 }
        guard let last = accounts.last else {
            // the Keychain outlives a deleted app: a fresh install leaves the widgets nobody
            widgets?.show(nil)
            phase = .address
            return
        }
        server = (last.serverId, last.addresses)
        let token: String?
        do {
            // the Keychain read blocks: off the main actor, so the launch screen keeps drawing
            let store = tokens
            token = try await Task.detached(priority: .userInitiated) { try store.token(for: last) }.value
        } catch {
            log.error("token store read failed: \(String(describing: error), privacy: .public)")
            token = nil
        }
        let client = makeClient(serverId: last.serverId, addresses: last.addresses, token: token, account: token == nil ? nil : last)
        api = client
        // nobody sends anything (the screens, the downloads) before the address is known to answer
        await client.resolver.expectRefresh()
        // the profile's last answers open its screens at once (away from home the address
        // refresh and `/api/me` can take seconds, offline they never come); the server's replace them
        if phase == .launching, let cached = try? await client.cachedReads()?.me(), api === client {
            account = last
            me = cached
            sessionFromCache = true
            phase = .main
        }
        await refreshAddress()
        guard token != nil else {
            account = nil
            phase = .profiles
            await loadProfiles()
            return
        }
        account = last
        // another server is at the address: this one made anew (the picker signs in to it), or a stranger on
        // another network (the token stays; `refreshAddress` opens the profile once its own server answers)
        if await otherServerAnswers(client) {
            log.notice("the server at the address has another id: the profile picker, the token stays")
            dropToProfiles(forgetting: false)
            return
        }
        // an earlier build kept one flag for the whole app: it was this account's
        if defaults.bool(forKey: Self.reconcileKey) {
            defaults.removeObject(forKey: Self.reconcileKey)
            needsReconcile = true
        }
        await confirmSession(client)
    }

    /// `/api/me` of the session `launch` opened: the screens follow, or the sign-in, offline or
    /// failed screen. A session opened from the kept answers stays on them while the server cannot be reached.
    private func confirmSession(_ client: APIClient) async {
        do {
            // the language rides along with `me()`, not after it
            async let language: Void = refreshUILanguage(client)
            me = try await client.me()
            isOffline = false
            await language
            phase = .main
            sessionFromCache = false
            reportPlatformIfNeeded()
            await flushProgress()
            reconcileIfNeeded()
        } catch {
            // a transport error that never got an answer from the server is
            // "offline" here, whatever its code: the offline home keeps the
            // downloads reachable, the failed screen would not
            if case .unauthorized? = error as? APIError {
                // `/api/me` itself said 401: the session has expired
                await expireSession(client)
            } else if sessionFromCache, phase == .main, api === client, Self.isOffline(error) {
                // the kept screens stay, with «Нет связи»; the server's answer replaces them when it is back
                consume(APIError.offline)
                return
            } else if let url = error as? URLError, url.code != .cancelled {
                handle(APIError.offline)
            } else {
                handle(error)
            }
            if phase == .launching {
                phase = .failed(Self.message(for: error))
            }
        }
    }

    /// The platform report on its way (one per profile at a time; tests await it).
    @ObservationIgnored public private(set) var platformReportTask: Task<Void, Never>?

    /// Tells the server this iPhone or iPad is not a TV when the signed-in token has not said what it is
    /// (a token from before the app sent `platform`). Once per profile and server (`PlatformReporter`); an
    /// older server without the call, or a failed request, is ignored and asked again at the next start.
    /// Never holds the launch or the sign-in up.
    private func reportPlatformIfNeeded() {
        guard let api, api.hasToken, let account,
              !platformReporter.isReported(serverId: account.serverId, userId: account.userId)
        else { return }
        let reporter = platformReporter
        platformReportTask = Task {
            await reporter.reportIfNeeded(client: api, platform: Self.devicePlatform,
                                          serverId: account.serverId, userId: account.userId)
        }
    }

    /// «Повторить» on the offline, blocked and failed screens.
    public func retry() async {
        phase = .launching
        await launch()
    }

    /// Re-picks the address (home first) and refreshes the server clock.
    /// True when the server answered.
    @discardableResult
    public func refreshAddress() async -> Bool {
        guard let api else { return false }
        probed.withLock { $0 = [:] }
        await api.resolver.refresh()
        let active = await api.resolver.active()
        // the refresh has just asked the address it picked: its answer serves;
        // only an address nobody answered from (the last good one) is asked here
        let own = await api.resolver.serverId
        let answer: (health: Health, date: Date?)
        if let seen = probed.withLock({ $0.removeValue(forKey: active) }) {
            answer = seen
        } else if let asked = try? await APIClient.health(at: active, session: plainSession, timeout: 5) {
            answer = (asked.0, asked.1)
            if asked.0.serverId == own { await api.resolver.confirm(active) }
        } else {
            return false
        }
        lastAnswer = (active, answer.health.serverId)
        await updateClock(serverId: answer.health.serverId, serverDate: answer.date)
        if phase == .main {
            // another server at the address is not this profile's: nothing is sent to it, the app stays offline
            guard own == nil || answer.health.serverId == own else { return false }
            noteOnline()
            // launch, foreground, a returning network path and the offline retry all come here
            await flushProgress()
            // opened from the kept answers while the server was away: now its own
            if sessionFromCache, launchDepth == 0 {
                await confirmSession(api)
                if phase == .main { await loadHome(quiet: true) }
            }
        }
        guard launchDepth == 0 else { return true }
        // back online: the offline home (or the blocked screen, at home again) signs in by itself
        if phase == .offline || isBlocked {
            await launch()
        } else if strangerAtHome, !busy, answer.health.serverId == accounts.last?.serverId {
            // home again: the stranger's profiles go, a password being typed for one of them too
            passwordFor = nil
            signInError = nil
            await retry()
        } else if phase == .profiles && profilesOffline {
            await loadProfiles()
        }
        // not awaited: it asks about every download, and the screens and the next probe wait for this answer
        reconcileIfNeeded()
        return true
    }

    static let reconcileKey = "vault.reconcile.pending"
    /// When a copy the reconciler holds (`OfflineEntry.missing`) is asked about again.
    static func recheckKey(_ account: ServerAccount) -> String { "vault.reconcile.recheck.\(account.storageKey)" }
    static let recheckInterval: TimeInterval = 60 * 60

    /// The defaults key of one account's pending reconcile (server + profile).
    static func reconcileKey(_ account: ServerAccount) -> String { "\(reconcileKey).\(account.storageKey)" }

    /// The current account was cut off from the server since its last settled
    /// reconcile (kept in defaults per account, so an app killed while
    /// offline still reconciles later, and another profile's reconcile does
    /// not settle this one's period).
    public var needsReconcile: Bool {
        get { account.map { defaults.bool(forKey: Self.reconcileKey($0)) } ?? false }
        set {
            guard let account else { return }
            if newValue { defaults.set(true, forKey: Self.reconcileKey(account)) } else { defaults.removeObject(forKey: Self.reconcileKey(account)) }
        }
    }

    /// Bumped on every loss of the server: a reconcile clears the flag only
    /// when no new loss happened after it started.
    @ObservationIgnored private var unavailableGeneration = 0

    /// The session found the server unusable: the next time it answers, the reconciler runs.
    private func markUnavailable() {
        unavailableGeneration += 1
        // before launch picks the account, the loss is the last account's
        guard let owner = account ?? accounts.last else { return }
        defaults.set(true, forKey: Self.reconcileKey(owner))
    }

    /// Runs the reconciler once per offline period, whichever path sees the
    /// server first (the probe, a screen's request, a relaunch). A running one
    /// is shared; the period is settled only when the reconciler completes
    /// and the server was not lost again meanwhile.
    @discardableResult
    func reconcileIfNeeded() -> Task<Void, Never>? {
        if let reconcileTask { return reconcileTask }
        guard phase == .main, api?.hasToken == true, let account else { return nil }
        // owed for a loss of the server, or for a held copy whose time to be asked about again has come
        let due = (defaults.object(forKey: Self.recheckKey(account)) as? Date).map { $0 <= Date() } ?? false
        guard needsReconcile || due else { return nil }
        let generation = unavailableGeneration
        let task = Task { [weak self] in
            guard let self else { return }
            if await self.reconcile(account), self.unavailableGeneration == generation {
                self.defaults.removeObject(forKey: Self.reconcileKey(account))
            }
            self.reconcileTask = nil
        }
        reconcileTask = task
        return task
    }

    /// The server is not usable for this profile right now: unreachable, or
    /// refusing it here. Players and readers then use only the saved copies.
    public var serverUnavailable: Bool { isOffline || phase == .offline || isBlocked }

    private var isBlocked: Bool {
        if case .blocked = phase { return true }
        return false
    }

    /// After a time offline: the queues are sent with the corrected clock,
    /// the saved pages are refreshed (a hidden item is removed) and the local
    /// resume points take a newer write from another device (`Reconciler`).
    private func reconcile(_ account: ServerAccount) async -> Bool {
        guard let api, api.hasToken, self.account == account, let progress = progressSync(), let plays = playSync() else { return false }
        guard let downloads else {
            // nothing saved here to reconcile: sending the queues is all (a
            // write the server rejects stays queued, but it answered)
            let sent = await progress.flush(api, userId: account.userId)
            _ = await plays.flush(api)
            return !sent.stopped
        }
        let library = downloads.libraries.library(for: account)
        let settled = await Reconciler(library: library, progress: progress, plays: plays).backOnline(api, account)
        if settled {
            // a held copy (`OfflineEntry.missing`) is asked about again without waiting for another loss of the server
            if await library.entries().contains(where: { $0.missing != nil }) {
                defaults.set(Date().addingTimeInterval(Self.recheckInterval), forKey: Self.recheckKey(account))
            } else {
                defaults.removeObject(forKey: Self.recheckKey(account))
            }
        }
        await downloadCenter.refresh()
        return settled
    }

    /// How the network path is watched (`NWPathMonitor`; tests report paths by hand).
    var pathWatch: Connectivity.PathWatch = Connectivity.systemWatch

    /// Watches whether the server answers: the network path, and a retry
    /// every 30 s while it does not (a hung home address never changes the
    /// path). Each probe is `refreshAddress`, which flushes the queues.
    public func startWatchingNetwork(duringLaunch: Bool = false) async {
        guard connectivity == nil else { return }
        let c = Connectivity(watch: pathWatch, probe: { [weak self] in await self?.refreshAddress() ?? false },
                             onChange: { [weak self] offline in await self?.connectivityChanged(offline: offline) })
        connectivity = c
        await c.start(duringLaunch: duringLaunch)
    }

    /// How long after one foreground refresh the next may start.
    @ObservationIgnored var foregroundRefreshInterval: Duration = .seconds(60)
    @ObservationIgnored private var lastForegroundRefresh: ContinuousClock.Instant?
    /// The scene went to the background since the last `sceneBecameActive`
    /// (`.inactive` → `.active` alone: Control Centre, a system alert, the
    /// app switcher's peek).
    @ObservationIgnored private var leftForeground = false

    /// `scenePhase == .active`: when the app comes back from the background
    /// (or the server is not answering), asks what may have changed: the server's address, the profile's language and
    /// photo, finished downloads, Главная, smart downloads. A return within
    /// `foregroundRefreshInterval` of the last refresh, and a glance that never
    /// left the foreground, ask nothing (the event stream is still open).
    public func sceneBecameActive() async {
        let returned = leftForeground
        leftForeground = false
        // files downloaded while the device was locked are taken now, whatever is asked below
        await downloads?.resumeHeld()
        let now = ContinuousClock.now
        let stale = lastForegroundRefresh.map { now - $0 >= foregroundRefreshInterval } ?? true
        // a screen that waits for the server (offline, blocked, the offline profile picker, another server's one)
        // asks at every return
        guard (returned && stale) || serverUnavailable || profilesOffline || strangerAtHome else { return }
        lastForegroundRefresh = now
        // the address first: everything below goes to the one it picks
        if let connectivity {
            await connectivity.sceneBecameActive()
        } else {
            await refreshAddress()
        }
        let signedIn = phase == .main
        async let language: Void = signedIn ? refreshUILanguage() : ()
        async let profile: Void = signedIn ? refreshMe() : ()
        // background downloads may have finished while the app was suspended
        async let copies: Void = downloadCenter.refresh()
        async let home: Void = refreshHomeAndSmart()
        _ = await (language, profile, copies, home)
    }

    /// Главная first, then one request per smart series (they come after it on purpose).
    private func refreshHomeAndSmart() async {
        await loadHome(quiet: true)
        await refreshSmartDownloads()
    }

    /// Reads `/api/me` again for the signed-in profile; an error (offline, a
    /// revoked token: the next request handles it) leaves it as it is.
    func refreshMe() async {
        guard let api, let current = me, let fresh = try? await api.me(), fresh.id == current.id, api === self.api else { return }
        if fresh != current { me = fresh }
    }

    /// `scenePhase == .background`.
    public func sceneWentBackground() async {
        leftForeground = true
        widgets?.refresh()
        if let downloads {
            // a copy the server is still making: the process stays up a little while for it
            await PreparationGrace.hold(downloads)
        }
    }

    // MARK: the window and the car

    /// The window came to the screen.
    public func windowBecameActive() async {
        windowShown = true
        guard isLive else { return }
        // a launch still under way opens the stream itself
        guard phase != .launching else {
            await downloads?.resumeHeld()
            return
        }
        startEvents()
        await sceneBecameActive()
        askForSiri()
    }

    private static let carUsedKey = "vault.car.used"

    /// Siri plays by name in the car only once it is allowed to. Asked on the phone after a drive (never while the
    /// car is connected), so someone without CarPlay is never asked.
    private func askForSiri() {
        #if os(iOS)
        guard !carConnected, windowShown, phase == .main, defaults.bool(forKey: Self.carUsedKey),
              INPreferences.siriAuthorizationStatus() == .notDetermined else { return }
        INPreferences.requestSiriAuthorization { @Sendable _ in }
        #endif
    }

    /// The window went to the background. With the car connected the app is
    /// still in use: events, downloads and the car's pages go on.
    public func windowWentBackground() async {
        windowShown = false
        guard isLive else { return }
        if carConnected {
            leftForeground = true
            widgets?.refresh()
            return
        }
        // iOS drops the stream in the background; Главная refreshes on return
        stopEvents()
        await sceneWentBackground()
    }

    /// A CarPlay screen connected, maybe as the only scene of a fresh process.
    public func carDidConnect() async {
        carConnected = true
        if isLive { defaults.set(true, forKey: Self.carUsedKey) }
        audio.nowPlaying.carConnected = true
        let wasStarted = startTask != nil
        #if DEBUG
        // the car has no sign-in: a demo it opens alone goes into the library
        if !wasStarted, demo?.route == "address" { demo?.route = "home" }
        #endif
        await start()
        guard isLive, carConnected else { return }
        if wasStarted { await sceneBecameActive() }
        startEvents()
    }

    public func carDidDisconnect() async {
        guard carConnected else { return }
        carConnected = false
        audio.nowPlaying.carConnected = false
        guard isLive, !windowShown else { return }
        stopEvents()
        await sceneWentBackground()
    }

    private func connectivityChanged(offline: Bool) {
        if offline {
            markUnavailable()
            if phase == .main { isOffline = true }
        } else {
            noteOnline()
        }
    }

    // MARK: downloads

    /// The download engine: the app delegate's (taken on first use, whether
    /// the delegate made it before or after `platform` was set), or one
    /// attached by a test.
    public var downloads: DownloadEngine? {
        if let attachedEngine { return attachedEngine }
        guard let engine = platform?.downloadEngine else { return nil }
        attach(engine)
        return engine
    }

    /// Takes an engine; it then downloads through this app's address
    /// resolvers (home first).
    public func attach(_ engine: DownloadEngine) {
        attachedEngine = engine
        downloadCenter.use(engine)
        for (serverId, resolver) in resolvers {
            Task { await engine.useResolver(resolver, for: serverId) }
        }
    }

    /// The signed-in profile's saved items (nil without an engine).
    public func offlineMedia() -> OfflineMedia? {
        guard let downloads, let account else { return nil }
        return OfflineMedia(library: downloads.libraries.library(for: account), tokens: tokens)
    }

    /// What the players ask before streaming: the saved items when there is
    /// an engine, else `localMedia` (demo mode, tests).
    var currentLocalMedia: LocalMedia {
        offlineMedia() ?? localMedia
    }

    // MARK: address

    /// «Подключиться». Without a scheme, a host outside the home network is
    /// tried over https first (an http address there would send the password
    /// in the clear, and a redirect to https turns the sign-in POST into a
    /// GET); a local one gets `http://`.
    public func connect(address: String) async {
        phase = .address
        addressError = nil
        guard var url = Self.normalize(address) else {
            addressError = L10n.connectFailed
            return
        }
        var candidates = [url]
        if !address.contains("://"), Self.isInsecureRemote(address),
           let https = Self.normalize("https://" + address.trimmingCharacters(in: .whitespacesAndNewlines)) {
            candidates.insert(https, at: 0)
        }
        busy = true
        defer { busy = false }
        var found: Health?
        for candidate in candidates {
            guard let (h, date) = try? await APIClient.health(at: candidate, session: plainSession) else { continue }
            url = candidate
            found = h
            lastAnswer = (candidate, h.serverId)
            await updateClock(serverId: h.serverId, serverDate: date)
            break
        }
        guard let health = found else {
            addressError = L10n.connectFailed
            return
        }
        await resolver(serverId: health.serverId, addresses: [url]).setAddresses([url])
        let client = makeClient(serverId: health.serverId, addresses: [url], token: nil)
        do {
            if try await client.setup().needsSetup {
                addressError = L10n.setupInBrowser(url.absoluteString)
                return
            }
        } catch {
            addressError = Self.message(for: error)
            return
        }
        // the event stream is still open to the server in use: the next one's opens when it is signed in to
        stopEvents()
        // a server this device knows, at a new address (the home IP changed): its
        // profiles keep their tokens and downloads (keyed by serverId), the address goes first
        let known = accounts.moveFirst(url, serverId: health.serverId)
        if let addresses = known.first?.addresses {
            await resolver(serverId: health.serverId, addresses: addresses).setAddresses(addresses)
            if let last = accounts.last, last.serverId == health.serverId, ((try? tokens.token(for: last)) ?? nil) != nil {
                await launch()
                return
            }
        }
        server = (health.serverId, known.first?.addresses ?? [url])
        if switchingFrom != nil {
            switchingFrom = nil
            resetBrowse()
        }
        api = client
        account = nil
        me = nil
        // the previous server's profiles must not be tapped against this one
        profiles = []
        profilesError = nil
        phase = .profiles
        await loadProfiles()
    }

    /// «Изменить адрес сервера» (profile picker, offline home, blocked
    /// screen): back to the address screen. Connecting to the same server at
    /// a new address keeps its profiles and downloads; «Назад» returns.
    public func changeServerAddress() {
        video?.close()
        live?.close()
        reader?.close()
        nowPlayingOpen = false
        passwordFor = nil
        signInError = nil
        addressError = nil
        phase = .address
    }

    /// The address screen can go back (this device knows a server).
    public var canCancelAddress: Bool { !accounts.accounts.isEmpty }

    /// «Адрес вне дома…»: a second address of the same server.
    public func addAddress(_ address: String) async {
        addressError = nil
        guard var updated = account else { return }
        guard let url = Self.normalize(address) else {
            addressError = L10n.connectFailed
            return
        }
        do {
            let (health, _) = try await APIClient.health(at: url, session: plainSession)
            guard health.serverId == updated.serverId else {
                addressError = L10n.otherServer
                return
            }
        } catch {
            addressError = L10n.connectFailed
            return
        }
        guard !updated.addresses.contains(url) else { return }
        updated.addresses.append(url)
        accounts.save(updated)
        account = updated
        server = (updated.serverId, updated.addresses)
        let resolver = resolver(serverId: updated.serverId, addresses: updated.addresses)
        await resolver.setAddresses(updated.addresses)
        await resolver.refresh()
    }

    // MARK: profiles

    public func loadProfiles() async {
        guard let api else { return }
        profilesError = nil
        do {
            profiles = try await api.profiles()
            profilesOffline = false
        } catch {
            if case .offline? = error as? APIError {
                profilesOffline = true
            } else {
                profilesOffline = false
                profilesError = Self.message(for: error, fallback: L10n.profilesLoadFailed)
            }
        }
    }

    /// The profiles of this server this device has signed in to (the
    /// offline picker shows them, disabled).
    public var knownProfiles: [ProfileSummary] {
        guard let server else { return [] }
        return accounts.accounts.filter { $0.serverId == server.id }
            .map { ProfileSummary(id: $0.userId, name: $0.userName, avatar: $0.avatar, hasPassword: false) }
    }

    /// Signs this device in. A 401 or 403 message is shown verbatim on the
    /// password sheet.
    public func signIn(_ profile: ProfileSummary, password: String?, deviceName: String) async {
        guard let server, let api else { return }
        signInError = nil
        // the profile being switched from: back to it, no password asked
        if let from = switchingFrom, from.serverId == server.id, from.userId == profile.id {
            cancelSwitch()
            return
        }
        if profile.hasPassword && (password ?? "").isEmpty {
            signInError = L10n.enterPassword
            return
        }
        busy = true
        defer { busy = false }
        let name = deviceName.trimmingCharacters(in: .whitespacesAndNewlines)
        let device = DeviceIdentity.current(defaults: defaults, name: name.isEmpty ? Self.defaultDeviceName : name,
                                            platform: Self.devicePlatform)
        // the id of the server that issues the token: the one remembered may be stale
        let serverId = await liveServerId(api) ?? server.id
        if serverId != server.id {
            log.notice("the server answers with a new id: the sign-in takes it")
            self.server = (serverId, server.addresses)
        }
        do {
            let resp = try await api.issueToken(userId: profile.id, password: profile.hasPassword ? password : nil, device: device)
            // the profile of the old id stays as it is (its downloads too, «Другие профили»)
            let signedIn = ServerAccount(serverId: serverId, addresses: server.addresses, userId: resp.user.id,
                                         userName: resp.user.name, avatar: resp.user.avatar)
            do {
                try tokens.save(resp.token, for: signedIn)
            } catch {
                log.error("token store write failed: \(String(describing: error), privacy: .public)")
                throw error
            }
            // the profile being left: its screens go, its token is revoked once the new one is in
            let leaving = switchingFrom.map { (account: $0, api: api) }
            if leaving != nil {
                switchingFrom = nil
                resetBrowse()
            }
            accounts.save(signedIn)
            account = signedIn
            me = resp.user
            self.api = makeClient(serverId: serverId, addresses: server.addresses, token: resp.token, account: signedIn)
            if serverId != server.id {
                // a new resolver: it picks the address that answers with the new id
                await self.api?.resolver.refresh()
            }
            passwordFor = nil
            isOffline = false
            await refreshUILanguage(self.api)
            phase = .main
            reportPlatformIfNeeded()
            if let leaving, leaving.account.storageKey != signedIn.storageKey {
                // what it watched without the server goes out under its own token, before that token is revoked
                _ = await progressSync(for: leaving.account).flush(leaving.api, userId: leaving.account.userId)
                _ = await playSync(for: leaving.account).flush(leaving.api)
                // the profile left keeps no covers or pages on this device
                leaving.api.removeCachedResponses()
                try? tokens.delete(for: leaving.account)
                CalendarAvailability.forget(leaving.account, defaults)
                do {
                    try await leaving.api.logout()
                } catch {
                    log.error("logout of the left profile failed: \(String(describing: error), privacy: .public)")
                }
            }
            await flushProgress()
        } catch let error as APIError {
            switch error {
            case .unauthorized(let m), .forbidden(let m, _): signInError = m ?? L10n.signInFailed
            default: signInError = Self.message(for: error, fallback: L10n.signInFailed)
            }
        } catch {
            signInError = L10n.signInFailed
        }
    }

    /// The id of the server at the address `api` uses now: the last answer from there, else
    /// `/api/health` asked once more; nil when it does not answer.
    private func liveServerId(_ api: APIClient) async -> String? {
        let active = await api.resolver.active()
        if let seen = lastAnswer, seen.url == active { return seen.serverId }
        guard let (health, _) = try? await APIClient.health(at: active, session: plainSession, timeout: 5) else { return nil }
        lastAnswer = (active, health.serverId)
        return health.serverId
    }

    /// «Сменить профиль»: the profile picker over the live session. Nothing
    /// is revoked or forgotten here: «Назад» (`cancelSwitch`) or picking this
    /// profile again returns to where the user was; another profile's
    /// sign-in replaces the session and revokes this token then.
    public func switchProfile() async {
        guard phase == .main, let account, api?.hasToken == true else {
            dropToProfiles()
            return
        }
        passwordFor = nil
        signInError = nil
        switchingFrom = account
        phase = .profiles
        await loadProfiles()
    }

    /// «Назад» on the picker opened by «Сменить профиль»: the session it was opened over comes back.
    public func cancelSwitch() {
        guard switchingFrom != nil else { return }
        switchingFrom = nil
        passwordFor = nil
        signInError = nil
        busy = false
        phase = .main
        startEvents()
    }

    /// `/api/me` answered 401: the token is gone on the server, sign out here. When the answer came from another
    /// server at the address, it says nothing about the token: it stays, and so do the kept answers.
    private func expireSession(_ api: APIClient) async {
        let other = await otherServerAnswers(api)
        // a sign-in meanwhile has its own session
        guard api === self.api else { return }
        if !other, let account = switchingFrom ?? account {
            try? tokens.delete(for: account)
            CalendarAvailability.forget(account, defaults)
        }
        dropToProfiles(forgetting: !other)
    }

    /// The address `api` uses answered last with the id of another server.
    private func otherServerAnswers(_ api: APIClient) async -> Bool {
        guard let seen = lastAnswer, let own = await api.resolver.serverId, seen.serverId != own else { return false }
        return await api.resolver.active() == seen.url
    }

    /// A 401 from any endpoint but `/api/me` only means «ask `/api/me`»: the
    /// session ends only when it answers 401 too.
    func checkSession() {
        guard sessionCheck == nil, let api, api.hasToken else { return }
        sessionCheck = Task { [weak self] in
            let expired: Bool
            do {
                _ = try await api.me()
                expired = false
            } catch {
                if case .unauthorized? = error as? APIError { expired = true } else { expired = false }
            }
            guard let self else { return }
            self.sessionCheck = nil
            if expired { await self.expireSession(api) }
        }
    }

    /// `forgetting`: what the profile's screens kept on the device goes too.
    private func dropToProfiles(forgetting: Bool = true) {
        if forgetting { api?.removeCachedResponses() }
        resetBrowse()
        switchingFrom = nil
        if let account { server = (account.serverId, account.addresses) }
        account = nil
        me = nil
        passwordFor = nil
        if let server { api = makeClient(serverId: server.id, addresses: server.addresses, token: nil) }
        phase = .profiles
        strangerAtHome = !forgetting
        Task { await loadProfiles() }
    }

    /// Forgets the previous profile's screens.
    private func resetBrowse() {
        sessionFromCache = false
        video?.close()
        live?.close()
        reader?.close()
        // the outgoing profile's book is saved for it; nothing plays on for the next one
        audio.stop()
        audioTask?.cancel()
        audioTask = nil
        nowPlayingOpen = false
        queueOpen = false
        starOverrides = [:]
        playlistAsk = nil
        stopEvents()
        // the outgoing profile's session and invitations (video.close above has left the session already)
        leaveTogether(videoPlays: false)
        togetherInvitation = nil
        togetherNotice = nil
        togetherHidden = []
        togetherAvailable = false
        ways.reset()
        requests.reset()
        watchlist.reset()
        warmedWays = [:]
        wayPendingStream = nil
        wayPicker = nil
        wayBusy = nil
        wayNotice = nil
        // a reload on its way belongs to the profile being left
        homeReload?.cancel()
        homeReload = nil
        libraryBump?.cancel()
        libraryBump = nil
        homeShown = homeAsked
        home = nil
        homeError = nil
        search = SearchModel()
        paths = [:]
        tab = .home
        settingsOpen = false
        pairTVOpen = false
    }

    // MARK: errors and actions

    /// The app-wide reaction to an API error from any screen.
    public func handle(_ error: Error) {
        switch error as? APIError {
        case .unauthorized?:
            checkSession()
        case .forbidden(let message, remotePasswordless: true)?:
            markUnavailable()
            phase = .blocked(message ?? L10n.remotePasswordless)
        case .offline?:
            markUnavailable()
            isOffline = true
            phase = .offline
        default:
            log.error("unhandled error: \(String(describing: error), privacy: .private)")
        }
    }

    /// Opens a public page (the privacy policy, the support page) in the browser.
    public func openLink(_ url: URL) {
        openURL(url)
    }

    /// Opens a cast member's page in the browser (not for a kid; the server refuses one too).
    public func openPerson(_ id: Int64) async {
        guard me?.isKid == false, let api else { return }
        do {
            openURL(try await api.personPage(id: id))
        } catch {
            consume(error)
        }
    }

    public func perform(_ action: AppAction) {
        switch action {
        case let .playVideo(itemId, fileId, fromStart):
            playVideo(itemId: itemId, fileId: fileId, fromStart: fromStart)
        case .playAudio(let request):
            playAudio(request)
        case .read(let bookId):
            openReader(bookId: bookId)
        case let .watchChannel(channel, among, filter):
            watchChannel(channel, among: among, filter: filter)
        case .save(let request):
            downloadCenter.save(request)
        case .cancelSave(let key):
            downloadCenter.cancel(key)
        case .removeDownload(let key):
            downloadCenter.remove(key)
        }
    }

    /// The quality sheet for a movie, or an episode of the series page `page`.
    public func askQuality(page: Int64, item: Int64, title: String) {
        qualitySheet = QualityAsk(pageId: page, itemId: item, title: title)
    }

    /// «Сохранить офлайн» from the quality sheet: the video's page, then the save.
    /// `audio`: the voice-overs picked in the sheet («Спрашивать каждый раз»).
    public func saveVideo(itemId: Int64, quality: String, audio: [AudioPick]? = nil) async {
        qualitySheet = nil
        guard let api else { return }
        do {
            let item = try await api.item(id: itemId)
            noteOnline()
            perform(.save(.video(item, quality: quality, audio: audio)))
        } catch {
            consume(error)
            log.error("save video: \(String(describing: error), privacy: .public)")
        }
    }

    /// «Скачать сезон N»: the quality sheet for the season.
    public func askSeasonQuality(page: Int64, series: ItemDetail, season: Season) {
        let episodes = season.episodes.sorted { $0.episodeNo < $1.episodeNo }
        qualitySheet = QualityAsk(pageId: page, itemId: series.id, title: series.title + " · " + EpisodeText.seasonLabel(season),
                                  seasonId: season.id, trackSource: episodes.first?.id, episodes: max(episodes.count, 1),
                                  seriesId: SeriesRef.of(series).id)
    }

    /// «Скачать сезон N» at `quality`: the episodes not saved or queued yet,
    /// if their copies fit on the device (with a margin); else
    /// `seasonProblem` says how much is needed and free.
    public func saveSeason(series: ItemDetail, seasonId: Int64, quality: String, audio: [AudioPick]? = nil) async {
        qualitySheet = nil
        seasonProblem = nil
        guard let api, let season = series.seasons.first(where: { $0.id == seasonId }) else { return }
        let center = downloadCenter
        let all = season.episodes.map(EpisodeSave.key)
        let have = Set(center.entries.filter { $0.state != .failed && $0.state != .interrupted }.map(\.key))
            .union(center.queued.map(\.request.key))
        let todo = season.episodes.sorted { $0.episodeNo < $1.episodeNo }.filter { !have.contains(EpisodeSave.key($0)) }
        // failed ones are retried rather than saved again
        let stopped = all.filter { key in
            center.entries.contains { $0.key == key && ($0.state == .failed || $0.state == .interrupted) }
        }
        let todoKeys = Set(todo.map(EpisodeSave.key))
        let retry = stopped.filter { !todoKeys.contains($0) }
        guard !todo.isEmpty else {
            // nothing new to fetch: the season is still the person's, every episode of it
            center.saveSeason([], claim: all, retry: retry)
            return
        }
        let details: [ItemDetail]
        do {
            details = try await Self.details(todo.map(\.id), api: api)
            noteOnline()
        } catch {
            if !consume(error) {
                seasonProblem = SeasonProblem(title: L10n.seasonLoadFailed, message: AppModel.message(for: error, fallback: L10n.saveFailed))
            }
            return
        }
        let need = details.filter { d in todo.contains { $0.id == d.id } }
        switch SeasonEstimate.check(need, quality: quality, free: center.currentFreeBytes(), pending: center.pendingBytes) {
        case let .tooBig(bytes, free):
            seasonProblem = SeasonProblem(title: L10n.noSpaceOnDevice, message: L10n.seasonTooBig(need: bytes, free: free))
        case .fits:
            let ref = SeriesRef.of(series)
            var estimates: [DownloadKey: Int64] = [:]
            for d in need { estimates[DownloadKey(kind: .episode, id: d.id)] = SeasonEstimate.bytes(d, quality: quality) }
            center.saveSeason(todo.map { DownloadRequest.episode($0, seriesId: ref.id, seriesTitle: ref.title, quality: quality, audio: audio) },
                              estimates: estimates, claim: all, retry: retry)
        }
    }

    /// The episodes' pages, four at a time, in the order asked.
    private static func details(_ ids: [Int64], api: APIClient) async throws -> [ItemDetail] {
        var out: [Int64: ItemDetail] = [:]
        var rest = ids[...]
        while !rest.isEmpty {
            let batch = rest.prefix(4)
            rest = rest.dropFirst(4)
            try await withThrowingTaskGroup(of: ItemDetail.self) { group in
                for id in batch { group.addTask { try await api.item(id: id) } }
                for try await d in group { out[d.id] = d }
            }
        }
        return ids.compactMap { out[$0] }
    }

    /// The voice-overs a copy of the item (a movie, an episode) may carry at `quality`, for the choice before a
    /// download; nil: the server has no such list (an older one), the item no video, or it could not be reached.
    public func copyOptions(itemId: Int64, quality: String) async -> CopyOptions? {
        guard let api, let asked = await askedItem(itemId), let fileId = asked.fileId else { return nil }
        return try? await api.deviceCopyOptions(fileId: fileId, quality: quality)
    }

    /// What the ask sheet ticks first for the item (a movie, an episode; a season: `seriesId`): its series' own
    /// choice of voice-overs («Для этого сериала»); nil: Settings' rule.
    public func askAudioPicks(itemId: Int64, seriesId: Int64?) async -> [AudioPick]? {
        if let seriesId { return titleAudio(seriesId: seriesId) }
        return await askedItem(itemId)?.seriesId.flatMap { titleAudio(seriesId: $0) }
    }

    /// The first video file and the series of the item the download choice is about. The last one is kept: a change
    /// of quality in the ask sheet asks for its tracks again without fetching the page again.
    @ObservationIgnored private var lastAskedItem: (key: String, fileId: Int64?, seriesId: Int64?)?

    private func askedItem(_ itemId: Int64) async -> (fileId: Int64?, seriesId: Int64?)? {
        guard let api, let account else { return nil }
        let key = "\(account.storageKey):\(itemId)"
        if let last = lastAskedItem, last.key == key { return (last.fileId, last.seriesId) }
        guard let item = try? await api.item(id: itemId) else { return nil }
        let found = (fileId: DownloadPlan.videoParts(item).first?.id, seriesId: item.kind == "series" ? item.id : item.card.seriesId)
        lastAskedItem = (key, found.fileId, found.seriesId)
        return found
    }

    /// A series' own choice of voice-overs («Для этого сериала»); nil: as in Settings.
    public func titleAudio(seriesId: Int64) -> [AudioPick]? {
        DownloadAudio.titleChoice(DownloadAudio.seriesScope(seriesId), defaults)
    }

    public func setTitleAudio(_ picks: [AudioPick]?, seriesId: Int64) {
        DownloadAudio.setTitleChoice(picks, for: DownloadAudio.seriesScope(seriesId), defaults)
    }

    /// «Следующие серии автоматически» on a series page.
    public func setSmartDownloads(_ on: Bool, series: ItemDetail) {
        let ref = SeriesRef.of(series)
        downloadCenter.setSmart(seriesId: ref.id, title: ref.title, enabled: on, seasons: series.seasons)
    }

    /// «Оставить» / «Не оставлять» on a saved episode.
    func setKeep(_ keep: Bool, key: DownloadKey) {
        guard key.kind == .episode else { return }
        downloadCenter.setKeep(key.id, keep: keep)
    }

    /// The smart downloads' space check: the episodes' pages give their
    /// sizes; the ones that fit (in order, with what is already coming) are let in.
    func admitSmart(_ requests: [DownloadRequest]) async -> [(DownloadRequest, Int64?)] {
        guard let api, !requests.isEmpty else { return [] }
        guard let details = try? await Self.details(requests.map(\.key.id), api: api) else { return [] }
        let byId = Dictionary(details.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let known = requests.filter { byId[$0.key.id] != nil }
        let sizes = known.map { SeasonEstimate.bytes(byId[$0.key.id]!, quality: $0.quality ?? "auto") }
        let n = SeasonEstimate.admit(sizes, free: downloadCenter.currentFreeBytes(), pending: downloadCenter.pendingBytes)
        return zip(known, sizes).prefix(n).map { ($0.0, Optional($0.1)) }
    }

    /// Now on `account`'s server clock (that account's, whichever is shown),
    /// counted on the device's uptime from the last sync; nil before one.
    func serverNow(_ account: ServerAccount) async -> Date? {
        await serverClock(account.serverId).monotonicServerNow()
    }

    /// Smart downloads look at every series they are on (when the app comes
    /// back, after a video closes): watched copies go, the next ones come.
    public func refreshSmartDownloads() async {
        guard let api, !serverUnavailable else { return }
        for series in downloadCenter.smartSeries.values where series.enabled {
            guard let item = try? await api.item(id: series.seriesId) else { continue }
            downloadCenter.applySmart(seriesId: series.seriesId, seasons: item.seasons)
        }
    }

    /// «Другие профили → Удалить» is for adults only (a kid on a shared
    /// iPad must not wipe the parents' downloads); unknown while offline.
    public var canRemoveOtherProfiles: Bool {
        guard let me else { return false }
        return !me.isKid
    }

    /// «Раньше» / «Позже» under synced lyrics: adults only (the server
    /// refuses a kid's); unknown while offline.
    public var canAdjustLyrics: Bool {
        guard let me else { return false }
        return !me.isKid
    }

    public func removeOtherProfiles() {
        guard canRemoveOtherProfiles else { return }
        downloadCenter.removeOtherProfiles()
    }

    /// A menu action of «На это устройство» on a page (album, book, audiobook, manga).
    func saveAction(_ action: SaveText.Action, request: DownloadRequest) {
        switch action {
        case .save: perform(.save(request))
        case .retry: downloadCenter.retry(request.key)
        case .cancel: perform(.cancelSave(request.key))
        case .remove: perform(.removeDownload(request.key))
        case .keep, .unkeep: setKeep(action == .keep, key: request.key)
        }
    }

    /// A menu action of «Сохранить на устройство» on a film or an episode (`key`): «Сохранить» asks for the
    /// quality first, in the sheet of `page` (`QualityAsk`), the others act at once.
    func videoSaveAction(_ action: SaveText.Action, key: DownloadKey, page: Int64, title: String) {
        switch action {
        case .save: askQuality(page: page, item: key.id, title: title)
        case .retry: downloadCenter.retry(key)
        case .cancel: perform(.cancelSave(key))
        case .remove: perform(.removeDownload(key))
        case .keep, .unkeep: setKeep(action == .keep, key: key)
        }
    }

    /// A menu action of «На это устройство» on a saved (or saving) item.
    func run(_ action: SaveText.Action, on entry: OfflineEntry) {
        switch action {
        case .save, .retry: downloadCenter.retry(entry.key)
        case .cancel: perform(.cancelSave(entry.key))
        case .remove: perform(.removeDownload(entry.key))
        case .keep, .unkeep: setKeep(action == .keep, key: entry.key)
        }
    }

    /// A tap on a song in «На этом устройстве» (`DownloadsView.songTap`).
    public func openSong(_ entry: OfflineEntry) async {
        savedError = nil
        switch DownloadsView.songTap(DownloadCenter.state(of: entry), online: !serverUnavailable) {
        case .playSaved:
            await openSaved(entry)
        case .playOnline:
            guard let api else { return }
            do {
                let song = try await api.track(id: entry.key.id)
                noteOnline()
                perform(.playAudio(AudioRequest(.tracks([song], startIndex: 0))))
            } catch {
                if consume(error) { return }
                audio.showError((error as? APIError)?.message ?? L10n.playFailed)
            }
        case .retry:
            run(.retry, on: entry)
        case nil:
            break
        }
    }

    /// Opens a saved item from the offline home: from its saved page and
    /// files only (web OfflineHome `open`).
    public func openSaved(_ entry: OfflineEntry) async {
        savedError = nil
        let id = entry.key.id
        switch entry.key.kind {
        case .movie, .episode:
            perform(.playVideo(itemId: id, fileId: nil, fromStart: false))
        case .album:
            guard let album = await savedAlbum(id), !album.tracks.isEmpty else {
                savedError = L10n.openSavedFailed
                return
            }
            perform(.playAudio(AudioRequest(.tracks(album.tracks, startIndex: 0))))
        case .track:
            guard let song = await offlineMedia()?.track(id: id) else {
                savedError = L10n.openSavedFailed
                return
            }
            perform(.playAudio(AudioRequest(.tracks([song], startIndex: 0))))
        case .audiobook:
            perform(.playAudio(AudioRequest(.audiobook(bookId: id, fromMs: nil))))
        case .book:
            perform(.read(bookId: id))
        case .comic:
            guard let book = await savedBook(id) else {
                savedError = L10n.openSavedFailed
                return
            }
            // a lone volume is its own series
            let volume = ComicSeriesText.nextVolume(book.volumes)?.volume.id ?? (book.kind == "comic_volume" ? id : nil)
            guard let volume else {
                savedError = L10n.openSavedFailed
                return
            }
            perform(.read(bookId: volume))
        }
    }

    /// A saved movie or episode page, with this device's resume point.
    func savedItem(_ id: Int64) async -> ItemDetail? {
        guard let media = offlineMedia(), var item = await media.item(id: id) else { return nil }
        for kind in [DownloadKey.Kind.movie, .episode] {
            if let p = await media.doneEntry(DownloadKey(kind: kind, id: id))?.localProgress,
               let pos = p.positionMs, let duration = p.durationMs, duration > 0 {
                item.card.progress = min(1, Double(pos) / Double(duration))
            }
        }
        return item
    }

    /// A saved book, audiobook, comic series or volume, with this device's resume point.
    func savedBook(_ id: Int64) async -> BookDetail? {
        #if DEBUG
        if demo != nil, let api { return try? await api.book(id: id) }
        #endif
        guard let media = offlineMedia(), var book = await media.book(id: id) else { return nil }
        // a volume of a saved series keeps its own resume point
        if let p = await media.localProgress(bookId: id) {
            book.progress = BookProgress(fraction: p.fraction ?? book.progress?.fraction ?? 0, locator: p.locator,
                                         positionMs: p.positionMs ?? 0, durationMs: p.durationMs ?? 0)
        }
        return book
    }

    func savedAlbum(_ id: Int64) async -> AlbumDetail? {
        if let album = await offlineMedia()?.album(id: id) { return album }
        #if DEBUG
        // demo mode has no engine: its album comes from the bundled pages
        if demo != nil, let api { return try? await api.album(id: id) }
        #endif
        return nil
    }

    /// The item page: the saved one while the server is unusable, else the
    /// server's, falling back to the saved one when the request fails.
    func loadItem(_ id: Int64, api: APIClient) async throws -> ItemDetail {
        try await savedOrRemote(saved: { await savedItem(id) }, remote: { try await api.item(id: id) })
    }

    private func savedOrRemote<T: Sendable>(saved: () async -> T?, remote: () async throws -> T) async throws -> T {
        if serverUnavailable, let saved = await saved() { return saved }
        do {
            let value = try await remote()
            noteOnline()
            return value
        } catch {
            guard Self.unreachable(error), let saved = await saved() else { throw error }
            consume(error)
            return saved
        }
    }

    /// No answer from the server at all (a transport error, whatever its code).
    static func isOffline(_ error: Error) -> Bool {
        if case .offline? = error as? APIError { return true }
        if let url = error as? URLError { return url.code != .cancelled }
        return false
    }

    /// The server cannot be used from here (a hidden item's 404 is not
    /// that: its saved copy is not opened).
    static func unreachable(_ error: Error) -> Bool {
        switch error as? APIError {
        case .offline?, .forbidden(_, remotePasswordless: true)?: true
        default: false
        }
    }

    /// The book page, the same way.
    func loadBook(_ id: Int64, api: APIClient) async throws -> BookDetail {
        try await savedOrRemote(saved: { await savedBook(id) }, remote: { try await api.book(id: id) })
    }

    // MARK: browse

    /// Loads Главная. A quiet reload (after `library.updated`) never replaces
    /// what is on screen with an error. Whoever asks (the screen, a library
    /// event, the app coming back, a closed player, a new language), the
    /// answer to a later request is never replaced by an earlier one's, and
    /// an answer for a profile that has since been left is dropped.
    /// `online`: Главная's own load and refresh ask for what is watched outside the library too
    /// (`/api/home?addons=1&family=1`, two addon hooks on the server); a reload after a library event or a closed player
    /// asks for the library's Home alone and keeps the online cards already shown (`Home.keepingOnline`).
    public func loadHome(quiet: Bool = false, online: Bool = true) async {
        guard let api else { return }
        homeAsked += 1
        let mine = homeAsked
        if !quiet { homeError = nil }
        // nothing on screen yet: the last answer kept on this device shows at once (the
        // server's replaces it below); a kept answer never replaces one from the server
        if home == nil, let cached = await cachedHome(api, online: online), api === self.api, home == nil, mine > homeShown {
            home = cached
        }
        do {
            // Главная also lists what is watched outside the library (its cards open by `Route.of`, never by id)
            let answer = online ? try await api.home(online: true) : try await api.home().keepingOnline(from: home)
            guard api === self.api, mine > homeShown else { return }
            homeShown = mine
            home = answer
            homeError = nil
            noteOnline()
        } catch {
            guard !quiet, api === self.api, mine > homeShown else { return }
            if !consume(error) { homeError = Self.message(for: error, fallback: L10n.homeLoadFailed) }
        }
    }

    /// Главная as kept on this device: the online answer (with the addons' and the Family's cards), else the
    /// library's (kept after a closed player or a library event, when the online one was forgotten).
    private func cachedHome(_ api: APIClient, online: Bool) async -> Home? {
        guard let reads = api.cachedReads() else { return nil }
        if online, let home = try? await reads.home(online: true) { return home }
        return try? await reads.home()
    }

    /// «Кэш» in Настройки: the kept answers and the covers and pages of the server's session cache, in bytes
    /// (downloads are not in it).
    public func cacheBytes() async -> Int64 {
        let answers = await responseCache?.totalBytes() ?? 0
        let images = session.configuration.urlCache?.currentDiskUsage ?? 0
        return Int64(answers + images)
    }

    /// «Очистить кэш»: every profile's kept answers and the covers and pages on disk (what is on screen stays
    /// in memory). Downloads stay.
    public func clearCache() async {
        // the disk work runs off the main actor
        let images = session.configuration.urlCache
        await Task.detached { images?.removeAllCachedResponses() }.value
        await responseCache?.removeAll()
    }

    /// The session on screen was opened from the kept answers (`launch`) and the server has not confirmed it yet.
    @ObservationIgnored private(set) var sessionFromCache = false

    /// `loadHome` requests so far, and the one whose answer is on screen
    /// (or was dropped with its profile: `resetBrowse`).
    @ObservationIgnored private var homeAsked = 0
    @ObservationIgnored private var homeShown = 0

    /// Reacts to an error from a screen while signed in. The remote-passwordless
    /// 403 changes the phase (true). A 401 asks `/api/me` (`checkSession`) and
    /// leaves the screen its own error (false). Offline only marks the
    /// session offline: MainView stays, the screen shows its own error with
    /// «Повторить», and writes are disabled until the server answers again.
    @discardableResult
    public func consume(_ error: Error) -> Bool {
        switch error as? APIError {
        case .unauthorized?:
            handle(error)
            return false
        case .forbidden(_, remotePasswordless: true)?:
            handle(error)
            return true
        case .offline?:
            if !isOffline { probeSoon() }
            markUnavailable()
            isOffline = true
            return false
        default:
            return false
        }
    }

    /// A request found the server gone: let the watcher probe now, so it
    /// keeps retrying (every 30 s) until the server answers again.
    private func probeSoon() {
        guard let connectivity else { return }
        Task { await connectivity.probeNow() }
    }

    /// A request from a screen reached the server.
    public func noteOnline() {
        if isOffline {
            isOffline = false
            // the event stream's backoff was for an unreachable server
            eventsReachable = true
            eventPause?.cancel()
        }
        reconcileIfNeeded()
    }

    /// iPhone (compact width): the queue swaps with the cover instead of a
    /// column beside it. MainView sets it from the size class.
    public private(set) var compactWidth = false

    public func setCompactWidth(_ compact: Bool) {
        compactWidth = compact
        // the window narrowed to a phone's width on the search tab: home
        if compact && tab == .search { tab = .home }
    }

    /// Selects a tab.
    public func select(_ tab: MainTab) {
        // search opened from a section looks through that section; the scope control widens it
        if tab == .search && self.tab != .search { search.scope = SearchScope(tab: self.tab) }
        // iPhone: no search tab; the search page goes on the current stack
        if tab == .search && compactWidth {
            if paths[self.tab]?.last != .search { open(.search) }
            return
        }
        self.tab = tab
    }

    /// The stack routes are pushed on: the current tab's.
    public var activeStack: MainTab { tab }

    /// Pushes a route on the active stack.
    public func open(_ route: Route) {
        paths[activeStack, default: []].append(route)
    }

    /// «Перейти к артисту/альбому» from a song menu, which «Сейчас играет»
    /// and its queue have too: the player collapses first, else the page is
    /// pushed under it. On iPhone the queue swap goes as well (the next
    /// open shows the cover); a wide queue column stays as it was.
    func openFromPlayer(_ route: Route) {
        nowPlayingOpen = false
        if compactWidth { queueOpen = false }
        open(route)
    }

    // MARK: events

    /// Opens `/api/events` and keeps it open while the app is active: the
    /// stream reconnects `eventRetryDelay` after it ends or fails (doubling
    /// while the server stays unreachable).
    public func startEvents() {
        guard eventTask == nil else { return }
        eventsReachable = false
        eventTask = Task { [weak self] in
            var wait = self?.eventRetryDelay ?? .seconds(5)
            while !Task.isCancelled {
                guard let self else { return }
                guard let api = self.api, api.hasToken, self.phase == .main else {
                    // RootView starts it again when the phase becomes .main
                    self.eventTask = nil
                    return
                }
                do {
                    let stream = try await api.events()
                    self.noteOnline()
                    // what was said while the stream was away: the invitations, and the session this device is in
                    // (only where the voice service answers)
                    self.togetherTask = Task { await self.refreshTogetherOnConnect() }
                    wait = self.eventRetryDelay
                    for try await event in stream {
                        self.receive(event)
                    }
                    self.log.info("events: closed by the server")
                } catch {
                    switch error as? APIError {
                    case .unauthorized?:
                        // `/api/me` decides; an expired session leaves .main and ends the loop
                        self.handle(error)
                    case .forbidden(_, remotePasswordless: true)?:
                        // the profile is refused here: the app reacts, the stream stops
                        self.eventTask = nil
                        self.handle(error)
                        return
                    case .offline?:
                        self.isOffline = true
                        self.log.info("events: offline")
                    default:
                        self.log.info("events: \(String(describing: error), privacy: .public)")
                    }
                }
                if !self.eventsReachable {
                    let pause = Task { _ = try? await Task.sleep(for: wait) }
                    self.eventPause = pause
                    await withTaskCancellationHandler { await pause.value } onCancel: { pause.cancel() }
                    self.eventPause = nil
                }
                wait = self.eventsReachable ? self.eventRetryDelay : min(wait * 2, max(self.eventRetryLimit, self.eventRetryDelay))
                self.eventsReachable = false
            }
        }
    }

    /// Closes the stream (the app went to the background).
    public func stopEvents() {
        eventTask?.cancel()
        eventTask = nil
    }

    // MARK: the interface language

    /// Reads the profile's interface language and switches to it (an older
    /// server without the route keeps the device's).
    func refreshUILanguage(_ client: APIClient? = nil) async {
        guard let client = client ?? api, let lang = try? await client.uiLanguage() else { return }
        applyUILanguage(lang)
    }

    /// «Язык интерфейса»: "" as the profile says, "ru", "en". Applies at once.
    public func setUILanguage(_ choice: String) async {
        guard let api else { return }
        do {
            applyUILanguage(try await api.setUILanguage(choice))
        } catch {
            if consume(error) { return }
            log.error("ui-language: \(String(describing: error), privacy: .public)")
        }
    }

    private func applyUILanguage(_ lang: UILanguage) {
        uiLanguage = lang
        guard L10n.apply(effective: lang.effective, defaults: defaults) else { return }
        // the server's own texts (channel names, shelves, errors) in the same language
        APIClient.language = L10n.interfaceLanguage
        publishWidgetSession()
        uiLanguageVersion += 1
        libraryVersion += 1
        search.refresh(api: api)
        Task { await loadHome(quiet: true) }
    }

    func receive(_ event: ServerEvent) {
        if event.type.hasPrefix("together.") {
            receiveTogether(event)
            return
        }
        // a request was answered
        if event.type == "request.changed" { refreshRequests() }
        guard event.type == "library.updated" else { return }
        scheduleLibraryBump()
    }

    /// A kid's list of asked titles, once something has read it.
    private func refreshRequests() {
        guard canRequest, requests.loaded else { return }
        Task { await requests.refresh(api: api) }
    }

    /// The first event of a burst starts the wait; the others join it.
    private func scheduleLibraryBump() {
        guard libraryBump == nil else { return }
        let delay = libraryDebounce
        libraryBump = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            self.libraryBump = nil
            self.libraryVersion += 1
            self.reloadAfterLibraryChange()
        }
    }

    /// What a burst of library events reloads once: a new title shows in the results, the asked titles move to
    /// «в библиотеке» and Главная is read again.
    private func reloadAfterLibraryChange() {
        refreshRequests()
        search.refresh(api: api)
        // the reload still on its way is dropped (`loadHome` itself keeps an older answer from landing last)
        homeReload?.cancel()
        homeReload = Task { await loadHome(quiet: true, online: false) }
    }

    /// The reload a library event started (tests wait for it).
    @ObservationIgnored private(set) var homeReload: Task<Void, Never>?

    // MARK: playback

    /// The progress queue of the signed-in profile.
    public func progressSync() -> ProgressSync? {
        account.map(progressSync(for:))
    }

    /// The progress queue of `account` (the profile being left keeps its own until it is sent).
    private func progressSync(for account: ServerAccount) -> ProgressSync {
        if let s = syncs[account.storageKey] { return s }
        let file = supportDirectory.map { ProgressSync.file(for: account, in: $0) } ?? ProgressSync.defaultFile(for: account)
        // a saved item keeps its own resume point on this device (the
        // reconciler compares it with the server's when back online)
        let s = ProgressSync(file: file, clock: serverClock(account.serverId)) { [weak self] p in
            Task { @MainActor in await self?.recordLocal(p, account: account) }
        }
        syncs[account.storageKey] = s
        return s
    }

    private func recordLocal(_ p: PendingProgress, account: ServerAccount) async {
        guard let downloads, p.userId == account.userId else { return }
        let local = LocalProgress(positionMs: p.positionMs, durationMs: p.durationMs, locator: p.locator, fraction: p.fraction, at: p.at)
        await downloads.libraries.library(for: account).recordLocalProgress(local, itemId: p.itemId)
    }

    /// The music plays queue of the signed-in profile.
    public func playSync() -> PlaySync? {
        account.map(playSync(for:))
    }

    private func playSync(for account: ServerAccount) -> PlaySync {
        if let s = playSyncs[account.storageKey] { return s }
        let file = supportDirectory.map { PlaySync.file(for: account, in: $0) } ?? PlaySync.defaultFile(for: account)
        let s = PlaySync(file: file, clock: serverClock(account.serverId))
        playSyncs[account.storageKey] = s
        return s
    }

    /// Sends the profile's queued positions, plays and annotations (launch, foreground, network back).
    public func flushProgress() async {
        guard let api, api.hasToken, let account, let sync = progressSync() else { return }
        _ = await sync.flush(api, userId: account.userId)
        if let plays = playSync() { _ = await plays.flush(api) }
        if let notes = await annotationSync() { _ = await notes.flush(api) }
    }

    /// The bookmarks, highlights and notes of the signed-in profile. The
    /// first time on this device for the account, the reader's local-only
    /// bookmarks of old move into it (and so to the server).
    public func annotationSync() async -> AnnotationSync? {
        guard let account else { return nil }
        if let s = annotationSyncs[account.storageKey] { return s }
        let file = supportDirectory.map { AnnotationSync.file(for: account, in: $0) } ?? AnnotationSync.defaultFile(for: account)
        let s = AnnotationSync(file: file)
        annotationSyncs[account.storageKey] = s
        // bookmarks were per server and profile (ReaderBookmarks scope)
        await s.adoptLocalBookmarks(scope: "\(account.serverId).\(account.userId)", defaults: defaults)
        return s
    }

    /// An item's annotations for a reader or the audiobook player: this
    /// device's copy first, the server's merged in, every change kept and sent.
    public func readerAnnotations(itemId: Int64) -> ReaderAnnotations? {
        guard let api, api.hasToken else { return nil }
        return ReaderAnnotations(
            local: { [weak self] in await self?.annotationSync()?.live(itemId: itemId) ?? [] },
            refresh: { [weak self] in
                guard let self, !self.serverUnavailable, let s = await self.annotationSync() else { return nil }
                _ = await s.flush(api)
                return await s.refresh(api, itemId: itemId)
            },
            write: { [weak self] a in
                guard let self, let s = await self.annotationSync() else { return AnnotationWrite(current: a, refused: false) }
                return await s.write(a, itemId: itemId, api: api, offline: self.serverUnavailable)
            },
            failed: { [weak self] in await self?.annotationSync()?.failed(itemId: itemId) ?? [] })
    }

    /// «Отметить как просмотренное/непросмотренное». Once the server has the
    /// mark, this profile's positions of the item (and of a series'
    /// episodes) queued before it are dropped: the server ignores them now,
    /// and they must not decide where it opens here. A failed mark keeps them.
    public func setWatched(_ item: ItemDetail, watched: Bool) async throws {
        guard let api else { return }
        let markedAt = Date()
        try await api.setWatched(id: item.id, watched: watched)
        noteOnline()
        await discardQueued([item.id] + item.seasons.flatMap(\.episodes).map(\.id), before: markedAt)
    }

    /// «Отметить просмотренной» of one episode (its card on a series page), as `setWatched`.
    public func setEpisodeWatched(_ id: Int64, watched: Bool) async throws {
        guard let api else { return }
        let markedAt = Date()
        try await api.setWatched(id: id, watched: watched)
        noteOnline()
        await discardQueued([id], before: markedAt)
    }

    /// The current profile's queued positions of `ids` made by `before`.
    private func discardQueued(_ ids: [Int64], before: Date) async {
        guard let sync = progressSync(), let userId = account?.userId else { return }
        for id in ids { await sync.discard(itemId: id, userId: userId, madeBy: before) }
    }

    /// The media key provider of the current client.
    private func mediaKeyProvider(_ api: APIClient) -> MediaKeyProvider {
        if let mk = mediaKeys, mk.client == ObjectIdentifier(api) { return mk.provider }
        let keys = MediaKeyProvider(api: api)
        mediaKeys = (ObjectIdentifier(api), keys)
        return keys
    }

    /// A player for the signed-in profile (nil when signed out).
    public func makeVideoController() -> VideoPlayerController? {
        guard let api, api.hasToken, let account, let sync = progressSync() else { return nil }
        let keys = mediaKeyProvider(api)
        let deps = VideoPlayerDependencies(
            api: api, userId: account.userId, progress: sync, local: currentLocalMedia, defaults: defaults, mediaKeys: keys,
            playlistSession: plainSession,
            isOffline: { [weak self] in self?.serverUnavailable ?? false },
            consume: { [weak self] error in self?.consume(error) },
            caps: PlayCaps.apple(av1: VideoCaps.hardwareAV1),
            isKid: me?.isKid ?? false,
            memory: trackMemory
        )
        let controller = VideoPlayerController(dependencies: deps, engine: makePlayerEngine())
        controller.autoplay = isLive
        return controller
    }

    /// The audio player's services for the signed-in profile (nil when signed out).
    public func makeAudioDependencies() -> AudioPlayerDependencies? {
        guard let api, api.hasToken, let account, let progress = progressSync(), let plays = playSync() else { return nil }
        let resolver = api.resolver
        let probeSession = plainSession
        return AudioPlayerDependencies(
            api: api, userId: account.userId, progress: progress, plays: plays, local: currentLocalMedia, defaults: defaults,
            mediaKeys: mediaKeyProvider(api),
            isOffline: { [weak self] in self?.serverUnavailable ?? false },
            isRemote: {
                // the first address is the home one; any other means away
                let list = await resolver.addresses
                let active = await resolver.active()
                return list.count > 1 && active != list[0]
            },
            probe: { url in await AudioSource.probe(url, session: probeSession) },
            consume: { [weak self] error in self?.consume(error) }
        )
    }

    /// «Перемешать все», a genre tile, an artist's «Перемешать»: the server's
    /// random tracks of the source, played shuffled. Without the server (or
    /// when the request finds it gone) the saved songs of that source play
    /// instead; nothing to play, or any other failure, shows
    /// `L10n.shuffleFailed` (or the server's own message) in the player.
    public func shuffle(_ source: ShuffleSource) async {
        guard let api else { return }
        var online: [TrackDTO]?
        if !serverUnavailable {
            do {
                online = try await api.shuffle(source)
                noteOnline()
            } catch {
                let handled = consume(error)
                guard Self.unreachable(error) else {
                    if handled { return } // the blocked screen says it
                    log.error("shuffle: \(String(describing: error), privacy: .public)")
                    audio.showError((error as? APIError)?.message ?? L10n.shuffleFailed)
                    return
                }
            }
        }
        let list: [TrackDTO]
        if let online { list = online } else { list = await downloadCenter.savedTracks(for: source) }
        guard !list.isEmpty else {
            audio.showError(L10n.shuffleFailed)
            return
        }
        // the server's list is already random; the saved songs come in album
        // order, so they start at a random one (the queue shuffles the rest)
        let start = online == nil ? Int(shuffleSeed() % UInt64(list.count)) : 0
        perform(.playAudio(AudioRequest(.tracks(list, startIndex: start), shuffle: true)))
    }

    /// Where an offline shuffle starts (tests fix it).
    @ObservationIgnored var shuffleSeed: () -> UInt64 = { UInt64.random(in: 0...UInt64.max) }

    /// What was played last on this device, by profile: «play» with no name goes on with it.
    enum LastPlayed: Equatable {
        case book(Int64), album(Int64)
    }

    private var lastPlayedKey: String? { account.map { "vault.audio.last.\($0.storageKey)" } }

    var lastPlayed: LastPlayed? {
        guard let key = lastPlayedKey, let parts = defaults.string(forKey: key)?.split(separator: ":"), parts.count == 2,
              let id = Int64(parts[1]) else { return nil }
        return parts[0] == "book" ? .book(id) : .album(id)
    }

    private func rememberPlayed(_ request: AudioRequest) {
        guard let key = lastPlayedKey else { return }
        switch request.content {
        case let .audiobook(bookId, _):
            defaults.set("book:\(bookId)", forKey: key)
        case let .tracks(list, startIndex):
            guard list.indices.contains(startIndex), list[startIndex].albumId > 0 else { return }
            defaults.set("album:\(list[startIndex].albumId)", forKey: key)
        }
    }

    /// Plays music or an audiobook (a video on screen closes first).
    func playAudio(_ request: AudioRequest) {
        guard let api, let deps = makeAudioDependencies() else { return }
        rememberPlayed(request)
        video?.close()
        live?.close()
        audio.dependencies = deps
        audioTask?.cancel()
        audioTask = Task {
            switch request.content {
            case let .tracks(list, startIndex):
                await audio.play(tracks: list, startAt: startIndex, shuffle: request.shuffle)
            case let .audiobook(bookId, fromMs):
                do {
                    let book = try await loadBook(bookId, api: api)
                    guard !Task.isCancelled else { return }
                    await audio.playBook(book, fromMs: fromMs)
                } catch {
                    consume(error)
                    log.error("audiobook: \(String(describing: error), privacy: .public)")
                }
            }
        }
    }

    /// Opens the player for a movie, an episode, or a series' next episode; `position` (seconds) is a place chosen
    /// already (a Family member's own mark, put back): it starts there.
    func playVideo(itemId: Int64, fileId: Int64?, fromStart: Bool, at position: Double? = nil,
                   together join: (join: TogetherJoin, receivedAt: Int64)? = nil) {
        video?.close()
        live?.close()
        // the video takes the sound and the lock screen; it hands them back on close
        audio.yieldSession()
        guard let api, let controller = makeVideoController() else { return }
        controller.onClose = { [weak self, weak controller] in
            guard let self, let controller else { return }
            self.videoClosed(controller)
        }
        controller.reopen = { [weak self] in self?.playVideo(itemId: itemId, fileId: fileId, fromStart: fromStart, at: position) }
        video = controller
        if let join { attachTogether(join.join, to: controller, receivedAt: join.receivedAt) }
        videoTask = Task {
            do {
                var item = try await loadItem(itemId, api: api)
                var series: ItemDetail?
                if item.kind == "series" || item.kind == "season" {
                    // a series plays its next episode
                    guard let ep = ActionBarState(item: item, offline: false).episode else { throw APIError.notFound(nil) }
                    let parent = item
                    item = try await loadItem(ep.id, api: api)
                    // the series' page is already here: not asked for again
                    if parent.kind == "series", item.seriesId == parent.id, !serverUnavailable { series = parent }
                }
                var seriesLoad: Task<ItemDetail?, Never>?
                if series == nil, item.kind == "episode", let seriesId = item.seriesId, !serverUnavailable {
                    // asked for while the player gets ready (the title line and the next episode)
                    seriesLoad = Task { try? await api.item(id: seriesId) }
                }
                let index = fileId.flatMap { id in item.files.firstIndex { $0.id == id } } ?? 0
                guard !controller.isClosed else {
                    seriesLoad?.cancel()
                    return
                }
                await controller.start(item: item, fileIndex: index, fromStart: fromStart, series: series, seriesLoad: seriesLoad,
                                       at: position)
            } catch {
                controller.showError(error)
            }
        }
    }

    /// Opens the player for a stream that is not a library file: what a way
    /// of an addon made (`AppModel+Ways`).
    func playStream(_ stream: WayStream) {
        // a player does not open over a sheet that is still closing: it follows `wayPickerDismissed`
        if wayPicker != nil {
            wayPendingStream = stream
            closeWayPicker()
            return
        }
        video?.close()
        live?.close()
        audio.yieldSession()
        guard let controller = makeVideoController() else { return }
        controller.onClose = { [weak self, weak controller] in
            guard let self, let controller else { return }
            self.videoClosed(controller)
        }
        video = controller
        videoTask = Task { await controller.start(stream: stream) }
    }

    /// The player is on screen: it takes Space, ←/→ and ⌘W.
    public func videoAppeared() {
        if let video { commandTarget = video }
    }

    /// The player view went away (closed, or the window closed).
    func videoDisappeared(_ controller: VideoPlayerController) {
        if commandTarget === controller { commandTarget = nil }
    }

    func videoClosed(_ controller: VideoPlayerController) {
        if commandTarget === controller { commandTarget = nil }
        if video === controller {
            video = nil
            // closing the player leaves the session (the others go on)
            leaveTogether(videoPlays: false)
        }
        audio.reclaimSession()
        videoTask?.cancel()
        videoTask = nil
        // «Продолжить» and the item page show the new position once it is saved
        Task {
            await controller.closeTask?.value
            progressVersion += 1
            await refreshSmartDownloads()
            await loadHome(quiet: true, online: false)
        }
    }

    // MARK: trailers

    /// Plays a trailer in the app: the server's copy when it offers one
    /// (`play`), else the site's embedded player. Nothing is reported.
    func playTrailer(_ trailer: Trailer) {
        video?.close()
        live?.close()
        self.trailer?.close()
        audio.yieldSession()
        #if DEBUG
        let demo = self.demo != nil
        #else
        let demo = false
        #endif
        let player = TrailerPlayer(trailer: trailer, api: api,
                                   resolve: { api, playback in
                                       #if DEBUG
                                       // the demo plays its bundled clip
                                       if demo { return DemoData.clip }
                                       #endif
                                       return await api.trailerURL(playback)
                                   },
                                   consume: { [weak self] error in self?.consume(error) ?? false })
        player.onClose = { [weak self, weak player] in
            guard let self, let player, self.trailer === player else { return }
            self.trailer = nil
            self.audio.reclaimSession()
        }
        self.trailer = player
        player.start()
    }

    // MARK: live channels

    /// A live player for the signed-in profile (nil when signed out).
    public func makeLiveController(channel: Channel, among channels: [Channel],
                                   filter: ChannelFilter = .all) -> LivePlayerController? {
        guard let api, api.hasToken else { return nil }
        let deps = LivePlayerDependencies(api: api, mediaKeys: mediaKeyProvider(api), playlistSession: plainSession,
                                          consume: { [weak self] error in self?.consume(error) },
                                          trackMemory: ExternalTrackMemory(defaults: defaults), defaults: defaults)
        let make = makePlayerEngine
        let controller = LivePlayerController(dependencies: deps, engine: make(), channel: channel, channels: channels,
                                              filter: filter, makeEngine: { make() })
        controller.autoplay = isLive
        return controller
    }

    /// The channel the player tuned in last (each zap moves it); «ТВ»
    /// tints it until its next refresh reads the server's `lastChannel`.
    public private(set) var lastTunedChannel: Int64?

    /// Opens a channel live (a video or another channel on screen closes first).
    func watchChannel(_ channel: Channel, among channels: [Channel], filter: ChannelFilter = .all) {
        video?.close()
        live?.close()
        audio.yieldSession()
        guard let controller = makeLiveController(channel: channel, among: channels, filter: filter) else { return }
        controller.onClose = { [weak self, weak controller] in
            guard let self, let controller else { return }
            self.liveClosed(controller)
        }
        controller.onChannel = { [weak self] id in self?.lastTunedChannel = id }
        lastTunedChannel = channel.id
        #if DEBUG
        controller.demoStream = demo?.liveStream
        // the demo's live route plays its stream (the picture under the chrome)
        if controller.demoStream != nil { controller.autoplay = true }
        #endif
        live = controller
        controller.start()
    }

    /// The live player is on screen: it takes Space, ↑/↓ and ⌘W.
    public func liveAppeared() {
        if let live { commandTarget = live }
    }

    func liveDisappeared(_ controller: LivePlayerController) {
        if commandTarget === controller { commandTarget = nil }
    }

    func liveClosed(_ controller: LivePlayerController) {
        if commandTarget === controller { commandTarget = nil }
        if live === controller { live = nil }
        audio.reclaimSession()
    }

    // MARK: reading

    /// The reader's services for the signed-in profile (nil when signed out).
    public func makeReaderServices(bookId: Int64) -> ReaderServices? {
        guard let api, api.hasToken, let account, let sync = progressSync() else { return nil }
        let userId = account.userId
        var services = ReaderServices(
            loadBook: { [weak self] in
                guard let self else { return try await api.book(id: bookId) }
                let book = try await self.loadBook(bookId, api: api)
                return await self.withNewestReading(book, bookId: bookId, sync: sync, api: api, userId: userId)
            },
            // the local queue first, then the server (one path online and offline)
            record: { position, at in
                await sync.record(PendingProgress(itemId: bookId, userId: userId, at: at, locator: position.locator, fraction: position.fraction))
            },
            send: { [weak self] in
                if self?.serverUnavailable ?? false { return false }
                _ = await sync.flush(api, userId: userId)
                return !(await sync.pending().contains { $0.itemId == bookId && $0.userId == userId })
            },
            source: offlineMedia().map { LocalFirstBookSource(local: $0, remote: makeBookSource(api)) } ?? makeBookSource(api),
            defaults: defaults
        )
        services.consume = { [weak self] error in self?.consume(error) }
        services.perform = { [weak self] action in self?.perform(action) }
        // offline, a save that reached the local queue is saved: no failure note
        services.offline = { [weak self] in self?.serverUnavailable ?? false }
        // bookmarks, highlights and notes: per server and profile, synced
        services.annotations = readerAnnotations(itemId: bookId)
        #if DEBUG
        // demo screenshots keep the panels up
        if demo != nil { services.chromeDelay = .seconds(3600) }
        #endif
        return services
    }

    /// The book with the position it opens at: this device's queued one
    /// when it is newer than the server's (a flush that timed out), compared
    /// in server time, as the players do. Otherwise the first page turn would
    /// record over the further position still waiting in the queue.
    func withNewestReading(_ book: BookDetail, bookId: Int64, sync: ProgressSync, api: APIClient, userId: Int64) async -> BookDetail {
        let reading: @Sendable (PendingProgress) -> Bool = { $0.locator?.isEmpty == false }
        guard await sync.queuedNewer(itemId: bookId, userId: userId, than: nil, where: reading) != nil else { return book }
        var serverAt: Date?
        if !serverUnavailable {
            serverAt = try? await api.progress(itemId: bookId).updatedAt
        }
        guard let q = await sync.queuedNewer(itemId: bookId, userId: userId, than: serverAt, where: reading) else { return book }
        var b = book
        b.progress = BookProgress(fraction: q.fraction ?? b.progress?.fraction ?? 0, locator: q.locator,
                                  positionMs: b.progress?.positionMs ?? 0, durationMs: b.progress?.durationMs ?? 0)
        return b
    }

    /// Opens a book full screen (EPUB, FB2, MOBI, AZW3, PDF, a comic volume;
    /// other formats say why not); a video closes first.
    func openReader(bookId: Int64) {
        guard let services = makeReaderServices(bookId: bookId) else { return }
        video?.close()
        live?.close()
        present(ReaderModel(bookId: bookId, services: services))
    }

    /// Shows `reader` (the screen loads its book).
    func present(_ reader: ReaderModel) {
        self.reader?.close()
        reader.onClose = { [weak self, weak reader] in
            guard let self, let reader else { return }
            self.readerClosed(reader)
        }
        // a sheet with a text field (search) takes Space and ←/→ back from the menu
        reader.onSheetChange = { [weak self] in self?.commandTargetChanged() }
        self.reader = reader
    }

    /// The reader is on screen: it takes Space, ←/→ and ⌘W.
    public func readerAppeared() {
        if let reader { commandTarget = reader }
    }

    /// The reader's view went away.
    func readerDisappeared(_ reader: ReaderModel) {
        if commandTarget === reader { commandTarget = nil }
    }

    private func readerClosed(_ reader: ReaderModel) {
        if commandTarget === reader { commandTarget = nil }
        guard self.reader === reader else { return }
        self.reader = nil
        // «Читаю сейчас» shows the new position once it is saved
        Task {
            await reader.saveTask?.value
            progressVersion += 1
            await loadHome(quiet: true, online: false)
        }
    }

    /// «Отметить как прочитанное/непрочитанное» (online only). Once the
    /// server has it, this profile's positions of the book queued before it
    /// are dropped (as `setWatched`).
    public func setRead(bookId: Int64, read: Bool) async throws {
        guard let api else { return }
        let markedAt = Date()
        try await api.setWatched(id: bookId, watched: read)
        noteOnline()
        await discardQueued([bookId], before: markedAt)
    }

    // MARK: helpers

    /// `account`: the signed-in profile, whose answers the client keeps (`ResponseCache`).
    func makeClient(serverId: String, addresses: [URL], token: String?, account: ServerAccount? = nil) -> APIClient {
        let answers = responseCache.flatMap { cache in account.map { (cache: cache, partition: ResponseCache.partition(for: $0)) } }
        return APIClient(resolver: resolver(serverId: serverId, addresses: addresses), token: token, session: session,
                         plainSession: plainSession, clock: serverClock(serverId), answers: answers)
    }

    /// The server's resolver; `addresses` only seeds a new one (callers that
    /// change the list call `setAddresses`).
    func resolver(serverId: String, addresses: [URL]) -> AddressResolver {
        if let r = resolvers[serverId] { return r }
        let probed = probed
        let r = AddressResolver(addresses: addresses, serverId: serverId,
                                probe: AddressResolver.healthProbe(session: plainSession) { url, health, date in
                                    probed.withLock { $0[url] = (health, date) }
                                })
        resolvers[serverId] = r
        if let downloads { Task { await downloads.useResolver(r, for: serverId) } }
        return r
    }

    func serverClock(_ serverId: String) -> ServerClock {
        if let c = clocks[serverId] { return c }
        let c = ServerClock(defaults: defaults, serverId: serverId)
        clocks[serverId] = c
        return c
    }

    private func updateClock(serverId: String, serverDate: Date?) async {
        if let serverDate { await serverClock(serverId).update(serverDate: serverDate, at: Date()) }
    }

    /// Trims, adds `http://` when there is no scheme, drops trailing slashes.
    static func normalize(_ input: String) -> URL? {
        var s = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if !s.contains("://") { s = "http://" + s }
        while s.hasSuffix("/") { s.removeLast() }
        guard let url = URL(string: s), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              url.host()?.isEmpty == false
        else { return nil }
        return url
    }

    /// A plain-http address on a host outside the home network: the token
    /// and the password would cross the internet unencrypted. Local hosts
    /// (private and link-local IPs, `.local`, `.lan`, `.home.arpa`, names
    /// without a dot) and Tailscale (100.64/10, `.ts.net`: WireGuard
    /// encrypts it) are fine.
    public static func isInsecureRemote(_ input: String) -> Bool {
        guard let url = normalize(input), url.scheme?.lowercased() == "http",
              var host = url.host(percentEncoded: false)?.lowercased() else { return false }
        if host.hasPrefix("[") && host.hasSuffix("]") { host = String(host.dropFirst().dropLast()) }
        // IPv6: loopback, link-local fe80::/10, unique-local fc00::/7
        if host.contains(":") { return !LocalAddress.isPrivate(host) }
        let octets = host.split(separator: ".").compactMap { UInt8($0) }
        if octets.count == 4, host.split(separator: ".").count == 4 {
            let tailscale = octets[0] == 100 && (64...127).contains(octets[1])
            return !(tailscale || LocalAddress.isPrivate(host))
        }
        if !host.contains(".") { return false }
        let localSuffixes = [".local", ".lan", ".home", ".home.arpa", ".internal", ".localhost", ".ts.net"]
        return !localSuffixes.contains { host.hasSuffix($0) }
    }

    /// What to show for an error: the server's message, or a fallback.
    static func message(for error: Error, fallback: String = L10n.genericError) -> String {
        guard let e = error as? APIError else { return fallback }
        if case .offline = e { return L10n.offline }
        return e.message ?? fallback
    }

    /// The prefilled «Имя устройства». Demo mode (screenshots) never shows
    /// the real Mac's name.
    public var suggestedDeviceName: String {
        #if os(macOS)
        isLive ? Self.defaultDeviceName : "Mac"
        #else
        Self.defaultDeviceName
        #endif
    }

    /// What this app tells the server it runs on: `ios` on an iPhone, `ipados` on an iPad.
    public static var devicePlatform: String {
        #if os(iOS)
        switch UIDevice.current.userInterfaceIdiom {
        case .phone: DeviceIdentity.platform(idiom: .phone)
        case .pad: DeviceIdentity.platform(idiom: .pad)
        default: DeviceIdentity.platform(idiom: .other)
        }
        #else
        "macos"
        #endif
    }

    /// The device model on iOS, the Mac's name on macOS.
    public static var defaultDeviceName: String {
        #if os(iOS)
        UIDevice.current.model
        #else
        // SystemConfiguration reads the name locally; Host.current() can
        // block on name resolution
        (SCDynamicStoreCopyComputerName(nil, nil) as String?) ?? "Mac"
        #endif
    }
}
