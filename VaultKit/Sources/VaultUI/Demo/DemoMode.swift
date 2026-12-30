#if DEBUG
import Foundation
import VaultCore
#if os(iOS)
import UIKit
#endif

/// `-VaultDemo 1`: the app runs against the captured JSON in Resources/Demo
/// instead of a server. `-VaultScreen <route>` opens a named screen;
/// `-VaultSnapshotPath <png>` (macOS) writes the window to a PNG and quits.
/// Debug builds only: the whole demo (this file, DemoURLProtocol,
/// WindowSnapshot, the component catalogue) is compiled out of Release, and
/// its bundle drops the fixtures (project.yml, «Drop demo fixtures»).
public struct DemoMode: Sendable, Equatable {
    public var route: String
    public var snapshotPath: String?
    /// `-VaultMini 1`: the album's second song is loaded (paused) on any
    /// browse route, so the mini player shows over the page.
    public var miniPlayer = false
    /// `-VaultLandscape 1`: the screen turns to landscape (iPad sidebar, video).
    public var landscape = false
    /// `-VaultCaption 1`: the video player shows a subtitle cue; `-VaultPill skip|next`: a skip pill.
    /// (`-VaultControls 0`: the player's controls stay hidden.)
    public var caption = false
    /// `-VaultLiveStream <url>`: the stream every channel plays on the «live» route
    /// (default: the bundled clip; a fixture HLS with subtitle renditions tests them).
    public var liveStream: URL?
    /// `-VaultProfiles <n>`: «Кто смотрит?» lists n profiles (the picker's wrapping grid).
    public var profiles: Int?
    /// `-VaultSaving <n>`: the saved-items routes show n saves under way.
    public var saving: Int?
    /// `-VaultSeasonSaving 1`: the demo series has saves under way in every state
    /// (a copy being prepared, a download, one queued): the ↓ popover, «Загрузки».
    public var seasonSaving = false
    /// `-VaultNoSaved 1`: nothing is saved on the device (the offline home's empty state).
    public var noSaved = false

    /// Every route the demo can open.
    public static let routes = ["address", "profiles", "password", "home", "home-saving", "movies", "detail-movie", "detail-series", "search", "menu", "player",
                                 "music-home", "album", "artist", "now-playing", "now-playing-book", "audiobook", "queue",
                                 "reader-epub", "reader-settings", "reader-menu", "reader-page",
                                 "books-home", "book-detail", "comic-series", "reader-pdf", "reader-comic",
                                 "downloads", "offline-home", "detail-saving", "video-quality", "album-saved",
                                 "favorites", "add-to-playlist", "search-songs", "album-playing", "components", "together-ui",
                                 "player-tracks", "new-playlist", "tv", "live", "way-source", "way-quality", "settings",
                                 "search-browse", "switch-profile", "tv-guide",
                                 "kid-search", "kid-title", "kid-title-asked", "kid-requests", "kid-menu", "search-cards"]

    static let hidesControls = UserDefaults.standard.string(forKey: "VaultControls") == "0"

    public init(route: String = "address", snapshotPath: String? = nil) {
        self.route = route
        self.snapshotPath = snapshotPath
    }

    /// Reads the launch arguments; nil unless `-VaultDemo 1`.
    public static func from(arguments: [String] = ProcessInfo.processInfo.arguments) -> DemoMode? {
        func value(_ flag: String) -> String? {
            guard let i = arguments.firstIndex(of: flag), i + 1 < arguments.count else { return nil }
            return arguments[i + 1]
        }
        guard value("-VaultDemo") == "1" else { return nil }
        var mode = DemoMode(route: value("-VaultScreen") ?? "address", snapshotPath: value("-VaultSnapshotPath"))
        mode.miniPlayer = value("-VaultMini") == "1"
        mode.landscape = value("-VaultLandscape") == "1"
        mode.caption = value("-VaultCaption") == "1"
        mode.liveStream = value("-VaultLiveStream").flatMap(URL.init(string:))
        mode.profiles = value("-VaultProfiles").flatMap(Int.init)
        mode.saving = value("-VaultSaving").flatMap(Int.init)
        mode.seasonSaving = value("-VaultSeasonSaving") == "1"
        mode.noSaved = value("-VaultNoSaved") == "1"
        return mode
    }

    /// A model wired to the demo data: the demo URL protocol for every
    /// request, a throwaway defaults suite and an in-memory token store.
    @MainActor
    public func makeModel() -> AppModel {
        let suite = "vault.demo"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let session = DemoURLProtocol.session()
        // the progress queue of the demo lives in a throwaway directory
        let support = FileManager.default.temporaryDirectory.appending(path: "vault-screens")
        try? FileManager.default.removeItem(at: support)
        // `-VaultCache 1`: the kept answers, in a folder that outlives the launch (the second launch opens from it)
        let args0 = ProcessInfo.processInfo.arguments
        let cache = args0.contains("-VaultCache")
            ? ResponseCache(directory: FileManager.default.temporaryDirectory.appending(path: "vault-screens-cache")) : nil
        let model = AppModel(defaults: defaults, tokens: MemoryTokenStore(), session: session, plainSession: session,
                             supportDirectory: support, responseCache: cache)
        model.demo = self
        if args0.contains("-VaultPerf") { Self.reportFirstHome(model) }
        // `-VaultAudioMode ask|all|usual`: Settings' «Озвучки» (the ask sheet before a download)
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-VaultAudioMode"), i + 1 < args.count, let m = DownloadAudioMode(rawValue: args[i + 1]) {
            model.downloadAudioMode = m
        }
        model.localMedia = DemoLocalMedia()
        model.makeBookSource = { _ in DemoBookSource() }
        return model
    }

    /// `-VaultPerf 1`: prints how long after the model was made Главная first had content (stdout, for
    /// `simctl launch --console-pty`).
    @MainActor
    static func reportFirstHome(_ model: AppModel) {
        let start = ContinuousClock.now
        Task { @MainActor in
            while model.home == nil { try? await Task.sleep(for: .milliseconds(2)) }
            let d = ContinuousClock.now - start
            let ms = d.components.seconds * 1000 + d.components.attoseconds / 1_000_000_000_000_000
            print("VAULT-PERF first-home-ms=\(ms)")
            fflush(stdout)
        }
    }

    /// Opens the route, then takes the window snapshot when asked to.
    @MainActor
    func apply(to model: AppModel) async {
        let demo = (try? DemoData.decode(DemoData.Info.self, "demo")) ?? DemoData.Info(address: "http://demo.vault", userName: "Vault", avatar: "grad-3")
        switch route {
        case "profiles":
            await model.connect(address: demo.address)
            moreProfiles(model)
        case "switch-profile":
            // «Сменить профиль» over a signed-in session: the picker with ‹
            await signIn(model, demo: demo)
            await model.switchProfile()
            moreProfiles(model)
        case "password":
            await model.connect(address: demo.address)
            model.passwordFor = model.profiles.first { $0.hasPassword }
        case "home", "home-saving", "movies", "detail-movie", "detail-series", "search", "search-browse", "menu":
            // the series page shows its episodes' save states; «home-saving»: a save
            // under way (offline-entries.json), the toolbar's downloads button up (any of
            // these routes with `-VaultSaving <n>`)
            if route == "detail-series" || route == "home-saving" || saving != nil { showSaved(in: model, except: nil) }
            await signIn(model, demo: demo)
            open(route, in: model)
            // "menu": the avatar's native menu opens only to a tap (the UI tests tap it)
        case "kid-search", "kid-title", "kid-title-asked", "kid-requests", "kid-menu":
            // a kid profile that may ask a parent for titles (`-VaultKid 1`, set by the UI test): the pages of the «Попросить» flow
            if route == "kid-search" {
                await signIn(model, demo: demo)
                open(route, in: model)
            } else {
                open(route, in: model)
                await signIn(model, demo: demo)
            }
            if route == "kid-title-asked" {
                _ = await model.requests.ask(KidRequestAsk(kind: "movie", tmdbId: 116149, title: "Paddington"), slot: "movie|tmdb:116149", api: model.api)
            }
        case "music-home", "album", "artist", "audiobook", "books-home", "book-detail", "comic-series", "tv", "tv-guide":
            // the tab and its path are set before MainView appears
            if saving != nil { showSaved(in: model, except: nil) }
            open(route, in: model)
            await signIn(model, demo: demo)
        case "favorites":
            open(route, in: model)
            await signIn(model, demo: demo)
        case "add-to-playlist":
            // the sheet over the album, for its second song
            open("album", in: model)
            await signIn(model, demo: demo)
            try? await Task.sleep(for: .milliseconds(800))
            if let id = DemoData.firstAlbum(), let album = try? DemoData.decode(AlbumDetail.self, "music-albums-\(id)"), album.tracks.count > 1 {
                model.playlistAsk = PlaylistAsk(trackIds: [album.tracks[1].id])
            }
            try? await Task.sleep(for: .milliseconds(600))
        case "search-cards":
            // a pasted address in search, answered with an addon's cards (DemoURLProtocol.searchCards)
            await signIn(model, demo: demo)
            open(route, in: model)
        case "search-songs":
            // a query that finds songs (search-two.json)
            await signIn(model, demo: demo)
            open(route, in: model)
        case "now-playing", "queue", "now-playing-book", "album-playing":
            // the page under the player is set before MainView appears
            open(route == "now-playing-book" ? "audiobook" : "album", in: model)
            await signIn(model, demo: demo)
            // the bundled clip plays as every saved track and audiobook part
            if route == "now-playing-book" {
                if let id = DemoData.firstAudiobook() {
                    model.perform(.playAudio(AudioRequest(.audiobook(bookId: id, fromMs: 5_000))))
                }
            } else if let id = DemoData.firstAlbum(), let album = try? DemoData.decode(AlbumDetail.self, "music-albums-\(id)") {
                model.perform(.playAudio(AudioRequest(.tracks(album.tracks, startIndex: 1))))
            }
            await model.audioTask?.value
            // paused: the screen stays still for the screenshot
            try? await Task.sleep(for: .milliseconds(300))
            model.audio.pause()
            model.queueOpen = route == "queue"
            // «album-playing»: the album page with the mini player
            model.nowPlayingOpen = route != "album-playing"
        case "reader-pdf", "reader-comic":
            open("books-home", in: model)
            await signIn(model, demo: demo)
            let id = route == "reader-pdf" ? DemoData.firstBook(format: "PDF") : DemoData.firstComicVolume()
            // a wide screen shows the spread («Разворот»); a phone one page
            ComicPaging.rememberSpread(true, defaults: model.defaults)
            if let id {
                model.perform(.read(bookId: id))
                for _ in 0..<100 where model.reader?.status != .ready {
                    try? await Task.sleep(for: .milliseconds(100))
                }
                // the pages decode and draw
                try? await Task.sleep(for: .milliseconds(1200))
            }
        case "reader-epub", "reader-settings", "reader-menu", "reader-page":
            // `-VaultReaderTheme quiet`: the book opens in that theme
            let args = ProcessInfo.processInfo.arguments
            if let i = args.firstIndex(of: "-VaultReaderTheme"), i + 1 < args.count, let theme = ReaderPrefs.Theme(stored: args[i + 1]) {
                ReaderPrefs(theme: theme).save(to: model.defaults)
            }
            await signIn(model, demo: demo)
            model.select(.books)
            // the bundled tiny.epub opens as every book (DemoBookSource)
            if let id = DemoData.firstBook(format: "EPUB") {
                model.perform(.read(bookId: id))
                // until foliate shows the first page
                for _ in 0..<100 where model.reader?.status != .ready {
                    try? await Task.sleep(for: .milliseconds(100))
                }
                if route == "reader-settings" {
                    model.reader?.sheet = .settings
                } else if route == "reader-menu" {
                    model.reader?.menuOpen = true
                } else if route == "reader-page" {
                    // reading: only the page
                    model.reader?.hideChrome()
                }
                try? await Task.sleep(for: .milliseconds(800))
            }
        case "downloads", "offline-home", "detail-saving", "video-quality", "album-saved":
            // the saved items of offline-entries.json (the demo has no download engine)
            // the quality sheet opens on a movie that is not saved yet (as in the app)
            showSaved(in: model, except: route == "video-quality" ? DemoData.firstMovie().map { DownloadKey(kind: .movie, id: $0) } : nil)
            switch route {
            case "downloads":
                model.select(.home)
                model.paths[.home] = [.downloads]
                await signIn(model, demo: demo)
            case "album-saved":
                open("album", in: model)
                await signIn(model, demo: demo)
            case "offline-home":
                await signIn(model, demo: demo)
                model.isOffline = true
                model.phase = .offline
            default:
                await signIn(model, demo: demo)
                open("detail-movie", in: model)
                if route == "video-quality" {
                    // the sheet needs its page on screen first
                    try? await Task.sleep(for: .milliseconds(800))
                    if let id = DemoData.firstMovie(), let title = try? DemoData.decode(ItemDetail.self, "items-\(id)").title {
                        model.askQuality(page: id, item: id, title: title)
                    }
                    try? await Task.sleep(for: .milliseconds(600))
                }
            }
        case "way-source", "way-quality":
            // an addon's step-by-step choice over the movie page (the demo has no addons): the
            // sources with their badges, or the quality with the addon's note under the list
            await signIn(model, demo: demo)
            open("detail-movie", in: model)
            try? await Task.sleep(for: .milliseconds(800))
            // the addon's words, in the interface's language (Resources/Demo/demo-way-*.json)
            let step = (try? DemoData.decode(WayStep.self, "demo-\(route)-\(L10n.isEnglish ? "en" : "ru")")) ?? WayStep()
            if let id = DemoData.firstMovie(), let title = try? DemoData.decode(ItemDetail.self, "items-\(id)").title {
                model.wayPicker = WayPickerModel(entry: WayEntry(addon: "demo", way: AddonWay(id: "demo", label: "Demo")),
                                                 subject: WaySubject(target: WayTarget(kind: "movie", tmdbId: 1), title: title, inLibrary: true),
                                                 fetch: { _ in step }, run: { _ in .pick })
            }
        case "settings":
            await signIn(model, demo: demo)
            model.select(.home)
            try? await Task.sleep(for: .milliseconds(600))
            model.settingsOpen = true
        case "player", "player-tracks":
            await signIn(model, demo: demo)
            open("detail-movie", in: model)
            // the bundled 2-second clip plays as a saved copy (AVPlayer cannot use the demo URL protocol)
            if let id = DemoData.firstMovie() {
                model.perform(.playVideo(itemId: id, fileId: nil, fromStart: false))
                await model.videoTask?.value
            }
            // «player-tracks»: the clip with two dubs and subtitles (the track menus)
            if route == "player-tracks", !DemoData.multiAudio { await model.video?.demoTracks() }
            if caption { model.video?.demoCaption() }
            switch UserDefaults.standard.string(forKey: "VaultPill") {
            case "skip": model.video?.demoPill = .skip(.recap, to: 60)
            case "next": model.video?.demoPill = .next(fill: 0.45)
            default: break
            }
        case "live":
            // «ТВ» under the player, then its second channel live: programmes on air now, two voices and two subtitle languages
            open("tv", in: model)
            await signIn(model, demo: demo)
            var mode = self
            if mode.liveStream == nil { mode.liveStream = DemoData.clip }
            model.demo = mode
            let channels = Self.liveChannels()
            if channels.count > 1 { model.watchChannel(channels[1], among: channels) }
            // `-VaultLiveSubs <lang>`: the viewer picks those subtitles (the menu's path), once the stream is up
            if let lang = UserDefaults.standard.string(forKey: "VaultLiveSubs"), let live = model.live {
                for _ in 0..<40 where live.phase != .playing { try? await Task.sleep(for: .milliseconds(250)) }
                if let t = live.subtitleTracks()?.first(where: { $0.lang == lang }) { live.chooseSubtitle(t) }
            }
        case "new-playlist":
            open("music-home", in: model)
            await signIn(model, demo: demo)
            try? await Task.sleep(for: .milliseconds(800))
            model.playlistAsk = PlaylistAsk(trackIds: [], create: true)
        case "components", "together-ui":
            // RootView shows the component catalogue / the together harness
            break
        default:
            model.phase = .address
        }
        #if os(iOS)
        if landscape {
            // once the window is up (a request before it is ignored)
            try? await Task.sleep(for: .milliseconds(500))
            for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
                scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight)) { print("VaultLandscape: \($0)") }
            }
        }
        #endif
        if miniPlayer, model.audio.content == nil, let id = DemoData.firstAlbum(),
           let album = try? DemoData.decode(AlbumDetail.self, "music-albums-\(id)") {
            model.perform(.playAudio(AudioRequest(.tracks(album.tracks, startIndex: 1))))
            await model.audioTask?.value
            try? await Task.sleep(for: .milliseconds(300))
            model.audio.pause()
        }
        #if os(macOS)
        if let path = snapshotPath {
            await WindowSnapshot.capture(to: path, model: model)
        }
        #endif
    }
}

extension DemoMode {
    /// offline-entries.json as this device's saved items.
    @MainActor
    func showSaved(in model: AppModel, except key: DownloadKey?) {
        guard let saved = try? DemoData.decode(DemoData.Offline.self, "offline-entries") else { return }
        if noSaved {
            model.downloadCenter.showDemo([], free: saved.free, others: 0)
            return
        }
        var entries = saved.entries.filter { $0.key != key }
        var queued: [QueuedDownload] = []
        if seasonSaving { (entries, queued) = Self.seasonSaving(entries) }
        // `-VaultSaving <n>`: n saves under way (the toolbar's count), copies of the fixture's one
        if let n = saving, let under = entries.first(where: { $0.state == .downloading }), n > 1 {
            entries += (2...n).map { i in
                var copy = under
                copy.key = DownloadKey(kind: .movie, id: 1_000 + Int64(i))
                return copy
            }
        }
        model.downloadCenter.showDemo(entries, free: saved.free, others: saved.others, queued: queued)
    }

    /// The demo series (item 4, «Fixture Show») with a save in every state: episode 2's
    /// copy being prepared (45 %), a long-titled episode 3 downloading, episode 4 queued.
    /// Episode 1 is the fixture's saved one.
    static func seasonSaving(_ base: [OfflineEntry]) -> ([OfflineEntry], [QueuedDownload]) {
        let show = "Fixture Show"
        let poster = "/api/images/local/4/poster"
        func group(_ n: Int) -> EpisodeGroup { EpisodeGroup(seriesId: 4, seriesTitle: show, season: 1, episode: n) }
        func code(_ n: Int) -> String { show + " · " + L10n.episodeCode(season: 1, episode: n) }
        var entries = base.map { e -> OfflineEntry in
            var e = e
            if e.key == DownloadKey(kind: .episode, id: 6) { e.group = group(1) }
            return e
        }
        let applied = QualityInfo(selected: "480", applied: "480", remote: true)
        // a long episode title in the interface's language (demo-season-saving.json)
        let titles = (try? DemoData.decode([String: String].self, "demo-season-saving")) ?? [:]
        let longTitle = titles[L10n.isEnglish ? "en" : "ru"] ?? L10n.episodeNumber(3)
        var preparing = OfflineEntry(key: DownloadKey(kind: .episode, id: 7), title: L10n.episodeNumber(2), subtitle: code(2), poster: poster,
                                     savedAt: Date(), bytes: 0, state: .preparing, assets: [], error: nil, localProgress: nil,
                                     quality: "480", prepareProgress: 0.45, appliedQuality: applied, group: group(2))
        preparing.savedAt = Date().addingTimeInterval(-60)
        let video = Asset(remotePath: "/api/device-copies/aaaaaaaaaaaaaaaa/file", localBase: "video-1", expectedBytes: 734_003_200)
        let downloading = OfflineEntry(key: DownloadKey(kind: .episode, id: 1_008),
                                       title: longTitle,
                                       subtitle: code(3), poster: poster, savedAt: Date().addingTimeInterval(-120), bytes: 0, state: .downloading,
                                       assets: [AssetState(asset: video, doneBytes: 455_081_984)], error: nil, localProgress: nil,
                                       quality: "480", appliedQuality: applied, group: group(3))
        entries += [preparing, downloading]
        let queued = [QueuedDownload(request: DownloadRequest(key: DownloadKey(kind: .episode, id: 1_009), title: L10n.episodeNumber(4),
                                                              subtitle: code(4), poster: poster, quality: "480", group: group(4)),
                                     origin: .season, addedAt: Date())]
        return (entries, queued)
    }

    /// The demo account «Демо» with the demo token, then launch.
    @MainActor
    func signIn(_ model: AppModel, demo: DemoData.Info) async {
        if let health = try? DemoData.decode(Health.self, "health"), let url = URL(string: demo.address) {
            let me = try? DemoData.decode(Me.self, "me")
            let account = ServerAccount(serverId: health.serverId, addresses: [url], userId: me?.id ?? 1,
                                        userName: demo.userName, avatar: demo.avatar)
            try? model.tokens.save("tok", for: account)
            model.accounts.save(account)
        }
        await model.launch()
    }

    /// `-VaultProfiles <n>`: the captured profiles, then made-up ones up to n
    /// (every other one with a password, one with a long name).
    @MainActor
    func moreProfiles(_ model: AppModel) {
        guard let n = profiles, n > 0 else { return }
        let names = ["Dasha", "Theodore", "Konstantin Konstantinovich", "Guest", "Mom", "Dad"]
        var list = Array(model.profiles.prefix(n))
        var i = 0
        while list.count < n {
            let id = Int64(100 + i)
            list.append(ProfileSummary(id: id, name: names[i % names.count], avatar: "grad-\(i % 8 + 1)", hasPassword: i % 2 == 0))
            i += 1
        }
        model.profiles = list
    }

    /// Selects the tab or pushes the screen of a browse route.
    @MainActor
    func open(_ route: String, in model: AppModel) {
        /// The first card with artwork in a captured list.
        func first(_ name: String) -> Int64? {
            guard let page = try? DemoData.decode(ItemsPage.self, name) else { return nil }
            return (page.items.first { !$0.backdrop.isEmpty } ?? page.items.first)?.id
        }
        switch route {
        case "movies":
            model.select(.video)
        case "detail-movie":
            if let id = DemoData.firstMovie() { model.paths[.home] = [.item(id)] }
        case "detail-series":
            if let id = first("items-series") { model.paths[.home] = [.item(id)] }
        case "search":
            model.search.query = "Fixture"
            model.select(.search)
        case "kid-search":
            model.search.query = "Paddington"
            model.select(.search)
        case "kid-title", "kid-title-asked":
            model.paths[.home] = [.title(kind: "movie", tmdbId: 116149)]
        case "kid-requests":
            model.paths[.home] = [.myRequests]
        case "search-cards":
            model.search.query = "https://example.com/clip"
            model.select(.search)
        case "search-browse":
            // before typing: the categories
            model.search.query = ""
            model.open(.search)
        case "search-songs":
            model.search.query = DemoData.songsQuery
            model.select(.search)
        case "favorites":
            model.select(.music)
            model.paths[.music] = [.favorites]
        case "music-home":
            model.select(.music)
        case "tv", "tv-guide":
            model.select(.tv)
        case "album":
            model.select(.music)
            if let id = DemoData.firstAlbum() { model.paths[.music] = [.album(id)] }
        case "artist":
            model.select(.music)
            if let id = DemoData.firstAlbum(), let album = try? DemoData.decode(AlbumDetail.self, "music-albums-\(id)") {
                model.paths[.music] = [.artist(album.artist.id)]
            }
        case "audiobook":
            model.select(.books)
            if let id = DemoData.firstAudiobook() { model.paths[.books] = [.audiobook(id)] }
        case "books-home":
            model.select(.books)
        case "book-detail":
            model.select(.books)
            if let id = DemoData.firstBook(format: "PDF") { model.paths[.books] = [.book(id)] }
        case "comic-series":
            model.select(.books)
            if let id = DemoData.firstComicSeries() { model.paths[.books] = [.comicSeries(id)] }
        default:
            model.select(.home)
        }
    }
}

/// The captured JSON and images in Resources/Demo.
extension DemoMode {
    /// The captured channels with their programmes moved to now (a
    /// 52-minute programme 14 minutes in, the next after it) and the
    /// voices and subtitles of a dubbed film.
    static func liveChannels(now: Date = Date()) -> [Channel] {
        guard let list = try? DemoData.decode(ChannelList.self, "channels") else { return [] }
        let audio = [ChannelTrack(name: "Russian", label: "Russian \u{2014} Dub", lang: "ru"),
                     ChannelTrack(name: "English", label: "English \u{2014} Original", lang: "en")]
        let subs = [ChannelTrack(name: "Russian", label: "Russian", lang: "ru"),
                    ChannelTrack(name: "English", label: "English", lang: "en")]
        return Channels.sorted(list.channels).enumerated().map { i, c in
            var c = c
            let start = now.addingTimeInterval(-Double(8 + i * 5) * 60)
            let end = start.addingTimeInterval(52 * 60)
            if var p = c.now {
                p.start = start
                p.end = end
                p.audio = p.audio ?? audio
                p.subtitles = p.subtitles ?? subs
                c.now = p
            }
            if var n = c.next {
                n.start = end
                n.end = end.addingTimeInterval(45 * 60)
                c.next = n
            }
            return c
        }
    }
}

nonisolated enum DemoData {
    /// offline-entries.json: what «На этом устройстве» shows in the demo.
    struct Offline: Codable {
        var free: Int64
        var others: Int64
        var entries: [OfflineEntry]
    }

    /// Demo-only settings (demo.json): the address and the account's name.
    struct Info: Codable {
        var address: String
        var userName: String
        var avatar: String
    }

    /// The query of the `search-songs` screen (its answer is search-two.json).
    static let songsQuery = "Two"

    static var directory: URL? {
        Bundle.module.url(forResource: "Demo", withExtension: nil)
    }

    /// The API path without `/api/`, "/" → "-", plus ".json"
    /// (`/api/auth/token` → `auth-token`), the rule capture-fixtures.sh uses.
    static func resourceName(for path: String) -> String {
        var p = path
        if p.hasPrefix("/api/") { p.removeFirst(5) }
        return p.split(separator: "/").joined(separator: "-")
    }

    /// The first movie with artwork in the captured list.
    static func firstMovie() -> Int64? {
        guard let page = try? decode(ItemsPage.self, "items-movie") else { return nil }
        return (page.items.first { !$0.backdrop.isEmpty } ?? page.items.first)?.id
    }

    /// The first album of the captured music home whose page was captured
    /// (`music-albums-<id>.json`).
    static func firstAlbum() -> Int64? {
        guard let home = try? decode(MusicHome.self, "music-home") else { return nil }
        return home.shelves.flatMap(\.cards).first { $0.kind == "album" && (try? decode(AlbumDetail.self, "music-albums-\($0.id)")) != nil }?.id
    }

    /// The captured audiobook (`books-<id>.json`).
    static func firstAudiobook() -> Int64? {
        guard let dir = directory, let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path(percentEncoded: false)) else { return nil }
        return names.sorted().compactMap { name -> Int64? in
            guard name.hasPrefix("books-"), name.hasSuffix(".json") else { return nil }
            let id = Int64(name.dropFirst(6).dropLast(5))
            return id.flatMap { (try? decode(BookDetail.self, "books-\($0)"))?.kind == "audiobook" ? $0 : nil }
        }.first
    }

    /// The captured books, comic series and volumes (`books-<id>.json`), by id.
    static func books() -> [BookDetail] {
        guard let dir = directory, let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path(percentEncoded: false)) else { return [] }
        return names.compactMap { name -> BookDetail? in
            guard name.hasPrefix("books-"), name.hasSuffix(".json"), Int64(name.dropFirst(6).dropLast(5)) != nil else { return nil }
            return try? decode(BookDetail.self, String(name.dropLast(5)))
        }
        .sorted { $0.card.id < $1.card.id }
    }

    /// The captured book whose reading file has this format (EPUB, PDF).
    static func firstBook(format: String) -> Int64? {
        books().first { b in b.kind == "book" && b.files.contains { $0.id == b.readFileId && $0.format == format } }?.card.id
    }

    static func firstComicSeries() -> Int64? {
        books().first { $0.kind == "comic" }?.card.id
    }

    static func firstComicVolume() -> Int64? {
        books().first { $0.kind == "comic_volume" }?.card.id
    }

    /// The bundled book for a reading file: tiny.pdf for the PDF, tiny.epub for the rest.
    static func book(fileId: Int64) -> URL? {
        let pdf = books().contains { $0.files.contains { $0.id == fileId && $0.format == "PDF" } }
        return directory?.appending(path: pdf ? "books/tiny.pdf" : "books/tiny.epub")
    }

    /// The bundled clip for the `player` route.
    /// `-VaultMultiAudio 1`: the saved clip is a device copy with two voice-overs named in its tracks
    /// (`video/demo-multiaudio.mp4`, silent), so the offline player's audio menu shows their real names.
    static var clip: URL? {
        directory?.appending(path: multiAudio ? "video/demo-multiaudio.mp4" : "video/demo.mp4")
    }

    static var multiAudio: Bool {
        let a = ProcessInfo.processInfo.arguments
        return a.firstIndex(of: "-VaultMultiAudio").map { $0 + 1 < a.count && a[$0 + 1] == "1" } ?? false
    }

    static func data(_ name: String) -> Data? {
        guard let dir = directory else { return nil }
        return try? Data(contentsOf: dir.appending(path: "\(name).json"))
    }

    static func decode<T: Decodable>(_ type: T.Type, _ name: String) throws -> T {
        guard let data = data(name) else { throw CocoaError(.fileNoSuchFile) }
        return try APIClient.decoder.decode(T.self, from: data)
    }
}

/// Demo mode: every video, track and audiobook part is "saved on this
/// device" as the bundled clip (AVPlayer cannot use the demo URL protocol).
struct DemoLocalMedia: LocalMedia {
    func localVideo(itemId: Int64) async -> LocalVideo? {
        DemoData.clip.map { LocalVideo(parts: [$0], partDurationsMs: [2000]) }
    }

    func localAudio(trackId: Int64) async -> URL? { DemoData.clip }

    func localAudiobookPart(fileId: Int64) async -> URL? { DemoData.clip }
}

/// Demo mode: the PDF is the bundled tiny.pdf, every other book the bundled
/// tiny.epub; a comic volume's pages are the captured ones.
struct DemoBookSource: BookSource {
    func data(fileId: Int64) async throws -> Data {
        guard let url = DemoData.book(fileId: fileId) else { throw APIError.notFound(nil) }
        return try Data(contentsOf: url)
    }

    func comicPages(fileId: Int64) async throws -> ComicPages {
        try DemoData.decode(ComicPages.self, "comics-\(fileId)-pages")
    }

    func comicPage(fileId: Int64, n: Int) async throws -> Data {
        guard let url = DemoData.directory?.appending(path: "comics/page-\(n).jpg") else { throw APIError.notFound(nil) }
        return try Data(contentsOf: url)
    }
}

/// The demo clip's pretend track names (`player-tracks`).
enum DemoTrackNames {
    static var audio: [String] { [(L10n.languageNames["rus"] ?? "") + " · 5.1", (L10n.languageNames["eng"] ?? "") + " · " + L10n.stereo] }
    static var subtitles: [String] { [L10n.languageNames["rus"] ?? "", L10n.languageNames["eng"] ?? ""] }
}
#endif
