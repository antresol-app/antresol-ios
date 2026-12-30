import Foundation
import MediaPlayer
import Synchronization
import SwiftUI
import Testing
import VaultCore
@testable import VaultUI

/// «ТВ»: the tab's model and the live player (FakeServer + FakeEngine).
@MainActor
@Suite(.serialized, .mediaCenter) struct LivePlayerTests {
    private let defaults = UserDefaults(suiteName: UUID().uuidString)!

    init() {
        // the profile's languages decide here (the device's system language comes first in the app)
        LiveTrackChoice.deviceLanguages = []
    }
    private let support = FileManager.default.temporaryDirectory.appending(path: "vault-tests-\(UUID().uuidString)")

    private func channels() throws -> [Channel] {
        try APIClient.decoder.decode(ChannelList.self, from: FakeServer.capture("channels")).channels
    }

    /// A signed-in model on a fake server that answers the channel routes.
    private func signedIn(_ server: FakeServer, engine: FakeEngine) async throws -> AppModel {
        let m = AppModel(defaults: defaults, tokens: MemoryTokenStore(), session: FakeServer.session(),
                         plainSession: FakeServer.session(), supportDirectory: support)
        await m.connect(address: server.base)
        let profiles = try APIClient.decoder.decode([ProfileSummary].self, from: FakeServer.capture("profiles"))
        let admin = try #require(profiles.first { $0.hasPassword })
        await m.signIn(admin, password: "fixture-admin", deviceName: "iPhone")
        #expect(m.phase == .main)
        m.makePlayerEngine = { engine }
        server.route("POST /api/auth/media-key", body: Data(#"{"key":"mk-test","expiresAt":"2099-01-01T00:00:00Z"}"#.utf8))
        server.route("GET /api/channels", body: FakeServer.capture("channels"))
        for id in 1...6 {
            server.route("GET /api/channels/\(id)/guide", body: FakeServer.capture("channels-6-guide"))
            server.route("GET /api/channels/live/\(id)/index.m3u8", headers: ["Content-Type": "application/vnd.apple.mpegurl"],
                         body: Data("#EXTM3U\n".utf8))
        }
        return m
    }

    /// Channel 6's guide with its fixture programmes moved round now (they carry voices and subtitles).
    @discardableResult
    private func guideOfSixAroundNow(_ server: FakeServer) throws -> [String: Any] {
        let raw = try #require(try JSONSerialization.jsonObject(with: FakeServer.capture("channels")) as? [String: Any])
        let c6 = try #require((raw["channels"] as? [[String: Any]])?.first { $0["id"] as? Int == 6 })
        let f = ISO8601DateFormatter()
        var now = try #require(c6["now"] as? [String: Any]), next = try #require(c6["next"] as? [String: Any])
        now["start"] = f.string(from: Date().addingTimeInterval(-60))
        now["end"] = f.string(from: Date().addingTimeInterval(600))
        next["start"] = now["end"]
        next["end"] = f.string(from: Date().addingTimeInterval(1200))
        let guide = ["channel": c6, "programs": [now, next]] as [String: Any]
        server.route("GET /api/channels/6/guide", body: try JSONSerialization.data(withJSONObject: guide))
        return guide
    }

    private func until(_ what: () -> Bool) async {
        await eventually { what() }
    }

    private func lives(_ server: FakeServer, _ id: Int64) -> [FakeServer.Seen] {
        server.requests.filter { $0.path == "/api/channels/live/\(id)/index.m3u8" }
    }

    // The channel starts (two 503s), then plays from the keyed URL; the
    // chrome's now / next comes from the guide.
    @Test func watchWaitsForTheStartThenPlays() async throws {
        let server = FakeServer(), engine = FakeEngine()
        let m = try await signedIn(server, engine: engine)
        let starts = Mutex(0)
        server.respond { seen in
            guard seen.path == "/api/channels/live/6/index.m3u8" else { return nil }
            let n = starts.withLock { $0 += 1; return $0 }
            guard n <= 2 else { return nil }
            let body = Data(#"{"error":"Канал запускается — повторите через пару секунд"}"#.utf8)
            return ((503, ["Retry-After": "0"], body), 0)
        }
        let all = try channels()
        let channel = try #require(all.first { $0.id == 6 })
        m.perform(.watchChannel(channel, among: all))
        let live = try #require(m.live)
        #expect(live.phase == .starting)
        await until { !engine.loaded.isEmpty }
        let url = try #require(engine.loaded.first)
        #expect(url.path() == "/api/channels/live/6/index.m3u8")
        #expect(url.query()?.contains("mk=mk-test") == true)
        #expect(lives(server, 6).count == 3)
        // the keyed playlist goes without the token
        #expect(lives(server, 6).allSatisfy { $0.authorization == nil })
        #expect(engine.log.contains("play"))
        engine.becomeReady()
        engine.onChange?(.time)
        #expect(live.phase == .playing)
        await until { !live.programs.isEmpty }
        let first = try #require(live.programs.first)
        let air = live.onAir(at: first.start.addingTimeInterval(1))
        #expect(air.now == first && air.next == live.programs[1])
        // no seeking: ←/→ do nothing
        let loads = engine.loaded.count
        live.step(1)
        live.step(-1)
        #expect(engine.seeks.isEmpty && engine.loaded.count == loads)
        live.close()
        #expect(m.live == nil)
    }

    // «Качество»: the film player's saved choice opens the channel with `q`
    // beside `mk`; «Авто» reads what applies («Авто · 720p» away from home);
    // a pick saves the shared preference and starts the stream again.
    @Test func qualityFollowsTheFilmPreferenceAndRestarts() async throws {
        let server = FakeServer(), engine = FakeEngine()
        defaults.set("480", forKey: VideoPlayerController.qualityPref)
        let m = try await signedIn(server, engine: engine)
        server.route("GET /api/channels/live/quality", body: Data(#"{"selected":"auto","applied":"720","remote":true}"#.utf8))
        let all = try channels()
        let channel = try #require(all.first { $0.id == 6 })
        m.perform(.watchChannel(channel, among: all))
        let live = try #require(m.live)
        await until { !engine.loaded.isEmpty }
        let first = try #require(engine.loaded.first)
        #expect(first.query() == "q=480&mk=mk-test")
        #expect(live.quality == "480" && live.qualityLabel == "480p")
        #expect(live.qualityRows.map(\.id) == ["auto", "original", "1080", "720", "480"])
        #expect(live.qualityRows.first { $0.checked }?.id == "480")

        live.chooseQuality("auto")
        #expect(defaults.string(forKey: VideoPlayerController.qualityPref) == "auto")
        await until { engine.loaded.count == 2 }
        #expect(engine.loaded.last?.query() == "mk=mk-test")
        await until { live.qualityInfo != nil }
        #expect(live.qualityLabel == L10n.qualityAutoApplied("720p"))
        #expect(live.qualityRows.first?.detail == L10n.qualityAway("720p"))
        #expect(server.requests.contains { $0.path == "/api/channels/live/quality" })
        // the same choice again changes nothing
        live.chooseQuality("auto")
        try? await Task.sleep(for: .milliseconds(50))
        #expect(engine.loaded.count == 2)
        live.close()
    }

    // «Экономия трафика»: our channel opens with `q=480` whatever the saved pick is, «Авто» and the taller
    // rows are not offered, and the quality asked about is 480.
    @Test func dataSaverOpensAChannelAtFourEighty() async throws {
        let server = FakeServer(), engine = FakeEngine()
        defaults.set("original", forKey: VideoPlayerController.qualityPref)
        let m = try await signedIn(server, engine: engine)
        m.dataSaver = true
        server.route("GET /api/channels/live/quality", body: Data(#"{"selected":"480","applied":"480","remote":true}"#.utf8))
        let all = try channels()
        let channel = try #require(all.first { $0.id == 6 })
        m.perform(.watchChannel(channel, among: all))
        let live = try #require(m.live)
        await until { !engine.loaded.isEmpty }
        #expect(engine.loaded.first?.query() == "q=480&mk=mk-test")
        #expect(live.quality == "original" && live.qualityLabel == "480p")
        #expect(live.qualityRows.first { $0.checked }?.id == "480")
        #expect(live.qualityRows.filter { !$0.disabled }.map(\.id) == ["480"])
        await until { server.requests.contains { $0.path == "/api/channels/live/quality" } }
        #expect(server.requests.first { $0.path == "/api/channels/live/quality" }?.value("q") == "480")
        live.close()
    }

    // The guide is asked again when the programme on air ends (at most every 5
    // minutes), the channel list every 5 minutes: not every 30 seconds.
    @Test func guideWaitFollowsTheProgrammeOnAir() throws {
        let now = Date()
        func program(_ start: TimeInterval, _ end: TimeInterval) -> ChannelProgram {
            ChannelProgram(itemId: 1, title: "P", start: now.addingTimeInterval(start), end: now.addingTimeInterval(end))
        }
        let thirty = Duration.seconds(30)
        // on air until in 90 s: the guide is asked then (a second later)
        #expect(LivePlayerController.guideWait([program(-60, 90), program(90, 900)], now: now, fallback: thirty) == .seconds(91))
        // a long programme: not later than 5 minutes
        #expect(LivePlayerController.guideWait([program(-60, 7200)], now: now, fallback: thirty) == .seconds(300))
        // about to change: not tighter than 5 seconds
        #expect(LivePlayerController.guideWait([program(-60, 1)], now: now, fallback: thirty) == .seconds(5))
        // nothing on air (an old or empty guide): the fallback
        #expect(LivePlayerController.guideWait([program(-600, -60)], now: now, fallback: thirty) == thirty)
        #expect(LivePlayerController.guideWait([], now: now, fallback: thirty) == thirty)
    }

    @Test func zapAsksTheNewGuideNotTheListAgain() async throws {
        let server = FakeServer(), engine = FakeEngine()
        let m = try await signedIn(server, engine: engine)
        let all = try channels()
        let first = try #require(all.min { $0.number < $1.number })
        let last = try #require(all.max { $0.number < $1.number })
        m.perform(.watchChannel(last, among: all))
        let live = try #require(m.live)
        m.liveAppeared()
        let lists = { server.requests.filter { $0.path == "/api/channels" }.count }
        let guides = { server.requests.filter { $0.path == "/api/channels/\(first.id)/guide" }.count }
        await until { lists() == 1 && engine.loaded.count == 1 }
        #expect(lists() == 1)
        live.zap(1)
        await until { guides() >= 1 }
        #expect(guides() >= 1)
        // the list was read when the player opened, and is not read again for a zap
        #expect(lists() == 1)
        live.close()
    }

    // Channel up / down: the neighbouring number, wrapping; each switch
    // asks for the new channel's stream. ↑/↓ on the Mac do the same.
    @Test func zapWrapsByNumber() async throws {
        let server = FakeServer(), engine = FakeEngine()
        let m = try await signedIn(server, engine: engine)
        let all = try channels()
        let last = try #require(all.max { $0.number < $1.number })
        let first = try #require(all.min { $0.number < $1.number })
        m.perform(.watchChannel(last, among: all))
        let live = try #require(m.live)
        m.liveAppeared()
        await until { engine.loaded.count == 1 }
        live.zap(1)
        #expect(live.channel.id == first.id)
        await until { engine.loaded.count == 2 }
        #expect(engine.loaded.last?.path() == "/api/channels/live/\(first.id)/index.m3u8")
        live.zap(-1)
        #expect(live.channel.id == last.id)

        func binding(_ key: KeyEquivalent) -> MacCommandBinding? {
            MacCommands.bindings(model: m).first { $0.key.character == key.character && $0.modifiers.isEmpty }
        }
        #expect(binding(.upArrow)?.enabled == true && binding(.downArrow)?.enabled == true)
        binding(.upArrow)?.action()
        #expect(live.channel.id == first.id)
        binding(.downArrow)?.action()
        #expect(live.channel.id == last.id)
        let sorted = Channels.sorted(all)
        binding(.downArrow)?.action()
        #expect(live.channel.id == sorted[sorted.count - 2].id)
        live.close()
        #expect(binding(.upArrow)?.enabled == false)
    }

    // A refusal shows the server's words; «Повторить» asks again.
    @Test func failureShowsTheServersWordsAndRetries() async throws {
        let server = FakeServer(), engine = FakeEngine()
        let m = try await signedIn(server, engine: engine)
        server.error("GET /api/channels/live/2/index.m3u8", status: 503, message: "Сейчас идёт слишком много каналов — попробуйте позже",
                     headers: ["Retry-After": "30"])
        let all = try channels()
        m.perform(.watchChannel(try #require(all.first { $0.id == 2 }), among: all))
        let live = try #require(m.live)
        await until { live.phase != .starting }
        #expect(live.phase == .failed("Сейчас идёт слишком много каналов — попробуйте позже"))
        #expect(engine.loaded.isEmpty)
        // nothing to pause while it fails
        live.togglePlay()
        #expect(live.wantsPlay)
        server.route("GET /api/channels/live/2/index.m3u8", body: Data("#EXTM3U\n".utf8))
        live.retry()
        #expect(live.phase == .starting)
        await until { !engine.loaded.isEmpty }
        #expect(engine.loaded.count == 1)
        // AVPlayer gives up mid-stream: the server is asked why
        server.error("GET /api/channels/live/2/index.m3u8", status: 403, message: "Время на сегодня закончилось")
        engine.status = .failed
        engine.onChange?(.status)
        await until { live.phase == .failed("Время на сегодня закончилось") }
        #expect(live.phase == .failed("Время на сегодня закончилось"))
        live.close()
    }

    // A video replaces the channel; the channel replaces nothing it should keep.
    @Test func aVideoClosesTheChannel() async throws {
        let server = FakeServer(), engine = FakeEngine()
        let m = try await signedIn(server, engine: engine)
        let all = try channels()
        m.perform(.watchChannel(all[0], among: all))
        let live = try #require(m.live)
        m.liveAppeared()
        #expect(m.commandTarget === live)
        m.perform(.watchChannel(all[1], among: all))
        #expect(live.isClosed)
        #expect(m.live !== live && m.live?.channel.id == all[1].id)
        m.perform(.playVideo(itemId: 7, fileId: nil, fromStart: true))
        #expect(m.live == nil)
        #expect(m.commandTarget == nil)
        m.video?.close()
    }

    // The tab: the server's list, «Избранное · Все каналы · <темы>», the last
    // channel from the server, and the empty list.
    @Test func tvModelFilters() async throws {
        let server = FakeServer(), engine = FakeEngine()
        let m = try await signedIn(server, engine: engine)
        let api = try #require(m.api)
        let tv = TVModel()
        await tv.load(api: api)
        #expect(tv.shown.map(\.number) == [1, 10, 11, 40, 50, 100])
        #expect(tv.categories.map(\.name) == ["Кино и сериалы", "Кино по жанрам", "Кино по десятилетиям", "Детям", "Сериалы нон-стоп"])
        #expect(tv.filters.prefix(2) == [.favorites, .all] && tv.filters.count == 7)
        #expect(tv.title(.category("group:Детям")) == "Детям")
        #expect(tv.lastChannel == 3)
        tv.filter = .favorites
        #expect(tv.shown.map(\.id) == [2, 5])
        tv.filter = .category("group:Кино по жанрам")
        #expect(tv.shown.map(\.number) == [10, 11])
        // a category that went away: back to all
        tv.filter = .category("group:Нет такого")
        await tv.load(api: api)
        #expect(tv.filter == .all)
        // a failed refresh keeps what is shown
        server.error("GET /api/channels", status: 500, message: "boom")
        await tv.load(api: api, quiet: true)
        #expect(tv.error == nil && tv.shown.count == 6)
        await tv.load(api: api)
        #expect(tv.error == "boom")
        server.route("GET /api/channels", body: Data(#"{"channels":[],"lastChannel":null,"canManage":true,"canCreate":true}"#.utf8))
        await tv.load(api: api)
        #expect(tv.channels == [] && tv.error == nil)
    }

    // The tab asks again when the first programme on air ends, not every 30 s.
    @Test func tvTabRefreshFollowsTheProgrammeOnAir() async throws {
        let server = FakeServer(), engine = FakeEngine()
        let m = try await signedIn(server, engine: engine)
        let api = try #require(m.api)
        let tv = TVModel()
        // no list yet: the fixed interval
        #expect(tv.refreshDelay() == TVModel.refresh)
        // the fixture's programmes are long over: nothing on air
        await tv.load(api: api)
        #expect(tv.refreshDelay() == TVModel.refresh)
        // channel 6 is on air for another 90 s
        var raw = try #require(try JSONSerialization.jsonObject(with: FakeServer.capture("channels")) as? [String: Any])
        var list = try #require(raw["channels"] as? [[String: Any]])
        let i = try #require(list.firstIndex { $0["id"] as? Int == 6 })
        var now = try #require(list[i]["now"] as? [String: Any])
        let f = ISO8601DateFormatter()
        now["start"] = f.string(from: Date().addingTimeInterval(-600))
        now["end"] = f.string(from: Date().addingTimeInterval(90))
        list[i]["now"] = now
        raw["channels"] = list
        server.route("GET /api/channels", body: try JSONSerialization.data(withJSONObject: raw))
        await tv.load(api: api)
        let wait = tv.refreshDelay()
        #expect(wait >= .seconds(85) && wait <= .seconds(95))
        // a long list always has a programme ending within seconds: never faster than a minute
        now["end"] = f.string(from: Date().addingTimeInterval(4))
        list[i]["now"] = now
        raw["channels"] = list
        server.route("GET /api/channels", body: try JSONSerialization.data(withJSONObject: raw))
        await tv.load(api: api)
        #expect(tv.refreshDelay() == .seconds(60))
    }

    // The guide's poll mostly brings the same window: nothing observes a change then.
    @Test func guidePollWithTheSameWindowChangesNothing() async throws {
        let server = FakeServer(), engine = FakeEngine()
        let m = try await signedIn(server, engine: engine)
        let api = try #require(m.api)
        server.route("GET /api/channels/epg", body: FakeServer.capture("channels-epg"))
        let guide = GuideModel()
        await guide.load(api: api)
        let first = try #require(guide.window)
        let changed = Mutex(false)
        withObservationTracking { _ = guide.window; _ = guide.medianMinutes; _ = guide.error } onChange: { changed.withLock { $0 = true } }
        await guide.load(api: api, quiet: true)
        #expect(guide.window == first)
        #expect(!changed.withLock { $0 })
    }

    // A star: the list changes at once, the server is told; a refusal puts it back.
    @Test func favouritesAreTheProfilesOnTheServer() async throws {
        let server = FakeServer(), engine = FakeEngine()
        let m = try await signedIn(server, engine: engine)
        let api = try #require(m.api)
        server.route("PUT /api/channels/4/favorite", status: 204, body: Data())
        server.route("DELETE /api/channels/2/favorite", status: 204, body: Data())
        let tv = TVModel()
        await tv.load(api: api)
        await tv.setFavorite(4, true, api: api)
        await tv.setFavorite(2, false, api: api)
        tv.filter = .favorites
        #expect(tv.shown.map(\.id) == [4, 5])
        #expect(server.requests.contains { $0.method == "PUT" && $0.path == "/api/channels/4/favorite" })
        #expect(server.requests.contains { $0.method == "DELETE" && $0.path == "/api/channels/2/favorite" })
        server.error("PUT /api/channels/1/favorite", status: 500, message: "boom")
        await tv.setFavorite(1, true, api: api)
        #expect(!tv.isFavorite(1) && tv.favoriteError == "boom")
    }

    // Favourites first (the server's order is kept as sent); a star moves the
    // channel the way the server will order it, a refused one moves it back.
    @Test func favouritesFirstKeepsTheServerOrder() async throws {
        let server = FakeServer(), engine = FakeEngine()
        let m = try await signedIn(server, engine: engine)
        let api = try #require(m.api)
        server.route("GET /api/channels", body: Data(#"""
        {"channels":[{"id":3,"number":30,"name":"C","favorite":true},{"id":1,"number":10,"name":"A"},{"id":2,"number":20,"name":"B"}],"favoritesFirst":true}
        """#.utf8))
        server.route("PUT /api/channels/2/favorite", status: 204, body: Data())
        let tv = TVModel()
        await tv.load(api: api)
        #expect(tv.favoritesFirst && tv.shown.map(\.id) == [3, 1, 2])
        await tv.setFavorite(2, true, api: api)
        #expect(tv.shown.map(\.id) == [2, 3, 1])
        server.error("DELETE /api/channels/3/favorite", status: 500, message: "boom")
        await tv.setFavorite(3, false, api: api)
        #expect(tv.shown.map(\.id) == [2, 3, 1] && tv.favoriteError == "boom")
        // favourites not first: nothing moves on a star
        server.route("GET /api/channels", body: Data(#"""
        {"channels":[{"id":1,"number":10,"name":"A"},{"id":2,"number":20,"name":"B","favorite":true},{"id":3,"number":30,"name":"C"}],"favoritesFirst":false}
        """#.utf8))
        server.route("PUT /api/channels/3/favorite", status: 204, body: Data())
        await tv.load(api: api)
        await tv.setFavorite(3, true, api: api)
        #expect(!tv.favoritesFirst && tv.shown.map(\.id) == [1, 2, 3])
    }

    /// «ТВ» is a tab on every device (the iPhone too: «Поиск» stands apart).
    @Test func tvIsATabOnAPhone() {
        let m = AppModel(defaults: defaults, tokens: MemoryTokenStore())
        m.setCompactWidth(true)
        m.select(.tv)
        #expect(m.tab == .tv)
        m.setCompactWidth(false)
        #expect(m.tab == .tv)
    }

    @Test func liveChromeLines() throws {
        let channel = try #require(try channels().first)
        let start = Date(timeIntervalSince1970: 1_000_000)
        let p = ChannelProgram(itemId: 1, title: "A", start: start, end: start.addingTimeInterval(1800))
        let n = ChannelProgram(itemId: 2, title: "B", subtitle: "S1 E2", start: p.end, end: p.end.addingTimeInterval(600))
        let state = LiveChromeState(channel: channel, program: p, next: n, now: start, canZap: true)
        let clock = ChannelLines.clock(p.end)
        #expect(state.timeRange == ChannelLines.clock(start) + "–" + clock)
        #expect(state.nextLine == "Далее " + clock + " · B · S1 E2")
        #expect(L10n.tvUntil(clock) == "до " + clock)
        #expect(L10n.channelLabel(number: 10, name: "Комедии") == "10 · Комедии")
    }

    // A zap holds the old picture: the old player pauses on its last frame,
    // a second one starts the new channel under it and takes the screen at
    // its first frame; only then the old one lets go. No unload in between.
    @Test func zapHoldsTheLastFrame() async throws {
        let server = FakeServer(), first = FakeEngine()
        let m = try await signedIn(server, engine: first)
        var made: [FakeEngine] = []
        var count = 0
        m.makePlayerEngine = {
            count += 1
            if count == 1 { return first }
            let e = FakeEngine()
            made.append(e)
            return e
        }
        let all = try channels()
        let sorted = Channels.sorted(all)
        m.perform(.watchChannel(sorted[0], among: all))
        let live = try #require(m.live)
        await until { !first.loaded.isEmpty }
        first.becomeReady()
        first.onChange?(.time)
        #expect(live.phase == .playing)
        #expect(m.lastTunedChannel == sorted[0].id)

        let unloads = first.log.filter { $0 == "unload" }.count
        live.zap(1)
        #expect(live.channel.id == sorted[1].id)
        #expect(m.lastTunedChannel == sorted[1].id)
        let next = try #require(made.first)
        #expect(live.incoming === next && live.engine === first && live.isHolding)
        // the old picture stays: paused, never unloaded
        #expect(first.log.last == "pause" && first.log.filter { $0 == "unload" }.count == unloads)
        #expect(live.phase == .starting)
        await until { !next.loaded.isEmpty }
        #expect(next.loaded.last?.path() == "/api/channels/live/\(sorted[1].id)/index.m3u8")
        // buffering: still the old frame
        next.status = .readyToPlay
        next.isBuffering = true
        next.onChange?(.time)
        #expect(live.engine === first)
        // the first frame (a scripted engine has no layer: playing counts)
        next.isBuffering = false
        next.onChange?(.time)
        #expect(live.engine === next && live.incoming == nil)
        #expect(first.log.last == "unload")
        #expect(live.phase == .playing)

        // a zap while the next one still starts replaces the one starting
        live.zap(1)
        let third = try #require(made.last)
        live.zap(1)
        let fourth = try #require(made.last)
        #expect(third !== fourth && third.log.last == "unload")
        #expect(live.engine === next && live.incoming === fourth)
        // the view's layer says the first frame came
        await until { !fourth.loaded.isEmpty }
        live.firstFrame(of: third)
        #expect(live.engine === next)
        live.firstFrame(of: fourth)
        #expect(live.engine === fourth && next.log.last == "unload")
        live.close()
        #expect(fourth.log.last == "unload")
    }

    // A refusal while the old picture holds: the held one goes, the server's words show.
    @Test func zapFailureDropsTheHeldPicture() async throws {
        let server = FakeServer(), first = FakeEngine()
        let m = try await signedIn(server, engine: first)
        var count = 0
        let second = FakeEngine()
        m.makePlayerEngine = {
            count += 1
            return count == 1 ? first : second
        }
        let all = try channels()
        let sorted = Channels.sorted(all)
        server.error("GET /api/channels/live/\(sorted[1].id)/index.m3u8", status: 503,
                     message: "Сейчас идёт слишком много каналов — попробуйте позже", headers: ["Retry-After": "30"])
        m.perform(.watchChannel(sorted[0], among: all))
        let live = try #require(m.live)
        await until { !first.loaded.isEmpty }
        first.becomeReady()
        first.onChange?(.time)
        live.zap(1)
        #expect(live.isHolding)
        await until { live.phase != .starting }
        #expect(live.phase == .failed("Сейчас идёт слишком много каналов — попробуйте позже"))
        #expect(!live.isHolding && second.log.last == "unload" && first.log.last == "unload")
        live.close()
    }

    // Opened from «Избранное», the player zaps within it (by number,
    // wrapping) and its strip is that list; a pick switches, the channel on
    // screen does nothing; every tune-in is the profile's last channel.
    @Test func zapAndStripKeepToTheListOpenedFrom() async throws {
        let server = FakeServer(), engine = FakeEngine()
        let m = try await signedIn(server, engine: engine)
        server.route("PUT /api/channels/last", status: 204, body: Data())
        let all = try channels()
        let favs = Channels.filtered(all, .favorites)
        #expect(favs.map(\.id) == [2, 5])
        m.perform(.watchChannel(favs[0], among: favs, filter: .favorites))
        let live = try #require(m.live)
        #expect(live.stripChannels.map(\.id) == [2, 5])
        await until { engine.loaded.count == 1 }
        live.zap(1)
        #expect(live.channel.id == 5)
        live.zap(1)
        #expect(live.channel.id == 2)
        live.zap(-1)
        #expect(live.channel.id == 5)
        live.choose(favs[1])
        #expect(live.channel.id == 5)
        live.choose(favs[0])
        #expect(live.channel.id == 2)
        #expect(m.lastTunedChannel == 2)
        // the guide's refresh reads every channel: the player keeps to «Избранное»
        await until { server.requests.filter { $0.path == "/api/channels" }.count >= 1 }
        try? await Task.sleep(for: .milliseconds(100))
        #expect(live.stripChannels.map(\.id) == [2, 5])
        // tune-in, three zaps, a pick: each one is the last channel
        func lasts() -> [Int] {
            server.requests.filter { $0.method == "PUT" && $0.path == "/api/channels/last" }.compactMap { $0.json?["channelId"] as? Int }
        }
        await until { lasts().count >= 5 }
        #expect(Set(lasts()) == [2, 5] && lasts().count == 5)
        live.close()
    }

    // «Аудио и субтитры»: the profile's language picks the voice per
    // programme, the viewer's pick (by name) sticks, nothing is written.
    @Test func liveTracksFollowThePrefsThenThePick() async throws {
        let server = FakeServer(), engine = FakeEngine()
        let m = try await signedIn(server, engine: engine)
        server.route("GET /api/me/playback-prefs",
                     body: Data(#"{"audioLangs":["en","ru"],"subMode":"foreign","subLangs":["ru"]}"#.utf8))
        engine.audibleNames = ["Русский", "Русский 2", "English", "Оригинал"]
        engine.legibleNames = ["Русские", "English"]
        let all = try channels()
        let six = try #require(all.first { $0.id == 6 })
        // the channel list's programme on air (the guide fixture has no tracks)
        let raw = try #require(try JSONSerialization.jsonObject(with: FakeServer.capture("channels")) as? [String: Any])
        let c6 = try #require((raw["channels"] as? [[String: Any]])?.first { $0["id"] as? Int == 6 })
        let guide = ["channel": c6, "programs": [c6["now"], c6["next"]].compactMap { $0 }] as [String: Any]
        server.route("GET /api/channels/6/guide", body: try JSONSerialization.data(withJSONObject: guide))
        m.perform(.watchChannel(six, among: all))
        let live = try #require(m.live)
        await until { !engine.loaded.isEmpty }
        await until { live.prefs.audioLangs == ["en", "ru"] }
        let during = six.now!.start.addingTimeInterval(1)
        #expect(live.selectedAudio(at: during)?.slot == "en")
        #expect(live.selectedSubtitle(at: during) == nil)
        live.chooseAudio(try #require(six.now?.audio?.first { $0.slot == "ru2" }))
        #expect(live.selectedAudio(at: during)?.slot == "ru2")
        // a voice outside the profile's languages? no: ru is one of them, no subtitles
        #expect(live.selectedSubtitle(at: during) == nil)
        live.chooseSubtitle(try #require(six.now?.subtitles?.first { $0.slot == "en" }))
        #expect(live.selectedSubtitle(at: during)?.name == "English")
        // the next programme has no «Русский 2»: its default plays; no subtitles there
        let later = six.next!.start.addingTimeInterval(1)
        #expect(live.selectedAudio(at: later)?.slot == "ru")
        #expect(live.selectedSubtitle(at: later) == nil)
        live.chooseSubtitle(nil)
        #expect(live.selectedSubtitle(at: during) == nil)
        live.close()
        #expect(!server.requests.contains { $0.path.contains("playback-prefs") && $0.method != "GET" })
    }

    // «Телегид»: the rows keep the server's order and the median programme
    // length is taken when the window arrives, not on every layout.
    @Test func guideWindowIsArrangedOnce() {
        func at(_ m: Double) -> Date { Date(timeIntervalSince1970: m * 60) }
        func row(_ id: Int64, _ number: Int, _ lengths: [Double]) -> ChannelEPG {
            var c = ChannelEPG(id: id, number: number, name: "C\(id)")
            var t = 0.0
            c.programs = lengths.enumerated().map { i, m in
                defer { t += m }
                return ChannelProgram(itemId: Int64(i), title: "P", start: at(t), end: at(t + m))
            }
            return c
        }
        let w = ChannelEPGWindow(from: at(0), to: at(360), channels: [row(3, 7, [90]), row(2, 1, [20, 20]), row(1, 7, [45, 0])])
        let arranged = GuideModel.arranged(w)
        // the server's order as it came (favourites first is the server's)
        #expect(arranged.window.channels.map(\.id) == [3, 2, 1])
        // 20, 20, 45, 90 (the empty one does not count): the upper median
        #expect(arranged.medianMinutes == 45)
        #expect(GuideModel.arranged(ChannelEPGWindow(from: at(0), to: at(360), channels: [])).medianMinutes == nil)
    }

    // «Телегид» builds the rows on screen and a screenful around them, never the whole list.
    /// The rows are worked out once for a window, a filter and a channel list, not on every pass of the grid.
    @Test func theGuidesRowsAreKept() async throws {
        let server = FakeServer(), engine = FakeEngine()
        let m = try await signedIn(server, engine: engine)
        server.route("GET /api/channels/epg", body: Data(#"""
        {"from":"2026-12-21T10:00:00Z","to":"2026-12-21T16:00:00Z","channels":[
          {"id":1,"number":1,"name":"One","favorite":false,"programs":[]},
          {"id":2,"number":2,"name":"Two","favorite":true,"programs":[]}]}
        """#.utf8))
        let guide = GuideModel()
        await guide.load(api: try #require(m.api))
        #expect(guide.rows(filter: .all, exclusive: [], channels: []).map(\.id) == [1, 2])
        for _ in 0..<50 { _ = guide.rows(filter: .all, exclusive: [], channels: []) }
        #expect(guide.rowBuilds == 1)
        #expect(guide.rows(filter: .favorites, exclusive: [], channels: []).map(\.id) == [2])
        #expect(guide.rowBuilds == 2)
        guide.setFavorite(1, true)
        #expect(guide.rows(filter: .favorites, exclusive: [], channels: []).map(\.id) == [1, 2])
        #expect(guide.rowBuilds == 3)
    }

    @Test func guideBuildsTheRowsAroundTheScreen() {
        // 64-pt rows, a 640-pt grid: 10 rows and the one cut at the bottom
        #expect(GuideRows.seen(offset: 0, height: 640, row: 64) == GuideRows.Seen(first: 0, fit: 11))
        #expect(GuideRows.seen(offset: 6400, height: 640, row: 64) == GuideRows.Seen(first: 100, fit: 11))
        // pulled down past the top, or before the scroll has a size
        #expect(GuideRows.seen(offset: -80, height: 640, row: 64).first == 0)
        #expect(GuideRows.seen(offset: 0, height: 0, row: 64).fit == GuideRows.assumedFit)
        // at the top: the screen and one more below
        #expect(GuideRows.built(first: 0, fit: 11, count: 300) == 0..<22)
        // in the middle: one above, the screen, one below
        #expect(GuideRows.built(first: 100, fit: 11, count: 300) == 89..<122)
        // at the end and past it (a filter shortened the list under the scroll)
        #expect(GuideRows.built(first: 295, fit: 11, count: 300) == 284..<300)
        #expect(GuideRows.built(first: 500, fit: 11, count: 300) == 288..<300)
        // a short list is whole; an empty one has nothing
        #expect(GuideRows.built(first: 0, fit: 11, count: 8) == 0..<8)
        #expect(GuideRows.built(first: 0, fit: 11, count: 0) == 0..<0)
    }

    // «Телегид»: ticks, blocks and the now line on one time → x mapping:
    // a block that starts on a tick starts where the tick is drawn, a
    // moment between two ticks lies between them in proportion.
    @Test func guideScaleIsOneMapping() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = try #require(TimeZone(identifier: "Asia/Kolkata")) // +5:30: half hours are not UTC's
        let from = try #require(cal.date(from: DateComponents(year: 2026, month: 11, day: 11, hour: 22, minute: 47, second: 20)))
        let scale = GuideScale(from: from, to: from.addingTimeInterval(6 * 3600), minute: 57, calendar: cal)
        #expect(scale.x(from) == 0)
        #expect(abs(scale.width - 6 * 60 * 57) < 0.001)
        let ticks = scale.ticks(every: 300)
        let first = try #require(ticks.first)
        // the first tick: 22:50 local, 2 min 40 s after the window's start
        #expect(cal.component(.hour, from: first) == 22 && cal.component(.minute, from: first) == 50 && cal.component(.second, from: first) == 0)
        #expect(abs(scale.x(first) - 160.0 / 60 * 57) < 0.001)
        #expect(zip(ticks, ticks.dropFirst()).allSatisfy { abs(scale.x($1) - scale.x($0) - 5 * 57) < 0.001 })
        // a programme 23:50–23:57 starts exactly on the 23:50 tick
        let p = ChannelProgram(itemId: 1, title: "Морской бриз", start: first.addingTimeInterval(3600), end: first.addingTimeInterval(3600 + 420))
        let tick2350 = try #require(ticks.first { cal.component(.hour, from: $0) == 23 && cal.component(.minute, from: $0) == 50 })
        #expect(scale.x(p.start) == scale.x(tick2350))
        // now at 23:53:30 sits 7/10 of the way from the 23:50 tick to 23:55
        let now = tick2350.addingTimeInterval(210)
        #expect(abs((scale.x(now) - scale.x(tick2350)) / (5 * 57) - 0.7) < 0.0001)
        #expect(GuideScale(from: from, to: from, minute: 57).ticks(every: 300).isEmpty)
        // a start with seconds (schedules start whenever the server did):
        // 23:50:38.9 is 38.9 s right of the 23:50 tick, and reads «23:51»
        let odd = tick2350.addingTimeInterval(38.9)
        #expect(abs(scale.x(odd) - scale.x(tick2350) - 38.9 / 60 * 57) < 0.001)
        #expect(ChannelLines.roundedToMinute(odd) == tick2350.addingTimeInterval(60))
        #expect(ChannelLines.roundedToMinute(tick2350.addingTimeInterval(29.9)) == tick2350)
        // half hours on the local clock (+5:30): 23:00 and 23:30, not UTC's :00/:30
        let halves = scale.ticks(every: 1800)
        #expect(halves.prefix(2).map { cal.component(.minute, from: $0) } == [0, 30])
    }

    // A programme begun before the visible part keeps its title at the
    // visible edge, and leaves room for it at the block's end.
    @Test func guideLabelsStickToTheVisibleEdge() {
        #expect(GuideScale.stickyInset(blockX: 0, width: 600, visibleX: 250) == 250)
        #expect(GuideScale.stickyInset(blockX: 300, width: 200, visibleX: 250) == 0)
        #expect(GuideScale.stickyInset(blockX: 0, width: 300, visibleX: 280) == 300 - GuideScale.stickyMinimum)
        #expect(GuideScale.stickyInset(blockX: 0, width: 40, visibleX: 100) == 0)
        // a ruler time just left of the visible edge is hidden, not cut («:50»)
        #expect(!GuideScale.showsTick(at: 240, visibleX: 250))
        #expect(GuideScale.showsTick(at: 250, visibleX: 250))
        #expect(GuideScale.showsTick(at: 400, visibleX: 250))
    }

    // The interface language: the profile's, remembered for the next
    // launch; "" (nothing known) follows the device.
    @Test func interfaceLanguageResolves() {
        #expect(L10n.resolveLanguage(override: "ru", isApp: true, preferred: ["en-US"]) == "ru")
        #expect(L10n.resolveLanguage(override: nil, isApp: true, preferred: ["en-US"]) == "en")
        #expect(L10n.resolveLanguage(override: nil, isApp: true, preferred: ["de", "ru-RU"]) == "ru")
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        defaults.set("ru", forKey: L10n.storedLanguageKey)
        #expect(L10n.stored(defaults) == "ru")
        defaults.set("xx", forKey: L10n.storedLanguageKey)
        #expect(L10n.stored(defaults) == nil)
    }

    // AVFoundation names HLS options by their language («Английский» for
    // NAME="English»): the NAME when the asset has it, else the master's
    // renditions aligned with the options (LiveRenditions), else the language.
    @Test func renditionOfATrack() {
        let en = ChannelTrack(name: "English", label: "English", lang: "en")
        let lost = ChannelTrack(name: "LostFilm", label: "Русский — LostFilm", lang: "ru")
        let master = ["Дубляж", "LostFilm", "Кураж-Бамбей", "Оригинал (English)", "English"].enumerated().map { i, n in
            HLSRendition(kind: .audio, name: n, language: i < 3 ? "ru" : "en", uri: "audio-\(i).m3u8")
        }
        let named = master.map { MediaOption(name: $0.name, lang: $0.language) }
        #expect(LivePlayerController.option(for: en, in: named, renditions: master) == 4)
        let localized = master.map { MediaOption(name: $0.language == "ru" ? "Русский" : "Английский", lang: $0.language) }
        #expect(LivePlayerController.option(for: en, in: localized, renditions: master) == 4)
        #expect(LivePlayerController.option(for: lost, in: localized, renditions: master) == 1)
        #expect(LivePlayerController.renditionName(ofOption: 2, in: localized, renditions: master) == "Кураж-Бамбей")
        // no master: by language
        #expect(LivePlayerController.option(for: en, in: [MediaOption(name: "Eng", lang: "en-US")], renditions: []) == 0)
        #expect(LivePlayerController.option(for: en, in: [], renditions: master) == nil)
    }

    // Round 5: eight voices and five subtitles with arbitrary names; the
    // asset renames its options by language (as AVFoundation does) and
    // the player still selects the right one through the master it read.
    @Test func eightVoicesSelectTheRightRendition() async throws {
        let server = FakeServer(), engine = FakeEngine()
        let m = try await signedIn(server, engine: engine)
        server.route("GET /api/me/playback-prefs", body: Data(#"{"audioLangs":["ru"],"subMode":"off"}"#.utf8))
        let voices: [(String, String)] = [("Дубляж", "ru"), ("LostFilm", "ru"), ("Кураж-Бамбей", "ru"), ("LostFilm (очищено)", "ru"),
                                          ("Оригинал (English)", "en"), ("Français", "fr"), ("Deutsch", "de"), ("Español", "es")]
        let subs: [(String, String)] = [("Русские", "ru"), ("Русские 2", "ru"), ("English", "en"), ("Français", "fr"), ("Deutsch", "de")]
        var master = "#EXTM3U\n"
        for (i, v) in voices.enumerated() {
            master += "#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID=\"aud\",NAME=\"\(v.0)\",LANGUAGE=\"\(v.1)\",DEFAULT=\(i == 0 ? "YES" : "NO"),URI=\"audio-\(i).m3u8?mk=x\"\n"
        }
        for (i, t) in subs.enumerated() {
            master += "#EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID=\"sub\",NAME=\"\(t.0)\",LANGUAGE=\"\(t.1)\",URI=\"subs-\(i).m3u8?mk=x\"\n"
        }
        master += "#EXT-X-STREAM-INF:BANDWIDTH=1,AUDIO=\"aud\",SUBTITLES=\"sub\"\nvideo.m3u8\n"
        server.route("GET /api/channels/live/6/index.m3u8", headers: ["Content-Type": "application/vnd.apple.mpegurl"], body: Data(master.utf8))
        // the guide's programme carries the eight voices and five subtitles
        var guide = try guideOfSixAroundNow(server)
        var programs = try #require(guide["programs"] as? [[String: Any]])
        programs[0]["audio"] = voices.map { ["name": $0.0, "label": $0.0, "lang": $0.1] }
        programs[0]["subtitles"] = subs.map { ["name": $0.0, "label": $0.0, "lang": $0.1] }
        programs[1]["audio"] = [["name": "Многоголосый", "label": "Многоголосый", "lang": "ru"], ["name": "Оригинал (English)", "label": "Оригинал (English)", "lang": "en"]]
        guide["programs"] = programs
        server.route("GET /api/channels/6/guide", body: try JSONSerialization.data(withJSONObject: guide))
        // AVFoundation's display names: by language, not NAME
        let byLang = ["ru": "Русский", "en": "Английский", "fr": "Французский", "de": "Немецкий", "es": "Испанский"]
        engine.audibleNames = voices.map { byLang[$0.1]! }
        engine.audibleLangs = voices.map(\.1)
        engine.legibleNames = subs.map { byLang[$0.1]! }
        engine.legibleLangs = subs.map(\.1)
        let all = try channels()
        let six = try #require(all.first { $0.id == 6 })
        m.perform(.watchChannel(six, among: all))
        let live = try #require(m.live)
        await until { !engine.loaded.isEmpty }
        engine.becomeReady()
        engine.rate = 1
        await until { live.programs.count == 2 && live.prefs.subMode == "off" }
        engine.onChange?(.time)
        #expect(live.audioTracks()?.count == 8 && live.subtitleTracks()?.count == 5)
        #expect(live.selectedAudio()?.name == "Дубляж")
        let lost = try #require(live.audioTracks()?.first { $0.name == "LostFilm (очищено)" })
        engine.selections = []
        live.chooseAudio(lost)
        await until { engine.selections.contains { $0.hasPrefix("audio") } }
        // option 3 (the fourth «Русский») is «LostFilm (очищено)»
        #expect(engine.selections.first == "audio Русский")
        await until { engine.selectedIndex == 3 }
        #expect(engine.selectedIndex == 3)
        engine.selections = []
        live.chooseSubtitle(try #require(live.subtitleTracks()?.first { $0.name == "Русские 2" }))
        await until { engine.selectedLegible == 1 }
        #expect(engine.selectedLegible == 1)
        engine.selections = []
        live.chooseAudio(try #require(live.audioTracks()?.first { $0.name == "Deutsch" }))
        await until { engine.selectedIndex == 6 }
        #expect(engine.selectedIndex == 6)
        // the next programme has no Deutsch: by language none, then the profile's Russian
        let later = Date().addingTimeInterval(700)
        #expect(live.selectedAudio(at: later)?.name == "Многоголосый")
        live.close()
    }

    // The picker: a voice as its title, the language under it; past
    // eight entries «Аудио» and «Субтитры» become submenus.
    @Test func trackMenuLines() {
        let lost = ChannelTrack(name: "LostFilm", label: "Русский — LostFilm", lang: "ru")
        #expect(LiveTracksMenu.lines(lost) == ("LostFilm", "Русский"))
        #expect(LiveTracksMenu.lines(ChannelTrack(name: "Оригинал (Français)", label: "Оригинал (Français)", lang: "fr")) == ("Оригинал (Français)", nil))
        #expect(LiveTracksMenu.lines(ChannelTrack(name: "x", label: "A — B — C", lang: "")) == ("B — C", "A"))
        let few = LiveTracks(audio: [lost, lost], subtitles: [lost])
        #expect(!few.nested)
        let many = LiveTracks(audio: Array(repeating: lost, count: 8), subtitles: Array(repeating: lost, count: 5))
        #expect(many.nested)
    }

    // TV is TV: a whole session — tune in, play, zap, the strip, a star,
    // voices and subtitles, pause, close — touches no progress, no
    // «Продолжить просмотр», no watched flag, no resume, no series track
    // memory, no scrobble, no playback session, no history. The only
    // writes are the star and the last channel.
    @Test func liveSessionWritesNothingButTheStarAndTheLastChannel() async throws {
        let server = FakeServer(), first = FakeEngine()
        let m = try await signedIn(server, engine: first)
        var count = 0
        let second = FakeEngine()
        m.makePlayerEngine = {
            count += 1
            return count == 1 ? first : second
        }
        server.route("PUT /api/channels/last", status: 204, body: Data())
        server.route("PUT /api/channels/6/favorite", status: 204, body: Data())
        server.route("DELETE /api/channels/6/favorite", status: 204, body: Data())
        server.route("GET /api/me/playback-prefs", body: Data(#"{"audioLangs":["ru"],"subMode":"always","subLangs":["ru"]}"#.utf8))
        first.audibleNames = ["Русский", "Русский 2", "English"]
        first.legibleNames = ["Русские", "English"]
        try guideOfSixAroundNow(server)
        let before = server.requests.count
        let progressBefore = m.progressVersion
        let all = try channels()
        let six = try #require(all.first { $0.id == 6 })
        m.perform(.watchChannel(six, among: all))
        let live = try #require(m.live)
        m.liveAppeared()
        await until { !first.loaded.isEmpty }
        first.becomeReady()
        first.rate = 1
        first.onChange?(.time)
        #expect(live.phase == .playing)
        await until { live.prefs.subMode == "always" && !live.programs.isEmpty }
        first.onChange?(.time)
        // the profile's defaults select the renditions by their NAME
        await until { first.selections.contains("subs Русские") }
        #expect(first.selections.contains("audio Русский") && first.selections.contains("subs Русские"))
        live.toggleFavorite()
        live.toggleFavorite()
        if let ru2 = six.now?.audio?.first(where: { $0.slot == "ru2" }) { live.chooseAudio(ru2) }
        live.chooseSubtitle(nil)
        await until { first.selections.last == "subs off" }
        #expect(first.selections.contains("audio Русский 2") && first.selections.last == "subs off")
        live.togglePlay()
        live.togglePlay()
        first.currentTime = 600
        first.onChange?(.time)
        first.onChange?(.ended)
        live.zap(1)
        await until { !second.loaded.isEmpty }
        second.becomeReady()
        second.rate = 1
        second.onChange?(.time)
        live.choose(all[0])
        try? await Task.sleep(for: .milliseconds(300))
        live.close()
        try? await Task.sleep(for: .milliseconds(200))

        let seen = server.requests.dropFirst(before).map { "\($0.method) \($0.path)" }
        // nothing of the media's own memory
        let forbidden = ["/api/progress", "/track-prefs", "/api/play/", "/api/hls", "scrobble", "/history", "/watched",
                         "/api/me/continue", "/resume", "/api/items/"]
        for s in seen {
            #expect(!forbidden.contains { s.contains($0) }, "the live player asked \(s)")
        }
        // every write is a star or the last channel
        let writes = seen.filter { !$0.hasPrefix("GET ") }
        let allowed = ["PUT /api/channels/last", "PUT /api/channels/6/favorite", "DELETE /api/channels/6/favorite",
                       "POST /api/auth/media-key"]
        #expect(writes.allSatisfy { allowed.contains($0) }, "writes: \(writes)")
        #expect(writes.contains("PUT /api/channels/last") && writes.contains("PUT /api/channels/6/favorite"))
        // the reads are the channel routes and the profile's defaults
        let reads = seen.filter { $0.hasPrefix("GET ") }
        // the programme's poster for the lock screen, too
        #expect(reads.allSatisfy { $0.hasPrefix("GET /api/channels") || $0 == "GET /api/me/playback-prefs" || $0.hasPrefix("GET /api/images/") },
                "reads: \(reads)")
        // the app's progress state did not move either
        #expect(m.progressVersion == progressBefore)
        #expect(m.video == nil)
    }

    // Now Playing: the programme and the channel, live (no duration, no
    // elapsed time); next / previous track switch the channel.
    @Test func nowPlayingIsLive() async throws {
        let server = FakeServer(), engine = FakeEngine()
        let m = try await signedIn(server, engine: engine)
        let all = try channels()
        let sorted = Channels.sorted(all)
        m.perform(.watchChannel(sorted[0], among: all))
        let live = try #require(m.live)
        await until { !engine.loaded.isEmpty }
        engine.becomeReady()
        engine.onChange?(.time)
        let label = L10n.channelLabel(number: sorted[0].number, name: sorted[0].name)
        let info = try #require(live.nowPlaying.last)
        #expect(info.channel == label && info.playing)
        let d = info.dictionary
        #expect(d[MPNowPlayingInfoPropertyIsLiveStream] as? Bool == true)
        #expect(d[MPMediaItemPropertyPlaybackDuration] == nil && d[MPNowPlayingInfoPropertyElapsedPlaybackTime] == nil)
        #expect(d[MPMediaItemPropertyArtist] as? String == label)
        let center = MPRemoteCommandCenter.shared()
        #expect(center.nextTrackCommand.isEnabled && !center.changePlaybackPositionCommand.isEnabled)
        #expect(!center.skipForwardCommand.isEnabled)
        live.togglePlay()
        #expect(live.nowPlaying.last?.playing == false)
        live.zap(1)
        #expect(live.nowPlaying.last?.channel == L10n.channelLabel(number: sorted[1].number, name: sorted[1].name))
        live.close()
        #expect(live.nowPlaying.last == nil && !live.nowPlaying.isAttached)
    }

    // A channel without a logo: its tile's gradient from the name, the web's
    // and Android's formula (trimmed, lower-cased code points, h·31 + cp, h % 7 + 1).
    @Test func channelTileTone() {
        #expect(Tokens.Gradients.channelTone("abc") == 7)
        #expect(Tokens.Gradients.channelTone("  ABC ") == 7)
        #expect(Tokens.Gradients.channelTone("") == 1)
        #expect((1...7).contains(Tokens.Gradients.channelTone("Documentaries")))
    }

    // The controls and the side guide: the controls follow the film
    // player's rules (a tap hides them while playing, shows them otherwise,
    // the timer hides them unless held); «Каналы» opens the guide, which
    // holds them and outlives the timer; a pick or a tap folds it.
    @Test func overlayLevels() {
        var o = LiveOverlay()
        #expect(o.showsBanner(held: false) && !o.showsGuide())
        o.tapped(playing: true, held: false)
        #expect(!o.showsBanner(held: false) && !o.showsGuide())
        #expect(o.showsBanner(held: true))
        o.tapped(playing: true, held: false)
        #expect(o.showsBanner(held: false))
        // paused: a tap keeps them up (VideoChromeVisibility)
        o.tapped(playing: false, held: true)
        #expect(o.visible)
        o.guideToggled()
        #expect(o.showsGuide())
        o.timedOut()
        #expect(o.showsGuide() && o.showsBanner(held: false))
        o.zapped()
        #expect(!o.showsGuide() && o.showsBanner(held: false))
        o.timedOut()
        #expect(!o.showsBanner(held: false))
        o.show()
        #expect(o.showsBanner(held: false))
        o.guideToggled()
        o.tapped(playing: true, held: false)
        #expect(!o.showsGuide() && !o.showsBanner(held: false))
    }

    // The live player keeps the film player's timings (one mechanism).
    @Test func liveTimingsAreTheFilmPlayers() {
        #expect(LivePlayerView.hideAfter == VideoPlayerView.hideAfter)
    }
}
