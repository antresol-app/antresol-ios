import Foundation
import Synchronization
import Testing
import VaultCore
@testable import VaultUI

/// The addons' ways end to end on a fake server: discovery, a tap, the step
/// sheet, the player for what comes back, its position going home, and the
/// words of what went wrong. Nothing here names an addon the app knows: the
/// ids are the fake server's own.
@MainActor
@Suite(.serialized, .mediaCenter) struct WayFlowTests {
    private let defaults = UserDefaults(suiteName: UUID().uuidString)!
    private let support = FileManager.default.temporaryDirectory.appending(path: "vault-tests-\(UUID().uuidString)")

    private nonisolated static let info = #"""
    {"v":1,"ways":[
      {"id":"w1","label":"Смотреть здесь","icon":"globe","role":"watch","kinds":["movie","series"],"scope":"any","episodes":true},
      {"id":"w2","label":"Взять","icon":"download","role":"keep","kinds":["movie","series"],"scope":"outside","episodes":false}
     ],"search":{"label":"Найти и смотреть"}}
    """#

    private nonisolated static let playJSON = #"""
    {"play":{"mode":"stream","kind":"mp4","url":"/api/addons/alpha/x/media/s1/v","startSec":30,"durationMs":0,
             "audio":[],"audioIndex":-1,
             "subtitles":[{"index":0,"lang":"ru","label":"Русские","url":"/api/addons/alpha/x/media/s1/subs/0.vtt","external":true,"codec":"webvtt"}],
             "session":"s1","progress":{"path":"x/app/progress","every":10}}}
    """#

    private nonisolated static let coreJSON = #"""
    {"mode":"direct","url":"/api/play/input/in1/direct","audio":[],"audioIndex":-1,"subtitles":[],"startSec":0,"durationMs":5400000}
    """#

    private let subject = WaySubject(target: WayTarget(kind: "movie", tmdbId: 603), title: "Матрица", inLibrary: false)

    /// A signed-in model; `addons` routes the addon list and the info of «alpha».
    private func signedIn(_ server: FakeServer, kid: Bool = false, addons: Bool = true) async throws -> AppModel {
        let m = AppModel(defaults: defaults, tokens: MemoryTokenStore(), session: FakeServer.session(),
                         plainSession: FakeServer.session(), supportDirectory: support)
        if kid { server.routeKidSignIn() }
        await m.connect(address: server.base)
        let profiles = try APIClient.decoder.decode([ProfileSummary].self, from: FakeServer.capture("profiles"))
        if kid {
            let child = try #require(profiles.first { !$0.hasPassword })
            await m.signIn(child, password: nil, deviceName: "iPhone")
        } else {
            let admin = try #require(profiles.first { $0.hasPassword })
            await m.signIn(admin, password: "fixture-admin", deviceName: "iPhone")
        }
        #expect(m.phase == .main)
        if addons {
            server.route("GET /api/addons/web", body: Data(#"[{"id":"alpha","entry":"/e.js"}]"#.utf8))
            server.route("GET /api/addons/alpha/x/app", body: Data(Self.info.utf8))
        }
        server.route("POST /api/auth/media-key", body: Data(#"{"key":"mk-test","expiresAt":"2099-01-01T00:00:00Z"}"#.utf8))
        return m
    }

    private func entry(_ m: AppModel, _ id: String = "w1") throws -> WayEntry {
        try #require(m.ways.catalog.entry(addon: "alpha", way: id))
    }

    // MARK: discovery

    @Test func discoveryGivesTheWaysByScope() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        await m.ensureWays()
        await m.ensureWays()
        #expect(server.requests.filter { $0.path == "/api/addons/web" }.count == 1)
        // «Взять» is for a title the library lacks only
        #expect(m.ways.ways(kind: "movie", inLibrary: false).map(\.id) == ["alpha/w1", "alpha/w2"])
        #expect(m.ways.ways(kind: "movie", inLibrary: true).map(\.id) == ["alpha/w1"])
        #expect(m.ways.searches.map(\.label) == ["Найти и смотреть"])
        let states = WayStateModel()
        let bar = try #require(m.wayBar(for: subject, states: states))
        #expect(bar.watch.map(\.id) == ["alpha/w1"] && bar.keep.map(\.id) == ["alpha/w2"])
        // the episode menu has only what takes an episode
        #expect(m.episodeWays(for: WaySubject(target: WayTarget(kind: "series", tmdbId: 1, season: 1, episode: 2), title: "С", inLibrary: false))
            .map(\.id) == ["alpha/w1"])
        // the title is named by its TMDB id; a title without one shows nothing
        #expect(m.wayBar(for: WaySubject(target: WayTarget(kind: "movie", tmdbId: 0), title: "?", inLibrary: false), states: states) == nil)
    }

    @Test func aServerWithoutAddonsAnswersNothingAndShowsNothing() async throws {
        let server = FakeServer()
        let m = try await signedIn(server, addons: false)
        await m.ensureWays()
        #expect(m.ways.catalog.isEmpty)
        #expect(m.wayBar(for: subject, states: WayStateModel()) == nil)
        // the demo server's case: not a single `x/app` request, and no noise
        #expect(server.requests.filter { $0.path.contains("/x/app") }.isEmpty)
        #expect(m.wayNotice == nil)
    }

    @Test func aKidIsNeverAskedAndGetsNothing() async throws {
        let server = FakeServer()
        let m = try await signedIn(server, kid: true)
        await m.ensureWays()
        #expect(m.ways.catalog.isEmpty && m.wayBar(for: subject, states: WayStateModel()) == nil)
        #expect(!server.requests.contains { $0.path.hasPrefix("/api/addons") })
    }

    @Test func noWaysWhileTheServerIsUnreachable() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        await m.ensureWays()
        #expect(m.wayBar(for: subject, states: WayStateModel()) != nil)
        m.isOffline = true
        #expect(m.wayBar(for: subject, states: WayStateModel()) == nil)
    }

    // MARK: a tap

    @Test func aWayThatDoesItAtOnceShowsItsWords() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        await m.ensureWays()
        server.route("POST /api/addons/alpha/x/app/run", body: Data(#"{"done":"Загрузка началась"}"#.utf8))
        let stamp = m.wayStamp
        m.startWay(try entry(m), subject: subject, choose: false)
        #expect(m.wayBusy == WayRun(way: "alpha/w1", target: subject.target))
        #expect(await eventually { m.wayNotice != nil })
        #expect(m.wayNotice?.text == "Загрузка началась" && m.wayNotice?.isError == false)
        #expect(m.wayStamp == stamp + 1 && m.wayBusy == nil && m.video == nil)
        let run = try #require(server.requests.last { $0.path == "/api/addons/alpha/x/app/run" }.flatMap(\.json))
        #expect(run["way"] as? String == "w1" && run["kind"] as? String == "movie" && run["tmdbId"] as? Int == 603 && run["quick"] as? Bool == true)
        #expect(run["ref"] == nil && run["season"] == nil)
    }

    // «Экономия трафика»: the run carries `maxHeight` 480 (the addon's default pick keeps to it); off, no cap is sent.
    @Test func theDataSaverCapsTheAddonsPickAtFourEighty() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        await m.ensureWays()
        server.route("POST /api/addons/alpha/x/app/run", body: Data(#"{"done":"Готово"}"#.utf8))
        _ = await m.runWay(try entry(m), subject: subject, ref: nil, quick: true)
        let off = try #require(server.requests.last { $0.path == "/api/addons/alpha/x/app/run" }.flatMap(\.json))
        #expect(off["maxHeight"] == nil)
        m.dataSaver = true
        _ = await m.runWay(try entry(m), subject: subject, ref: nil, quick: true)
        let on = try #require(server.requests.last { $0.path == "/api/addons/alpha/x/app/run" }.flatMap(\.json))
        #expect(on["maxHeight"] as? Int == 480 && on["quick"] as? Bool == true)
    }

    @Test func anErrorIsShownAsTheServerWordedIt() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        await m.ensureWays()
        server.error("POST /api/addons/alpha/x/app/run", status: 502, message: "Источник не отвечает")
        m.startWay(try entry(m), subject: subject, choose: false)
        #expect(await eventually { m.wayNotice != nil })
        #expect(m.wayNotice?.text == "Источник не отвечает" && m.wayNotice?.isError == true && m.wayBusy == nil)
    }

    @Test func aWayThatIsGoneAsksTheCatalogAgain() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        await m.ensureWays()
        server.error("POST /api/addons/alpha/x/app/run", status: 404, message: "Способ недоступен")
        server.route("GET /api/addons/alpha/x/app", body: Data(#"{"v":1,"ways":[]}"#.utf8))
        m.startWay(try entry(m), subject: subject, choose: false)
        #expect(await eventually { m.wayNotice != nil })
        #expect(m.wayNotice?.text == "Способ недоступен")
        // the profile's addons are asked for once more, and the way is gone from the buttons
        #expect(await eventually { m.ways.catalog.isEmpty })
        #expect(server.requests.filter { $0.path == "/api/addons/web" }.count == 2)
    }

    @Test func pickOpensTheSheetAndAFinalRowRuns() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        await m.ensureWays()
        let runs = Mutex(0)
        server.respond { seen in
            guard seen.path == "/api/addons/alpha/x/app/run" else { return nil }
            let n = runs.withLock { $0 += 1; return $0 }
            let body = n == 1 ? #"{"pick":true}"# : #"{"done":"Готово"}"#
            return ((200, [:], Data(body.utf8)), 0)
        }
        server.route("POST /api/addons/alpha/x/app/step", body: Data(#"{"title":"Источник","rows":[{"ref":"r1","label":"Первый","final":true}]}"#.utf8))
        m.startWay(try entry(m), subject: subject, choose: false)
        #expect(await eventually { m.wayPicker != nil })
        let picker = try #require(m.wayPicker)
        #expect(m.wayBusy == nil)
        await picker.start()
        #expect(picker.title == "Источник")
        let outcome = await picker.choose(picker.current!.rows[0])
        #expect(outcome == .done("Готово") && m.wayNotice?.text == "Готово")
        let second = try #require(server.requests.last { $0.path == "/api/addons/alpha/x/app/run" }.flatMap(\.json))
        // from the sheet the run is not «quick», and carries the row
        #expect(second["ref"] as? String == "r1" && second["quick"] == nil)
        m.closeWayPicker()
        #expect(m.wayPicker == nil)
    }

    // A player does not open over a sheet that is still closing: the sheet goes, and the
    // player opens once its dismissal is done (`wayPickerDismissed`).
    @Test func aStreamFromTheSheetOpensAfterTheSheetIsGone() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        await m.ensureWays()
        let engine = FakeEngine()
        m.makePlayerEngine = { engine }
        server.route("POST /api/addons/alpha/x/app/step", body: Data(#"{"rows":[{"ref":"r1","label":"Первый","final":true}]}"#.utf8))
        server.route("POST /api/addons/alpha/x/app/run", body: Data(Self.playJSON.utf8))
        server.route("GET /api/addons/alpha/x/media/s1/subs/0.vtt", body: Data())
        server.route("DELETE /api/addons/alpha/x/app/play/s1", status: 204, body: Data())
        m.startWay(try entry(m), subject: subject, choose: true)
        let picker = try #require(m.wayPicker)
        await picker.start()
        let outcome = await picker.choose(picker.current!.rows[0])
        #expect(outcome == .played)
        #expect(m.wayPicker == nil && m.video == nil)
        m.wayPickerDismissed()
        let c = try #require(m.video)
        await m.videoTask?.value
        #expect(c.stream != nil && c.title == "Матрица")
        // a sheet swiped away with nothing pending opens nothing
        m.wayPickerDismissed()
        #expect(m.video === c)
        c.close()
    }

    // Like the web's button, a way that keeps something on the server asks first:
    // «quick» is never used for it, from a button, a menu row or an episode.
    @Test func aKeepWayAlwaysOpensTheChoiceAndNeverRunsQuick() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        await m.ensureWays()
        server.route("POST /api/addons/alpha/x/app/run", body: Data(#"{"done":"Загрузка началась"}"#.utf8))
        server.route("POST /api/addons/alpha/x/app/step", body: Data(#"{"title":"Качество","rows":[{"ref":"q1","label":"1080p","final":false}]}"#.utf8))
        let keep = try entry(m, "w2")
        m.startWay(keep, subject: subject, choose: false)
        #expect(m.wayPicker?.entry == keep && m.wayBusy == nil)
        #expect(!server.requests.contains { $0.path.hasSuffix("/run") })
        // the bar's tap is the same thing
        m.closeWayPicker()
        let bar = try #require(m.wayBar(for: subject, states: WayStateModel()))
        bar.tap(keep)
        #expect(m.wayPicker?.entry == keep)
        let picker = try #require(m.wayPicker)
        await picker.start()
        // the first list is asked for without a ref
        let first = try #require(server.requests.last { $0.path.hasSuffix("/step") }.flatMap(\.json))
        #expect(first["way"] as? String == "w2" && first["ref"] == nil)
        #expect(!server.requests.contains { $0.path.hasSuffix("/run") })
    }

    @Test func chooseByHandOpensTheSheetWithoutRunning() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        await m.ensureWays()
        m.startWay(try entry(m), subject: subject, choose: true)
        #expect(m.wayPicker != nil && m.wayBusy == nil)
        #expect(!server.requests.contains { $0.path.hasSuffix("/run") })
    }

    @Test func cancelAsksTheAddonAndTellsTheRingsToLookAgain() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        await m.ensureWays()
        server.route("POST /api/addons/alpha/x/app/cancel", body: Data(#"{"done":"Отменено"}"#.utf8))
        let stamp = m.wayStamp
        m.cancelWay(try entry(m, "w2"), subject: WaySubject(target: WayTarget(kind: "series", tmdbId: 7, season: 2), title: "С", inLibrary: false))
        #expect(await eventually { m.wayStamp == stamp + 1 })
        let body = try #require(server.requests.last { $0.path.hasSuffix("/cancel") }.flatMap(\.json))
        #expect(body["way"] as? String == "w2" && body["kind"] as? String == "series" && body["tmdbId"] as? Int == 7 && body["season"] as? Int == 2)
        #expect(m.wayNotice?.text == "Отменено")
    }

    // MARK: the warm-up

    private func stepRequests(_ server: FakeServer) -> [[String: Any]] {
        server.requests.filter { $0.method == "POST" && $0.path == "/api/addons/alpha/x/app/step" }.compactMap(\.json)
    }

    // A page of a title the library lacks asks the first list of each way to watch once (the way that
    // keeps something is not warmed), the first list being what the sheet asks for with no ref; the
    // same list is not asked again while the answer is fresh.
    @Test func aTitlePageWarmsTheFirstListOfItsWatchWaysOnce() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        await m.ensureWays()
        server.route("POST /api/addons/alpha/x/app/step", body: Data(#"{"rows":[{"ref":"r1","label":"Первый","final":true}]}"#.utf8))
        await m.warmWays(for: subject, delay: .zero)
        let first = stepRequests(server)
        #expect(first.count == 1 && first[0]["way"] as? String == "w1" && first[0]["ref"] == nil)
        #expect(first[0]["kind"] as? String == "movie" && first[0]["tmdbId"] as? Int == 603)
        await m.warmWays(for: subject, delay: .zero)
        #expect(stepRequests(server).count == 1)
        // another title is its own list
        await m.warmWays(for: WaySubject(target: WayTarget(kind: "movie", tmdbId: 604), title: "Б", inLibrary: false), delay: .zero)
        #expect(stepRequests(server).count == 2)
        // and nothing shows: no sheet, no busy ring, no notice
        #expect(m.wayPicker == nil && m.wayBusy == nil && m.wayNotice == nil)
    }

    @Test func aTitleInTheLibraryIsNotWarmed() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        await m.ensureWays()
        await m.warmWays(for: WaySubject(target: WayTarget(kind: "movie", tmdbId: 603), title: "Матрица", inLibrary: true), delay: .zero)
        #expect(stepRequests(server).isEmpty)
    }

    // Leaving the page cancels the task: a warm-up still waiting its pause asks nothing.
    @Test func leavingThePageBeforeThePauseAsksNothing() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        await m.ensureWays()
        let work = Task { await m.warmWays(for: subject, delay: .seconds(30)) }
        work.cancel()
        await work.value
        #expect(stepRequests(server).isEmpty && m.warmedWays.isEmpty)
    }

    // A list that did not come is not held as warmed: the next visit asks again, quietly.
    @Test func aFailedWarmUpIsAskedAgainAndSaysNothing() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        await m.ensureWays()
        let calls = Mutex(0)
        server.respond { seen in
            guard seen.path == "/api/addons/alpha/x/app/step" else { return nil }
            let n = calls.withLock { $0 += 1; return $0 }
            return ((n == 1 ? 500 : 200, [:], Data(#"{"rows":[]}"#.utf8)), 0)
        }
        await m.warmWays(for: subject, delay: .zero)
        #expect(m.wayNotice == nil && m.warmedWays.isEmpty)
        await m.warmWays(for: subject, delay: .zero)
        #expect(calls.withLock { $0 } == 2 && m.warmedWays.count == 1)
    }

    // MARK: the player

    @Test func aRunThatAnswersAnInputPlaysThroughTheCorePlayer() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        await m.ensureWays()
        let engine = FakeEngine()
        m.makePlayerEngine = { engine }
        server.route("POST /api/addons/alpha/x/app/run", body: Data(#"{"input":"in1"}"#.utf8))
        server.route("GET /api/play/input/in1", body: Data(#"{"id":"in1","addonId":"alpha","name":"Файл","itemId":0,"slow":false,"startSec":120}"#.utf8))
        server.route("POST /api/play/input/in1", body: Data(Self.coreJSON.utf8))
        server.route("PUT /api/play/input/in1/progress", status: 204, body: Data())
        let outcome = await m.runWay(try entry(m), subject: subject, ref: nil, quick: true)
        #expect(outcome == .played)
        let c = try #require(m.video)
        await m.videoTask?.value
        await c.settle()
        #expect(c.title == "Матрица" && c.stream != nil && c.item == nil)
        // the core's direct route, signed with the media key; a library player's own quality menu stays
        #expect(engine.loaded.first?.path() == "/api/play/input/in1/direct" && engine.loaded.first?.query()?.contains("mk=mk-test") == true)
        #expect(c.chrome.qualityLabel != nil)
        engine.becomeReady()
        await c.settle()
        // the profile's place on the input is where it starts, and the length is the server's
        // it opens at the profile's place: no seek once it is ready
        #expect(engine.startedAt == [120] && engine.seeks.isEmpty && c.total == 5400)
        let play = try #require(server.requests.last { $0.method == "POST" && $0.path == "/api/play/input/in1" }.flatMap(\.json))
        #expect(play["startSec"] as? Double == 120 && play["caps"] != nil)
        c.close()
        await c.closeTask?.value
        let saved = try #require(server.requests.last { $0.method == "PUT" && $0.path == "/api/play/input/in1/progress" }.flatMap(\.json))
        #expect(saved["positionMs"] as? Int == 120_000 && saved["durationMs"] as? Int == 5_400_000 && saved["keepalive"] as? Bool == true)
    }

    @Test func aRunThatAnswersAStreamPlaysItDirectAndReportsToTheAddon() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        await m.ensureWays()
        let engine = FakeEngine()
        m.makePlayerEngine = { engine }
        server.route("POST /api/addons/alpha/x/app/run", body: Data(Self.playJSON.utf8))
        server.route("GET /api/addons/alpha/x/media/s1/subs/0.vtt", body: try fixture("sample", ext: "vtt"))
        server.route("PUT /api/addons/alpha/x/app/progress", status: 204, body: Data())
        server.route("DELETE /api/addons/alpha/x/app/play/s1", status: 204, body: Data())
        let outcome = await m.runWay(try entry(m), subject: subject, ref: "r1", quick: false)
        #expect(outcome == .played)
        let c = try #require(m.video)
        await m.videoTask?.value
        await c.settle()
        // the addon's own path, with the media key; no hidden session of the core's
        #expect(engine.loaded.first?.path() == "/api/addons/alpha/x/media/s1/v" && engine.loaded.first?.query()?.contains("mk=mk-test") == true)
        // the stream did not say how long it is: the player reads it, and starts where the addon said
        engine.itemDuration = 3600
        engine.becomeReady()
        await c.settle()
        #expect(c.total == 3600 && engine.startedAt == [30] && engine.seeks.isEmpty && c.chrome.qualityLabel == nil)
        #expect(c.subtitles.map(\.title) == ["Русские"])
        // it seeks within the stream itself: no new run for a seek
        await c.seek(to: 1800)
        #expect(engine.seeks == [1800])
        c.close()
        await c.closeTask?.value
        let saved = try #require(server.requests.last { $0.method == "PUT" && $0.path == "/api/addons/alpha/x/app/progress" }.flatMap(\.json))
        #expect(saved["session"] as? String == "s1" && saved["way"] as? String == "w1" && saved["kind"] as? String == "movie")
        #expect(saved["tmdbId"] as? Int == 603 && saved["positionMs"] as? Int == 1_800_000 && saved["durationMs"] as? Int == 3_600_000)
        #expect(server.requests.contains { $0.method == "DELETE" && $0.path == "/api/addons/alpha/x/app/play/s1" })
        #expect(server.requests.filter { $0.path.hasSuffix("/run") }.count == 1)
    }

    // A stream whose length the player cannot read (an endless playlist, itemDuration indefinite) has no
    // end: a skip or a seek goes where it was asked, not to 0.
    @Test func aStreamWithNoLengthSeeksWhereItWasAsked() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        await m.ensureWays()
        let engine = FakeEngine()
        m.makePlayerEngine = { engine }
        server.route("POST /api/addons/alpha/x/app/run", body: Data(Self.playJSON.utf8))
        server.route("GET /api/addons/alpha/x/media/s1/subs/0.vtt", body: try fixture("sample", ext: "vtt"))
        server.route("PUT /api/addons/alpha/x/app/progress", status: 204, body: Data())
        server.route("DELETE /api/addons/alpha/x/app/play/s1", status: 204, body: Data())
        _ = await m.runWay(try entry(m), subject: subject, ref: "r1", quick: false)
        let c = try #require(m.video)
        await m.videoTask?.value
        await c.settle()
        engine.becomeReady()
        await c.settle()
        #expect(c.total == 0)
        await c.seek(to: 1800)
        #expect(engine.seeks == [1800])
        engine.currentTime = 1800
        await c.seek(to: c.currentAbsolute() + VideoPlayerController.skip)
        #expect(engine.seeks == [1800, 1810])
        c.close()
        await c.closeTask?.value
    }

    // A stream that lists no tracks has the choices its own streams carry (AVMediaSelection), as a saved
    // copy does: «…» offers them, a pick is the player's own, and nothing runs again.
    @Test func aStreamWithoutListedTracksOffersTheTracksItCarries() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        await m.ensureWays()
        let engine = FakeEngine()
        engine.audibleNames = ["Русский", "English"]
        engine.legibleNames = ["Русские"]
        m.makePlayerEngine = { engine }
        let bare = Self.playJSON.replacingOccurrences(
            of: #""subtitles":[{"index":0,"lang":"ru","label":"Русские","url":"/api/addons/alpha/x/media/s1/subs/0.vtt","external":true,"codec":"webvtt"}]"#,
            with: #""subtitles":[]"#)
        server.route("POST /api/addons/alpha/x/app/run", body: Data(bare.utf8))
        server.route("DELETE /api/addons/alpha/x/app/play/s1", status: 204, body: Data())
        _ = await m.runWay(try entry(m), subject: subject, ref: nil, quick: true)
        let c = try #require(m.video)
        await m.videoTask?.value
        await c.settle()
        // before the stream is ready its tracks are not known: only the way's own choice is there
        #expect(c.chrome.tracks.audio.isEmpty && c.chrome.tracks.subtitles.count == 1 && c.chrome.tracks.hasSourceChoice)
        engine.itemDuration = 3600
        engine.becomeReady()
        await c.settle()
        let menu = PlayerMoreMenu(model: c.chrome.tracks, qualityLabel: c.chrome.qualityLabel, actions: .init())
        #expect(menu.hasChoices && c.chrome.qualityLabel == nil)
        #expect(c.chrome.tracks.audio.map(\.title) == ["Русский", "English"])
        #expect(c.chrome.tracks.subtitles.map(\.title) == [L10n.subtitlesOff, "Русские"])
        // subtitles start off, as on a saved copy
        #expect(engine.selections == ["subs off"])
        await c.chooseAudio(1)
        await c.chooseSubtitle(0)
        #expect(engine.selections == ["subs off", "audio English", "subs Русские"])
        #expect(c.chrome.tracks.audio.map(\.checked) == [false, true])
        // the player's own choice: no new run, no new load
        #expect(server.requests.filter { $0.path.hasSuffix("/run") }.count == 1 && engine.loaded.count == 1)
        c.close()
        await c.closeTask?.value
    }

    // AVFoundation offers a «CC» (closed captions) for an HLS master that says nothing of captions, and it
    // shows nothing. An addon lists the subtitle files it has itself, so that «CC» is not offered: with
    // nothing else carried the menu has no subtitles section (owner, a real iPhone: «CC» showed nothing).
    @Test func aStreamWithoutListedTracksDoesNotOfferAnEmptyCC() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        await m.ensureWays()
        let engine = FakeEngine()
        engine.legibleNames = ["CC"]
        engine.legibleClosedCaptions = [0]
        m.makePlayerEngine = { engine }
        let bare = Self.playJSON.replacingOccurrences(
            of: #""subtitles":[{"index":0,"lang":"ru","label":"Русские","url":"/api/addons/alpha/x/media/s1/subs/0.vtt","external":true,"codec":"webvtt"}]"#,
            with: #""subtitles":[]"#)
        server.route("POST /api/addons/alpha/x/app/run", body: Data(bare.utf8))
        server.route("DELETE /api/addons/alpha/x/app/play/s1", status: 204, body: Data())
        _ = await m.runWay(try entry(m), subject: subject, ref: nil, quick: true)
        let c = try #require(m.video)
        await m.videoTask?.value
        await c.settle()
        engine.itemDuration = 3600
        engine.becomeReady()
        await c.settle()
        #expect(c.chrome.tracks.subtitles.map(\.title) == [L10n.subtitlesOff] && !c.chrome.tracks.hasSubtitles)
        #expect(c.localSubtitles.isEmpty)
        // subtitles start off (the «CC» is turned off too, not left to the system's choice)
        #expect(engine.selections == ["subs off"])
        // the way's own choice stays
        #expect(c.chrome.tracks.hasSourceChoice)
        c.close()
        await c.closeTask?.value
    }

    // The captions are left out, the stream's own subtitle renditions are not, and a pick is the option
    // it names in the engine, not the row's place among the options that are offered.
    @Test func aPickAmongCarriedSubtitlesSkipsTheEmptyCC() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        await m.ensureWays()
        let engine = FakeEngine()
        engine.legibleNames = ["CC", "Русские", "English"]
        engine.legibleClosedCaptions = [0]
        m.makePlayerEngine = { engine }
        let bare = Self.playJSON.replacingOccurrences(
            of: #""subtitles":[{"index":0,"lang":"ru","label":"Русские","url":"/api/addons/alpha/x/media/s1/subs/0.vtt","external":true,"codec":"webvtt"}]"#,
            with: #""subtitles":[]"#)
        server.route("POST /api/addons/alpha/x/app/run", body: Data(bare.utf8))
        server.route("DELETE /api/addons/alpha/x/app/play/s1", status: 204, body: Data())
        _ = await m.runWay(try entry(m), subject: subject, ref: nil, quick: true)
        let c = try #require(m.video)
        await m.videoTask?.value
        await c.settle()
        engine.itemDuration = 3600
        engine.becomeReady()
        await c.settle()
        #expect(c.chrome.tracks.subtitles.map(\.title) == [L10n.subtitlesOff, "Русские", "English"])
        await c.chooseSubtitle(1) // «English»: the third option of the engine
        #expect(engine.selectedLegible == 2 && engine.selections == ["subs off", "subs English"])
        #expect(c.chrome.tracks.subtitles.map(\.checked) == [false, false, true])
        await c.chooseSubtitle(-1)
        #expect(engine.selectedLegible == nil && engine.selections.last == "subs off")
        c.close()
        await c.closeTask?.value
    }

    // Nothing listed and nothing carried, but the stream's way has a choice of its own: «…» is there with
    // «Озвучка и источник…» alone (an addon's stream is never without it: it is how its voice-over is chosen).
    @Test func anAddonStreamWithNothingListedStillOffersItsWaysChoice() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        await m.ensureWays()
        let engine = FakeEngine()
        m.makePlayerEngine = { engine }
        let bare = Self.playJSON.replacingOccurrences(
            of: #""subtitles":[{"index":0,"lang":"ru","label":"Русские","url":"/api/addons/alpha/x/media/s1/subs/0.vtt","external":true,"codec":"webvtt"}]"#,
            with: #""subtitles":[]"#)
        server.route("POST /api/addons/alpha/x/app/run", body: Data(bare.utf8))
        server.route("DELETE /api/addons/alpha/x/app/play/s1", status: 204, body: Data())
        _ = await m.runWay(try entry(m), subject: subject, ref: nil, quick: true)
        let c = try #require(m.video)
        await m.videoTask?.value
        engine.itemDuration = 3600
        engine.becomeReady()
        await c.settle()
        let menu = PlayerMoreMenu(model: c.chrome.tracks, qualityLabel: c.chrome.qualityLabel, actions: .init())
        #expect(menu.hasChoices && c.chrome.tracks.hasSourceChoice)
        #expect(c.chrome.tracks.audio.isEmpty && !c.chrome.tracks.hasSubtitles && c.chrome.tracks.qualities.isEmpty && c.chrome.qualityLabel == nil)
        c.close()
        await c.closeTask?.value
    }

    // A stream the core serves has no way's choice to offer, so with nothing listed there is no «…»
    // (a dead button took the tap).
    @Test func aStreamWithNothingToChooseHasNoMoreButton() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        let engine = FakeEngine()
        m.makePlayerEngine = { engine }
        m.playStream(WayStream(title: "Файл", choosesQuality: false, open: { _ in PlayResponse(mode: .direct, url: "/api/play/input/in1/direct") }))
        let c = try #require(m.video)
        await m.videoTask?.value
        engine.itemDuration = 3600
        engine.becomeReady()
        await c.settle()
        #expect(!PlayerMoreMenu(model: c.chrome.tracks, qualityLabel: c.chrome.qualityLabel, actions: .init()).hasChoices)
        c.close()
        await c.closeTask?.value
    }

    // The addon's own lists stay what the menu shows when it gives them (its subtitle files are
    // not the player's media selection).
    @Test func aStreamThatListsItsSubtitlesKeepsItsOwnList() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        await m.ensureWays()
        let engine = FakeEngine()
        engine.legibleNames = ["Embedded"]
        m.makePlayerEngine = { engine }
        server.route("POST /api/addons/alpha/x/app/run", body: Data(Self.playJSON.utf8))
        server.route("GET /api/addons/alpha/x/media/s1/subs/0.vtt", body: Data())
        server.route("DELETE /api/addons/alpha/x/app/play/s1", status: 204, body: Data())
        _ = await m.runWay(try entry(m), subject: subject, ref: nil, quick: true)
        let c = try #require(m.video)
        await m.videoTask?.value
        engine.itemDuration = 3600
        engine.becomeReady()
        await c.settle()
        // the addon's file by its language's name; the stream's own "Embedded" is not offered
        #expect(c.chrome.tracks.subtitles.map(\.title) == [L10n.subtitlesOff, "Русский"])
        #expect(engine.selections.isEmpty)
        c.close()
        await c.closeTask?.value
    }

    // The start position is the engine's to open at; a start that did not take (the clock is still at 0
    // when the stream is ready) is seeked as before, so a resume is never lost.
    @Test func aStartThatDidNotTakeIsSeekedOnceReady() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        await m.ensureWays()
        let engine = FakeEngine()
        engine.startLands = false
        m.makePlayerEngine = { engine }
        server.route("POST /api/addons/alpha/x/app/run", body: Data(Self.playJSON.utf8))
        server.route("GET /api/addons/alpha/x/media/s1/subs/0.vtt", body: Data())
        server.route("DELETE /api/addons/alpha/x/app/play/s1", status: 204, body: Data())
        _ = await m.runWay(try entry(m), subject: subject, ref: nil, quick: true)
        let c = try #require(m.video)
        await m.videoTask?.value
        engine.itemDuration = 3600
        engine.becomeReady()
        await c.settle()
        #expect(engine.startedAt == [30] && engine.seeks == [30])
        c.close()
        await c.closeTask?.value
    }

    // From the beginning nothing is seeked and nothing is told: a plain load.
    @Test func aStreamFromTheBeginningOpensPlain() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        await m.ensureWays()
        let engine = FakeEngine()
        m.makePlayerEngine = { engine }
        let fresh = Self.playJSON.replacingOccurrences(of: #""startSec":30"#, with: #""startSec":0"#)
        server.route("POST /api/addons/alpha/x/app/run", body: Data(fresh.utf8))
        server.route("GET /api/addons/alpha/x/media/s1/subs/0.vtt", body: Data())
        server.route("DELETE /api/addons/alpha/x/app/play/s1", status: 204, body: Data())
        _ = await m.runWay(try entry(m), subject: subject, ref: nil, quick: true)
        let c = try #require(m.video)
        await m.videoTask?.value
        engine.itemDuration = 3600
        engine.becomeReady()
        await c.settle()
        #expect(engine.startedAt.isEmpty && engine.seeks.isEmpty && engine.loaded.count == 1)
        c.close()
        await c.closeTask?.value
    }

    @Test func aStaleLinkRunsTheSameChoiceAgainWithRefresh() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        await m.ensureWays()
        let engine = FakeEngine()
        m.makePlayerEngine = { engine }
        let runs = Mutex(0)
        server.respond { seen in
            guard seen.path == "/api/addons/alpha/x/app/run" else { return nil }
            let n = runs.withLock { $0 += 1; return $0 }
            return ((200, [:], Data(Self.playJSON.replacingOccurrences(of: "s1", with: "s\(n)").utf8)), 0)
        }
        server.route("DELETE /api/addons/alpha/x/app/play/s1", status: 204, body: Data())
        server.route("DELETE /api/addons/alpha/x/app/play/s2", status: 204, body: Data())
        server.route("GET /api/addons/alpha/x/media/s1/subs/0.vtt", body: Data())
        server.route("GET /api/addons/alpha/x/media/s2/subs/0.vtt", body: Data())
        _ = await m.runWay(try entry(m), subject: subject, ref: "r1", quick: false)
        let c = try #require(m.video)
        await m.videoTask?.value
        await c.settle()
        engine.becomeReady()
        await c.settle()
        // the media answers 410 (the player fails): one silent reload, which asks the addon for a new link
        engine.status = .failed
        engine.onChange?(.status)
        await c.settle()
        #expect(runs.withLock { $0 } == 2 && engine.loaded.count == 2)
        let again = try #require(server.requests.filter { $0.path == "/api/addons/alpha/x/app/run" }.last?.json)
        #expect(again["refresh"] as? Bool == true && again["ref"] as? String == "r1" && again["startSec"] as? Double != nil && again["quick"] == nil)
        #expect(engine.loaded.last?.path() == "/api/addons/alpha/x/media/s2/v")
        // the old session was let go
        #expect(server.requests.contains { $0.method == "DELETE" && $0.path == "/api/addons/alpha/x/app/play/s1" })
        c.close()
        await c.closeTask?.value
    }

    @Test func aRunWithoutAProgressRouteSendsNoReports() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        await m.ensureWays()
        let engine = FakeEngine()
        m.makePlayerEngine = { engine }
        let quiet = Self.playJSON.replacingOccurrences(of: #","progress":{"path":"x/app/progress","every":10}"#, with: "")
        server.route("POST /api/addons/alpha/x/app/run", body: Data(quiet.utf8))
        server.route("GET /api/addons/alpha/x/media/s1/subs/0.vtt", body: Data())
        server.route("DELETE /api/addons/alpha/x/app/play/s1", status: 204, body: Data())
        _ = await m.runWay(try entry(m), subject: subject, ref: nil, quick: true)
        let c = try #require(m.video)
        await m.videoTask?.value
        engine.itemDuration = 100
        engine.becomeReady()
        await c.settle()
        c.close()
        await c.closeTask?.value
        #expect(!server.requests.contains { $0.method == "PUT" })
    }

    @Test func anEpisodeIsNamedInThePlayerAndOnTheWire() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        await m.ensureWays()
        let engine = FakeEngine()
        m.makePlayerEngine = { engine }
        server.route("POST /api/addons/alpha/x/app/run", body: Data(Self.playJSON.utf8))
        server.route("GET /api/addons/alpha/x/media/s1/subs/0.vtt", body: Data())
        let episode = WaySubject(target: WayTarget(kind: "series", tmdbId: 1396), title: "Во все тяжкие", inLibrary: false).episode(season: 2, number: 5)
        _ = await m.runWay(try entry(m), subject: episode, ref: nil, quick: true)
        let c = try #require(m.video)
        await m.videoTask?.value
        #expect(c.title == "Во все тяжкие" && c.subtitle == L10n.episodeCode(season: 2, episode: 5))
        let run = try #require(server.requests.last { $0.path.hasSuffix("/run") }.flatMap(\.json))
        #expect(run["season"] as? Int == 2 && run["episode"] as? Int == 5 && run["tmdbId"] as? Int == 1396)
        c.close()
    }

    /// The captured text fixtures (Tests/VaultCoreTests/Fixtures).
    private func fixture(_ name: String, ext: String, file: String = #filePath) throws -> Data {
        let url = URL(fileURLWithPath: file).deletingLastPathComponent()
            .appending(path: "../VaultCoreTests/Fixtures/\(name).\(ext)").standardized
        return try Data(contentsOf: url)
    }
}

// MARK: one run at a time, one spinner

extension WayFlowTests {
    private func episodeSubject(_ n: Int) -> WaySubject {
        WaySubject(target: WayTarget(kind: "series", tmdbId: 1396), title: "Во все тяжкие", inLibrary: false).episode(season: 1, number: n)
    }

    // The tapped episode's capsule spins; the other episodes' and the page's own buttons wait (one run at a
    // time) but do not spin; once the run is over nothing is busy.
    @Test func onlyTheTappedEpisodeShowsTheSpinner() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        await m.ensureWays()
        server.respond { seen in
            guard seen.path == "/api/addons/alpha/x/app/run" else { return nil }
            return ((200, [:], Data(#"{"done":"Готово"}"#.utf8)), 0.4)
        }
        let page = WaySubject(target: WayTarget(kind: "series", tmdbId: 1396), title: "Во все тяжкие", inLibrary: false)
        let way = try entry(m)
        m.startWay(way, subject: episodeSubject(2), choose: false)
        #expect(m.wayBusy == WayRun(way: "alpha/w1", target: episodeSubject(2).target))
        #expect(m.busyWay(for: episodeSubject(2).target) == "alpha/w1")
        #expect(m.busyWay(for: episodeSubject(3).target) == nil)
        #expect(m.busyWay(for: page.target) == nil)
        // the page's main button and menu: waiting, not spinning
        let pageBar = try #require(m.wayBar(for: page, states: WayStateModel()))
        #expect(pageBar.busy == nil && pageBar.locked)
        // another episode's button: waiting, not spinning, and a tap on it starts nothing
        let other = try #require(m.wayBar(for: episodeSubject(3), states: WayStateModel()))
        #expect(other.busy == nil && other.locked)
        m.startWay(way, subject: episodeSubject(3), choose: false)
        #expect(m.wayBusy?.target == episodeSubject(2).target)
        // the tapped one: the way's own spinner
        let tapped = try #require(m.wayBar(for: episodeSubject(2), states: WayStateModel()))
        #expect(tapped.busy == "alpha/w1" && tapped.locked)
        #expect(await eventually(.seconds(5)) { m.wayBusy == nil })
        #expect(m.busyWay(for: episodeSubject(2).target) == nil && m.wayNotice?.text == "Готово")
        #expect(server.requests.filter { $0.path.hasSuffix("/run") }.count == 1)
        // idle: nothing waits
        let idle = try #require(m.wayBar(for: page, states: WayStateModel()))
        #expect(idle.busy == nil && !idle.locked)
    }

    // The page's own run does not make an episode's capsule spin either.
    @Test func aRunOfThePageDoesNotSpinAnEpisode() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        await m.ensureWays()
        server.respond { seen in
            guard seen.path == "/api/addons/alpha/x/app/run" else { return nil }
            return ((200, [:], Data(#"{"done":"Готово"}"#.utf8)), 0.4)
        }
        let page = WaySubject(target: WayTarget(kind: "series", tmdbId: 1396), title: "Во все тяжкие", inLibrary: false)
        m.startWay(try entry(m), subject: page, choose: false)
        let pageBar = try #require(m.wayBar(for: page, states: WayStateModel()))
        #expect(pageBar.busy == "alpha/w1")
        #expect(m.busyWay(for: episodeSubject(1).target) == nil)
        #expect(await eventually(.seconds(5)) { m.wayBusy == nil })
    }
}

// MARK: the main button's default way

extension WayFlowTests {
    private func twoWays(_ server: FakeServer, kid: Bool = false) async throws -> AppModel {
        let m = try await signedIn(server, kid: kid)
        let info = #"""
        {"v":1,"ways":[
          {"id":"w1","label":"Смотреть здесь","icon":"globe","role":"watch","kinds":["movie","series"],"scope":"any","episodes":true,"hint":"Сразу"},
          {"id":"w3","label":"Смотреть сейчас","icon":"play","role":"watch","kinds":["movie","series"],"scope":"outside","episodes":true}
         ]}
        """#
        server.route("GET /api/addons/alpha/x/app", body: Data(info.utf8))
        await m.ensureWays()
        return m
    }

    @Test func aPickBecomesTheTitlesDefaultAndRuns() async throws {
        let server = FakeServer()
        let m = try await twoWays(server)
        m.wayDefaults.reset()
        server.route("POST /api/addons/alpha/x/app/run", body: Data(#"{"done":"Готово"}"#.utf8))
        let bar = try #require(m.wayBar(for: subject, states: WayStateModel()))
        // nothing picked: the first way to watch, and the way's own few words are kept
        #expect(bar.watch.map(\.id) == ["alpha/w1", "alpha/w3"] && bar.current?.id == "alpha/w1")
        #expect(bar.watch[0].way.hint == "Сразу" && bar.watch[1].way.hint == nil)
        bar.pick(bar.watch[1])
        // it runs at once (not through the sheet) and is the default from now on, for this title only
        #expect(await eventually { m.wayBusy == nil })
        let run = try #require(server.requests.last { $0.path.hasSuffix("/run") }.flatMap(\.json))
        #expect(run["way"] as? String == "w3" && run["quick"] as? Bool == true && run["ref"] == nil)
        let again = try #require(m.wayBar(for: subject, states: WayStateModel()))
        #expect(again.remembered == "alpha/w3" && again.current?.id == "alpha/w3")
        let other = WaySubject(target: WayTarget(kind: "movie", tmdbId: 604), title: "Б", inLibrary: false)
        #expect(m.wayBar(for: other, states: WayStateModel())?.current?.id == "alpha/w1")
        // «Озвучка и качество…» of the default opens that way's own sheet
        again.run(try #require(again.current), true)
        #expect(m.wayPicker?.entry.id == "alpha/w3")
        m.closeWayPicker()
        // the default holds across launches
        let reloaded = WayDefaults(defaults: defaults)
        #expect(reloaded.id(kind: "movie", tmdbId: 603) == "alpha/w3" && reloaded.id(kind: "movie", tmdbId: 604) == nil)
        m.wayDefaults.reset()
    }

    // An episode shares its series' default; a pick from its menu also runs for the episode.
    @Test func anEpisodeRunsTheSeriesDefaultAndAPickRunsForTheEpisode() async throws {
        let server = FakeServer()
        let m = try await twoWays(server)
        m.wayDefaults.reset()
        server.route("POST /api/addons/alpha/x/app/run", body: Data(#"{"done":"Готово"}"#.utf8))
        let ep = episodeSubject(4)
        m.pickWay(try #require(m.ways.catalog.entry(addon: "alpha", way: "w3")), subject: ep)
        #expect(await eventually { m.wayBusy == nil })
        let run = try #require(server.requests.last { $0.path.hasSuffix("/run") }.flatMap(\.json))
        #expect(run["way"] as? String == "w3" && run["season"] as? Int == 1 && run["episode"] as? Int == 4)
        #expect(m.wayDefaults.id(kind: "series", tmdbId: 1396) == "alpha/w3")
        m.wayDefaults.reset()
    }

    // While a run is under way a pick changes nothing (one run at a time).
    @Test func aPickWhileARunIsUnderWayChangesNothing() async throws {
        let server = FakeServer()
        let m = try await twoWays(server)
        m.wayDefaults.reset()
        server.respond { seen in
            guard seen.path == "/api/addons/alpha/x/app/run" else { return nil }
            return ((200, [:], Data(#"{"done":"Готово"}"#.utf8)), 0.3)
        }
        m.startWay(try entry(m), subject: subject, choose: false)
        m.pickWay(try #require(m.ways.catalog.entry(addon: "alpha", way: "w3")), subject: subject)
        #expect(m.wayDefaults.id(kind: "movie", tmdbId: 603) == nil)
        #expect(await eventually(.seconds(5)) { m.wayBusy == nil })
        #expect(server.requests.filter { $0.path.hasSuffix("/run") }.count == 1)
    }
}

// MARK: the player's «…» for an addon's stream

extension WayFlowTests {
    /// A play answer with two qualities and the ref that plays it again, session `n`.
    private nonisolated static func playAnswer(_ n: Int, quality: String = "1080p", ref: String? = "p-ref") -> String {
        var body = playJSON.replacingOccurrences(of: "s1", with: "s\(n)")
            .replacingOccurrences(of: #""session":"s\#(n)""#, with: #""session":"s\#(n)","quality":{"options":["1080p","720p"],"current":"\#(quality)"}"#)
        if let ref { body = body.replacingOccurrences(of: #""session":"s\#(n)""#, with: #""session":"s\#(n)","ref":"\#(ref)""#) }
        return body
    }

    private func playing(_ m: AppModel, _ engine: FakeEngine, server: FakeServer, ref: String? = nil, quick: Bool = true,
                         answers: @escaping @Sendable (Int) -> String) async throws -> VideoPlayerController {
        let runs = Mutex(0)
        server.respond { seen in
            guard seen.path == "/api/addons/alpha/x/app/run" else { return nil }
            let n = runs.withLock { $0 += 1; return $0 }
            return ((200, [:], Data(answers(n).utf8)), 0)
        }
        for n in 1...3 {
            server.route("DELETE /api/addons/alpha/x/app/play/s\(n)", status: 204, body: Data())
            server.route("GET /api/addons/alpha/x/media/s\(n)/subs/0.vtt", body: Data())
        }
        m.makePlayerEngine = { engine }
        _ = await m.runWay(try entry(m), subject: subject, ref: ref, quick: quick)
        let c = try #require(m.video)
        await m.videoTask?.value
        engine.itemDuration = 3600
        engine.becomeReady()
        await c.settle()
        return c
    }

    private func runBodies(_ server: FakeServer) -> [[String: Any]] {
        server.requests.filter { $0.method == "POST" && $0.path == "/api/addons/alpha/x/app/run" }.compactMap(\.json)
    }

    // The addon's own qualities are the menu's «Качество» (by its names, the playing one ticked); a pick
    // plays the same stream in that quality from where it is: the way runs again with the ref the answer
    // gave and `quality`, and the old session is let go.
    @Test func aStreamsQualitiesAreChosenInTheMenuAndRestartItHere() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        await m.ensureWays()
        let engine = FakeEngine()
        let c = try await playing(m, engine, server: server) { n in Self.playAnswer(n, quality: n == 1 ? "1080p" : "720p") }
        #expect(c.streamQuality == StreamQuality(options: ["1080p", "720p"], current: "1080p") && c.chrome.qualityLabel == "1080p")
        let rows = c.chrome.tracks.qualities
        #expect(rows.map(\.title) == ["1080p", "720p"] && rows.map(\.checked) == [true, false] && rows.map(\.id) == ["1080p", "720p"])
        let menu = PlayerMoreMenu(model: c.chrome.tracks, qualityLabel: c.chrome.qualityLabel, actions: .init())
        #expect(menu.hasChoices)
        // the addon's list stays: subtitles by their words, the same stream
        #expect(c.chrome.tracks.subtitles.map(\.title) == [L10n.subtitlesOff, "Русский"])
        await c.seek(to: 1800)
        await c.chooseQuality("720p")
        await c.settle()
        let bodies = runBodies(server)
        #expect(bodies.count == 2)
        let again = try #require(bodies.last)
        // the answer's ref (not «quick», not the first call's): this very stream, in the quality asked, from where it was
        #expect(again["ref"] as? String == "p-ref" && again["quality"] as? String == "720p" && again["refresh"] as? Bool == true)
        #expect(again["quick"] == nil && again["startSec"] as? Double == 1800)
        #expect(server.requests.contains { $0.method == "DELETE" && $0.path == "/api/addons/alpha/x/app/play/s1" })
        #expect(engine.loaded.count == 2 && engine.loaded.last?.path() == "/api/addons/alpha/x/media/s2/v")
        #expect(c.streamQuality?.current == "720p" && c.chrome.qualityLabel == "720p" && c.chrome.tracks.qualities.map(\.checked) == [false, true])
        // the same one again, or one the addon did not offer, runs nothing
        await c.chooseQuality("720p")
        await c.chooseQuality("4K")
        #expect(runBodies(server).count == 2)
        // a stale link later runs the quality that plays, not the first one
        engine.becomeReady()
        await c.settle()
        engine.status = .failed
        engine.onChange?(.status)
        await c.settle()
        let third = try #require(runBodies(server).last)
        #expect(runBodies(server).count == 3 && third["quality"] as? String == "720p" && third["refresh"] as? Bool == true)
        c.close()
        await c.closeTask?.value
    }

    // An addon that gave no ref cannot play another quality: its qualities are no choice (and one quality is none).
    @Test func qualitiesWithoutARefOrWithOneAreNoChoice() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        await m.ensureWays()
        let engine = FakeEngine()
        let c = try await playing(m, engine, server: server) { n in Self.playAnswer(n, ref: nil) }
        #expect(c.streamQuality == nil && c.chrome.qualityLabel == nil && c.chrome.tracks.qualities.isEmpty)
        await c.chooseQuality("720p")
        #expect(runBodies(server).count == 1)
        c.close()
        await c.closeTask?.value

        let one = FakeServer()
        let m2 = try await signedIn(one)
        await m2.ensureWays()
        let engine2 = FakeEngine()
        let c2 = try await playing(m2, engine2, server: one) { n in
            Self.playAnswer(n).replacingOccurrences(of: #""options":["1080p","720p"]"#, with: #""options":["1080p"]"#)
        }
        #expect(c2.streamQuality == nil && c2.chrome.tracks.qualities.isEmpty)
        c2.close()
        await c2.closeTask?.value
    }

    // A stale link of a stream that started «quick» (no ref of its own to send) runs again from the answer's ref;
    // without one (an older addon) the call goes as it was.
    @Test func aStaleLinkOfAQuickRunRunsFromTheAnswersRef() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        await m.ensureWays()
        let engine = FakeEngine()
        let c = try await playing(m, engine, server: server) { n in Self.playAnswer(n) }
        engine.status = .failed
        engine.onChange?(.status)
        await c.settle()
        let bodies = runBodies(server)
        #expect(bodies.count == 2 && bodies[0]["ref"] == nil && bodies[0]["quick"] as? Bool == true)
        #expect(bodies[1]["ref"] as? String == "p-ref" && bodies[1]["quick"] == nil && bodies[1]["refresh"] as? Bool == true)
        // the quality that plays is asked for again, not another
        #expect(bodies[1]["quality"] as? String == "1080p")
        c.close()
        await c.closeTask?.value
    }

    // «Озвучка и источник…»: the way's own sheet over the player (not under it), and what it chooses replaces the
    // stream in the same player, from where it was; the old stream's session is let go.
    @Test func theSourceRowOpensTheWaysSheetOverThePlayerAndSwitchesInPlace() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        await m.ensureWays()
        let engine = FakeEngine()
        let c = try await playing(m, engine, server: server) { n in Self.playAnswer(n) }
        server.route("POST /api/addons/alpha/x/app/step", body: Data(#"{"title":"Озвучка","rows":[{"ref":"r2","label":"Дубляж","final":true}]}"#.utf8))
        await c.seek(to: 1800)
        #expect(c.chrome.tracks.hasSourceChoice)
        c.chooseSource()
        // the picker is the player's: over it, never under it
        let picker = try #require(m.wayPicker)
        #expect(m.playerWayPicker === picker && m.pageWayPicker == nil && picker.entry.id == "alpha/w1" && picker.subject == subject)
        await picker.start()
        #expect(picker.title == "Озвучка")
        let outcome = await picker.choose(picker.current!.rows[0])
        #expect(outcome == .played)
        await c.settle()
        // from the sheet's row, from where it was, not «quick»; the same player, a new stream
        let again = try #require(runBodies(server).last)
        #expect(again["ref"] as? String == "r2" && again["quick"] == nil && again["startSec"] as? Double == 1800 && again["refresh"] == nil)
        #expect(m.video === c && !c.isClosed)
        #expect(engine.loaded.count == 2 && engine.loaded.last?.path() == "/api/addons/alpha/x/media/s2/v")
        #expect(engine.startedAt.last == 1800)
        #expect(server.requests.contains { $0.method == "DELETE" && $0.path == "/api/addons/alpha/x/app/play/s1" })
        // the new stream has the choice again, with its own session's reports
        #expect(c.chrome.tracks.hasSourceChoice && c.title == "Матрица")
        m.closeWayPicker()
        #expect(m.wayPicker == nil)
        c.close()
        await c.closeTask?.value
    }

    // The sheet chosen from the player that closes without a pick leaves the stream as it was.
    @Test func closingTheSourceSheetChangesNothing() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        await m.ensureWays()
        let engine = FakeEngine()
        let c = try await playing(m, engine, server: server) { n in Self.playAnswer(n) }
        c.chooseSource()
        #expect(m.wayPicker != nil)
        m.closeWayPicker()
        await c.settle()
        #expect(m.wayPicker == nil && m.video === c && engine.loaded.count == 1 && runBodies(server).count == 1)
        c.close()
        await c.closeTask?.value
    }

    // The ways' sheet of a page is the page's while no player is on screen.
    @Test func aSheetOverAPageIsThePagesNotThePlayers() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        await m.ensureWays()
        m.startWay(try entry(m), subject: subject, choose: true)
        let picker = try #require(m.wayPicker)
        #expect(m.pageWayPicker === picker && m.playerWayPicker == nil)
        m.closeWayPicker()
    }
}
