import AVFoundation
import AVKit
import Foundation
import MediaPlayer
import Synchronization
import Observation
import Testing
import VaultCore
@testable import VaultUI

/// A scripted player: tests set the time, the seekable range and the status.
@MainActor
final class FakeEngine: PlayerEngine {
    var currentTime: Double = 0
    var itemDuration: Double = .nan
    var status: PlayerEngineStatus = .unknown
    var seekableTimeRanges: [ClosedRange<Double>] = []
    var rate: Float = 0
    var isBuffering = false
    var isExternalPlaybackActive = false
    var avPlayer: AVPlayer? { nil }
    var onChange: (@MainActor (PlayerEngineEvent) -> Void)?

    /// "load", "seek <s>", "play", "pause", "unload" in call order.
    var log: [String] = []
    var loaded: [URL] = []
    var seeks: [Double] = []
    /// The headers of each load (empty for `load(_:)`), in step with `loaded`.
    var loadedHeaders: [[String: String]] = []
    func load(_ url: URL, headers: [String: String]) {
        load(url)
        loadedHeaders[loadedHeaders.count - 1] = headers
    }

    func load(_ url: URL) {
        loadedHeaders.append([:])
        loaded.append(url)
        log.append("load")
        status = .unknown
    }

    /// The start positions of the loads that were given one, in order.
    var startedAt: [Double] = []
    /// What a real engine does: the item opens at the position, so the clock reads it.
    /// `startLands` false scripts a start that did not take (the clock stays at 0).
    var startLands = true
    func load(_ url: URL, startAt seconds: Double) {
        load(url)
        startedAt.append(seconds)
        if startLands { currentTime = seconds }
    }

    func play() {
        rate = 1
        log.append("play")
    }

    func pause() {
        rate = 0
        log.append("pause")
    }

    /// Whether each seek asked for the exact frame.
    var exactSeeks: [Bool] = []
    /// Runs inside a seek before it lands (the clock still reads the old place).
    var duringSeek: (@MainActor () -> Void)?

    func seek(to seconds: Double, exact: Bool) async {
        duringSeek?()
        exactSeeks.append(exact)
        seeks.append(seconds)
        log.append("seek \(Int(seconds.rounded()))")
        currentTime = seconds
    }

    func unload() { log.append("unload") }
    /// The renditions a live master would offer (display names); empty by default.
    var legibleNames: [String] = []
    var audibleNames: [String] = []
    /// Their language tags (an AVFoundation option's `extendedLanguageTag`); none by default.
    var audibleLangs: [String] = []
    var legibleLangs: [String] = []
    /// Which of the legible options are CEA-608/708 captions (AVFoundation's «CC»), by index.
    var legibleClosedCaptions: Set<Int> = []
    func audibleMediaOptions() async -> [MediaOption] {
        audibleNames.enumerated().map { MediaOption(name: $1, lang: audibleLangs.indices.contains($0) ? audibleLangs[$0] : "") }
    }
    func legibleMediaOptions() async -> [MediaOption] {
        legibleNames.enumerated().map {
            MediaOption(name: $1, lang: legibleLangs.indices.contains($0) ? legibleLangs[$0] : "", closedCaptions: legibleClosedCaptions.contains($0))
        }
    }
    /// «audio <name>», «subs <name>», «subs off», in order.
    var selections: [String] = []
    func legibleOptions() async -> [String] { legibleNames }
    /// The last selected options (live tests).
    var selectedIndex: Int?
    var selectedLegible: Int?
    func selectLegible(_ index: Int?) async {
        selectedLegible = index
        selections.append(index.map { "subs \(legibleNames[$0])" } ?? "subs off")
    }
    func audibleOptions() async -> [String] { audibleNames }
    func selectAudible(_ index: Int) async {
        selectedIndex = index
        selections.append("audio \(audibleNames[index])")
    }

    func becomeReady() {
        status = .readyToPlay
        onChange?(.status)
    }
}

/// Saved copies with their kept segments and next episodes (offline skips).
struct SavedVideos: LocalMedia {
    var videos: [Int64: LocalVideo] = [:]
    var items: [Int64: ItemDetail] = [:]
    var nexts: [Int64: Episode] = [:]
    /// What a refresh with the server brings (nil: the server has nothing new).
    var refreshed: [Int64: LocalVideo] = [:]
    func localVideo(itemId: Int64) async -> LocalVideo? { videos[itemId] }
    func savedItem(id: Int64) async -> ItemDetail? { items[id] }
    func savedNextEpisode(after itemId: Int64) async -> Episode? { nexts[itemId] }
    func refreshSaved(itemId: Int64, api: APIClient) async -> LocalVideo? { refreshed[itemId] ?? videos[itemId] }
}

/// A saved copy for `localCopyPreferred`.
struct OneLocalVideo: LocalMedia {
    var video: LocalVideo
    func localVideo(itemId: Int64) async -> LocalVideo? { video }
}

@MainActor
@Suite(.serialized, .mediaCenter) struct VideoPlayerControllerTests {
    private let defaults = UserDefaults(suiteName: UUID().uuidString)!
    private let support = FileManager.default.temporaryDirectory.appending(path: "vault-tests-\(UUID().uuidString)")
    /// The HLS session of the captured play-hls.json (`/api/hls/<sid>/index.m3u8`;
    /// it changes with every capture).
    static let sid: String = {
        let r = try? APIClient.decoder.decode(PlayResponse.self, from: FakeServer.capture("play-hls"))
        return r?.url.split(separator: "/").dropFirst(2).first.map(String.init) ?? ""
    }()

    /// A signed-in model on a fake server that answers the playback routes.
    private func signedIn(_ server: FakeServer) async throws -> AppModel {
        let m = AppModel(defaults: defaults, tokens: MemoryTokenStore(), session: FakeServer.session(),
                         plainSession: FakeServer.session(), supportDirectory: support)
        await m.connect(address: server.base)
        let profiles = try APIClient.decoder.decode([ProfileSummary].self, from: FakeServer.capture("profiles"))
        let admin = try #require(profiles.first { $0.hasPassword })
        await m.signIn(admin, password: "fixture-admin", deviceName: "iPhone")
        #expect(m.phase == .main)
        server.route("POST /api/auth/media-key", body: Data(#"{"key":"mk-test","expiresAt":"2099-01-01T00:00:00Z"}"#.utf8))
        server.route("GET /api/hls/\(Self.sid)/index.m3u8", headers: ["Content-Type": "application/vnd.apple.mpegurl"],
                     body: Data("#EXTM3U\n".utf8))
        server.route("PUT /api/hls/\(Self.sid)", body: Data(#"{"segments":2,"running":true,"paused":false}"#.utf8))
        server.route("DELETE /api/hls/\(Self.sid)", status: 204, body: Data())
        server.route("PUT /api/progress/7", status: 204, body: Data())
        return m
    }

    /// The captured HLS answer (Fixture Two), optionally changed.
    private func hlsResponse(_ change: (inout PlayResponse) -> Void = { _ in }) throws -> Data {
        var r = try APIClient.decoder.decode(PlayResponse.self, from: FakeServer.capture("play-hls"))
        change(&r)
        return try APIClient.encoder.encode(r)
    }

    private func movie(durationMs: Int64? = 7_200_000) -> ItemDetail {
        ItemDetail(card: Card(id: 7, kind: "movie", title: "Fixture Two", year: 2021),
                   files: [MediaFile(id: 9, name: "Fixture Two (2021).mkv", size: 1, durationMs: durationMs)])
    }

    private func controller(_ m: AppModel, _ engine: FakeEngine, local: LocalMedia = NoLocalMedia()) throws -> VideoPlayerController {
        m.makePlayerEngine = { engine }
        m.localMedia = local
        return try #require(m.makeVideoController())
    }

    private func plays(_ server: FakeServer) -> Int {
        server.requests.filter { $0.method == "POST" && $0.path.hasPrefix("/api/play/") }.count
    }

    /// A kid's player (`isKid`) on the fake server, polling only when asked.
    private func kidController(_ m: AppModel, _ engine: FakeEngine) throws -> VideoPlayerController {
        var deps = try controller(m, engine).deps
        deps.isKid = true
        let c = VideoPlayerController(dependencies: deps, engine: engine)
        c.screenPollInterval = .seconds(3600)
        c.screenToastFor = .seconds(3600)
        return c
    }

    private static let screenOverJSON = Data(#"""
    {"limited":true,"day":"2026-11-02","hours":{"from":"08:00","to":"20:30"},"video":{"limitMin":null,"bonusMin":0,"usedSec":0,
     "remainingSec":0,"allowed":false,"reason":"hours","message":"Сейчас нельзя смотреть: с 20:30 до 08:00"},"audio":null}
    """#.utf8)

    // «Экранное время»: the toast with five minutes (or less) left, then the
    // stop: the video pauses and the panel shows the server's message.
    @Test func kidScreenTimeWarnsThenStops() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("POST /api/play/9", body: try hlsResponse())
        server.route("GET /api/me/screen-time", body: Data(#"""
        {"limited":true,"day":"2026-11-02","hours":null,"video":{"limitMin":60,"bonusMin":0,"usedSec":3400,"remainingSec":200,"allowed":true},"audio":null}
        """#.utf8))
        let engine = FakeEngine()
        let c = try kidController(m, engine)
        await c.start(item: movie(), fileIndex: 0, fromStart: true)
        await c.settle()
        await c.checkScreenTime()
        #expect(c.screenWarning == 4)
        #expect(c.screenOver == nil)
        #expect(c.wantsPlay)
        server.route("GET /api/me/screen-time", body: Self.screenOverJSON)
        await c.checkScreenTime()
        #expect(c.screenOver == "Сейчас нельзя смотреть: с 20:30 до 08:00")
        #expect(c.screenWarning == nil)
        #expect(!c.wantsPlay && engine.log.last == "pause")
        // nothing plays on: the play button, the keys and the remote commands all toggle
        c.togglePlay()
        #expect(!c.wantsPlay && engine.log.last == "pause")
        c.close()
    }

    // A play the server refuses (403) shows the screen-time stop, not an error.
    @Test func kidRefusedPlayShowsScreenTime() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.error("POST /api/play/9", status: 403, message: "Сейчас нельзя смотреть: с 20:30 до 08:00")
        server.route("GET /api/me/screen-time", body: Self.screenOverJSON)
        let engine = FakeEngine()
        let c = try kidController(m, engine)
        await c.start(item: movie(), fileIndex: 0, fromStart: true)
        await c.settle()
        #expect(c.screenOver == "Сейчас нельзя смотреть: с 20:30 до 08:00")
        c.close()
    }

    // An adult's player never asks.
    @Test func adultNeverAsksScreenTime() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("POST /api/play/9", body: try hlsResponse())
        let engine = FakeEngine()
        let c = try controller(m, engine)
        await c.start(item: movie(), fileIndex: 0, fromStart: true)
        await c.settle()
        await c.checkScreenTime()
        #expect(!server.requests.contains { $0.path == "/api/me/screen-time" })
        #expect(c.screenOver == nil && c.screenWarning == nil)
        c.close()
    }

    @Test func screenTimeWarningWords() {
        #expect(L10n.screenTimeWarning(5).hasSuffix("скоро пора отдохнуть") || L10n.screenTimeWarning(5).hasSuffix("finish up soon"))
    }

    @Test func hlsStartsAtZeroNotLiveEdge() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("POST /api/play/9", body: try hlsResponse())
        let engine = FakeEngine()
        let c = try controller(m, engine)
        await c.start(item: movie(), fileIndex: 0, fromStart: true)
        await c.settle()
        #expect(engine.loaded.count == 1)
        // the keyed playlist URL goes to AVPlayer
        #expect(engine.loaded.first?.query()?.contains("mk=mk-test") == true)
        // AVPlayer opened the growing EVENT playlist at its live edge
        engine.currentTime = 18
        engine.becomeReady()
        await c.settle()
        #expect(engine.log == ["load", "seek 0", "play"])
        #expect(engine.seeks == [0])
    }

    /// The file's scrub previews reach the chrome once the server has them;
    /// asked once per start (a seek's new session does not ask again).
    @Test func scrubPreviewsReachTheChrome() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("POST /api/play/9", body: try hlsResponse { $0.durationMs = 7_200_000 })
        server.route("GET /api/files/9/trickplay", body: Data(
            #"{"version":1,"key":"k1","interval":10,"width":320,"height":134,"columns":10,"rows":10,"count":720,"sheets":8}"#.utf8))
        let engine = FakeEngine()
        let c = try controller(m, engine)
        await c.start(item: movie(), fileIndex: 0, fromStart: true)
        await c.settle()
        await eventually { c.chrome.trickplay != nil }
        let preview = try #require(c.chrome.trickplay)
        #expect(preview.fileId == 9)
        #expect(preview.index.count == 720)
        #expect(preview.sheetPath(7) == "/api/files/9/trickplay/7.jpg?v=k1")
        engine.becomeReady()
        await c.settle()
        engine.seekableTimeRanges = [0...12]
        await c.seek(to: 600)
        await c.settle()
        try await Task.sleep(for: .milliseconds(100))
        #expect(server.requests.filter { $0.path == "/api/files/9/trickplay" }.count == 1)
        #expect(c.chrome.trickplay == preview)
    }

    @Test func noScrubPreviewsUntilMade() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("POST /api/play/9", body: try hlsResponse())
        server.error("GET /api/files/9/trickplay", status: 404, message: "Превью для перемотки ещё не готовы")
        let engine = FakeEngine()
        let c = try controller(m, engine)
        await c.start(item: movie(), fileIndex: 0, fromStart: true)
        await c.settle()
        try await Task.sleep(for: .milliseconds(200))
        #expect(server.requests.contains { $0.path == "/api/files/9/trickplay" })
        #expect(c.chrome.trickplay == nil)
    }

    @Test func durationFromPlayResponse() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("POST /api/play/9", body: try hlsResponse())
        let engine = FakeEngine()
        engine.itemDuration = .nan // an EVENT playlist: indefinite
        let c = try controller(m, engine)
        await c.start(item: movie(durationMs: nil), fileIndex: 0, fromStart: true)
        await c.settle()
        engine.becomeReady()
        await c.settle()
        #expect(abs(c.total - 6.021) < 0.001)
        #expect(c.chrome.total == c.total)
    }

    @Test func seekBeyondRangeRestarts() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("POST /api/play/9", body: try hlsResponse { $0.durationMs = 7_200_000 })
        let engine = FakeEngine()
        let c = try controller(m, engine)
        await c.start(item: movie(), fileIndex: 0, fromStart: true)
        await c.settle()
        engine.becomeReady()
        await c.settle()
        engine.seekableTimeRanges = [0...12]
        // inside the written range: a plain seek
        await c.seek(to: 20)
        #expect(plays(server) == 1)
        #expect(engine.seeks.last == 20)
        // 12 s written + 30 s slack < 60: a new session replaces this one
        await c.seek(to: 60)
        await c.settle()
        #expect(plays(server) == 2)
        #expect(c.playRequests.last?.replaceSession == Self.sid)
        #expect(c.playRequests.last?.startSec == 60)
    }

    /// A seek pressed while another stream is being opened (the spinner is up) is where that stream starts,
    /// and it does not open one more.
    @Test func aSeekWhileAnotherStreamOpensWins() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        let play = try hlsResponse { $0.durationMs = 7_200_000; $0.startSec = 0 }
        server.route("POST /api/play/9", body: play)
        let engine = FakeEngine()
        let c = try controller(m, engine)
        await c.start(item: movie(), fileIndex: 0, fromStart: true)
        await c.settle()
        engine.becomeReady()
        await c.settle()
        engine.seekableTimeRanges = [0...12]
        engine.currentTime = 5
        c.tick()
        server.respond { $0.method == "POST" && $0.path == "/api/play/9" ? ((200, [:], play), 0.5) : nil }
        let restart = Task { await c.chooseQuality("480") }
        #expect(await eventually { c.playRequests.count == 2 })
        await c.seek(to: 10)
        await c.seek(to: 20)
        await restart.value
        engine.becomeReady()
        await c.settle()
        #expect(plays(server) == 2)
        #expect(engine.seeks.last == 20)
        c.close()
    }

    /// The same on the first start: the play answered, and the playlist is still waited for.
    @Test func aSeekBeforeTheFirstPictureWins() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("POST /api/play/9", body: try hlsResponse { $0.durationMs = 7_200_000; $0.startSec = 0 })
        let playlist = "/api/hls/\(Self.sid)/index.m3u8"
        server.respond { seen in
            seen.path == playlist ? ((200, ["Content-Type": "application/vnd.apple.mpegurl"], Data("#EXTM3U\n".utf8)), 0.5) : nil
        }
        let engine = FakeEngine()
        let c = try controller(m, engine)
        var told: [TogetherTransport] = []
        c.onTransport = { told.append($0) }
        let start = Task { await c.start(item: movie(), fileIndex: 0, fromStart: true) }
        #expect(await eventually { server.requests.contains { $0.path == playlist } })
        await c.seek(to: 10)
        await start.value
        engine.becomeReady()
        await c.settle()
        #expect(plays(server) == 1)
        #expect(engine.seeks == [10])
        #expect(told.filter { $0 == .seek(10) }.count == 1)
        c.close()
    }

    /// A far seek while the playlist is waited for (the server is making the first segment): the stream for the new
    /// place is asked for at once, not after that wait, and it replaces the one being opened.
    @Test func aFarSeekDoesNotWaitForThePlaylist() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("POST /api/play/9", body: try hlsResponse { $0.durationMs = 7_200_000; $0.startSec = 0 })
        let far = try hlsResponse { $0.durationMs = 7_200_000; $0.startSec = 3600 }
        let playlist = "/api/hls/\(Self.sid)/index.m3u8"
        let lists = Mutex(0)
        server.respond { seen in
            let asked = lists.withLock { $0 }
            if seen.method == "POST", seen.path == "/api/play/9", asked > 0 { return ((200, [:], far), 0) }
            guard seen.path == playlist else { return nil }
            lists.withLock { $0 += 1 }
            return ((200, ["Content-Type": "application/vnd.apple.mpegurl"], Data("#EXTM3U\n".utf8)), asked == 0 ? 25 : 0)
        }
        let engine = FakeEngine()
        let c = try controller(m, engine)
        let start = Task { await c.start(item: movie(), fileIndex: 0, fromStart: true) }
        #expect(await eventually { lists.withLock { $0 } == 1 })
        let pressed = ContinuousClock.now
        await c.seek(to: 3600)
        #expect(ContinuousClock.now - pressed < .seconds(20))
        #expect(c.playRequests.map(\.startSec) == [0, 3600])
        #expect(c.playRequests.last?.replaceSession == Self.sid)
        engine.becomeReady()
        await c.settle()
        #expect(c.error == nil)
        #expect(c.time == 3600)
        #expect(plays(server) == 2)
        // the first wait ends without a word
        start.cancel()
        await start.value
        #expect(c.error == nil)
        c.close()
    }

    /// A seek to before the stream that is being opened: that one cannot show it, one more is asked for.
    @Test func aSeekBeforeTheOpeningStreamAsksForAnother() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("POST /api/play/9", body: try hlsResponse { $0.durationMs = 7_200_000; $0.startSec = 0 })
        let engine = FakeEngine()
        let c = try controller(m, engine)
        await c.start(item: movie(), fileIndex: 0, fromStart: true)
        await c.settle()
        engine.becomeReady()
        await c.settle()
        engine.seekableTimeRanges = [0...12]
        let far = try hlsResponse { $0.durationMs = 7_200_000; $0.startSec = 600 }
        let near = try hlsResponse { $0.durationMs = 7_200_000; $0.startSec = 300 }
        let asked = Mutex(0)
        server.respond { seen in
            guard seen.method == "POST", seen.path == "/api/play/9" else { return nil }
            let first = asked.withLock { $0 += 1; return $0 == 1 }
            return first ? ((200, [:], far), 0.5) : ((200, [:], near), 0)
        }
        let jump = Task { await c.seek(to: 600) }
        #expect(await eventually { c.playRequests.count == 2 })
        await c.seek(to: 300)
        await jump.value
        await c.settle()
        #expect(c.playRequests.map(\.startSec) == [0, 600, 300])
        #expect(c.time == 300)
        c.close()
    }

    // «Экономия трафика»: whatever «Качество» says, the play asks for «480» and carries the 480p / 2 Мбит/с caps
    // (a file whose probed bitrate is 0 has none of its own); the menu shows 480p ticked and the taller ones
    // not offered. The pick is kept: with the saver off the next play asks for it again.
    @Test func dataSaverPlaysAtFourEightyWhateverTheQualityPick() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("POST /api/play/9", body: try hlsResponse())
        defaults.set("1080", forKey: VideoPlayerController.qualityPref)
        let engine = FakeEngine()

        let off = try controller(m, engine)
        await off.start(item: movie(), fileIndex: 0, fromStart: true)
        await off.settle()
        #expect(off.playRequests.last?.quality == "1080")
        #expect(off.playRequests.last?.caps.maxHeight == nil && off.playRequests.last?.caps.maxBitrate == nil)
        #expect(off.chrome.tracks.qualities.first { $0.checked }?.id == "1080")
        #expect(off.chrome.tracks.qualities.allSatisfy { !$0.disabled })
        off.close()

        m.dataSaver = true
        #expect(defaults.bool(forKey: DataSaver.key))
        let on = try controller(m, FakeEngine())
        await on.start(item: movie(), fileIndex: 0, fromStart: true)
        await on.settle()
        let sent = try #require(on.playRequests.last)
        #expect(sent.quality == "480")
        #expect(sent.caps.maxHeight == 480 && sent.caps.maxBitrate == 2_000_000)
        #expect(sent.caps.videoCodecs == m.makeVideoController()?.deps.caps.videoCodecs)
        let body = try #require(server.requests.last { $0.method == "POST" && $0.path == "/api/play/9" }.flatMap(\.json))
        #expect(body["quality"] as? String == "480")
        #expect((body["caps"] as? [String: Any])?["maxHeight"] as? Int == 480)
        #expect((body["caps"] as? [String: Any])?["maxBitrate"] as? Int == 2_000_000)
        // the menu: 480p ticked with the saver's note, the rest not offered; the pill says 480p
        let rows = on.chrome.tracks.qualities
        #expect(rows.first { $0.checked }?.id == "480" && rows.filter(\.checked).count == 1)
        #expect(rows.first { $0.checked }?.detail == L10n.dataSaverUpTo)
        #expect(rows.filter { !$0.disabled }.map(\.id) == ["480"])
        #expect(on.chrome.qualityLabel == "480p")
        // the pick itself is still 1080 (the saver is not a choice)
        #expect(on.quality == "1080" && defaults.string(forKey: VideoPlayerController.qualityPref) == "1080")
        on.close()

        // switched off again: the next play asks for the pick
        m.dataSaver = false
        let again = try controller(m, FakeEngine())
        await again.start(item: movie(), fileIndex: 0, fromStart: true)
        await again.settle()
        #expect(again.playRequests.last?.quality == "1080" && again.playRequests.last?.caps.maxHeight == nil)
        again.close()
    }

    // Turned on while a video plays: it keeps playing; the next session (a seek far away, another pick) asks for 480p.
    @Test func dataSaverTurnedOnMidPlayAppliesToTheNextRequest() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("POST /api/play/9", body: try hlsResponse())
        let engine = FakeEngine()
        let c = try controller(m, engine)
        await c.start(item: movie(), fileIndex: 0, fromStart: true)
        await c.settle()
        engine.becomeReady()
        await c.settle()
        #expect(c.playRequests.last?.quality == "auto")
        let loads = engine.loaded.count
        m.dataSaver = true
        #expect(engine.loaded.count == loads && plays(server) == 1)
        await c.reload()
        await c.settle()
        #expect(c.playRequests.last?.quality == "480" && c.playRequests.last?.caps.maxHeight == 480)
        c.close()
    }

    @Test func resumeAfterIdleReloads() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("POST /api/play/9", body: try hlsResponse { $0.durationMs = 7_200_000 })
        let engine = FakeEngine()
        let c = try controller(m, engine)
        await c.start(item: movie(), fileIndex: 0, fromStart: true)
        await c.settle()
        engine.becomeReady()
        await c.settle()
        engine.currentTime = 30
        c.tick()
        // the server ended the session (idle, or another device took it)
        server.route("PUT /api/hls/\(Self.sid)", status: 404, body: Data(#"{"error":"Не найдено"}"#.utf8))
        await c.heartbeat()
        await c.settle()
        #expect(plays(server) == 2)
        #expect(c.playRequests.last?.startSec == 30)
        #expect(c.error == nil)
    }

    /// The player's page reads the chrome without the clock: a tick of playback does not invalidate it.
    @Test func theChromeWithoutTheClockIgnoresTicks() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("POST /api/play/9", body: try hlsResponse { $0.durationMs = 7_200_000 })
        let engine = FakeEngine()
        let c = try controller(m, engine)
        await c.start(item: movie(), fileIndex: 0, fromStart: true)
        await c.settle()
        engine.becomeReady()
        await c.settle()
        engine.currentTime = 30
        c.tick()
        let changed = Mutex(false)
        let state = withObservationTracking { c.chromeState(clock: false) } onChange: { changed.withLock { $0 = true } }
        #expect(state.time == 0 && state.total == 7_200)
        engine.currentTime = 31
        c.tick()
        #expect(c.clock.time == 31)
        #expect(!changed.withLock { $0 })
        c.close()
    }

    /// ui-players-1: AVPlayer pauses on its own (a call, AirPods out, PiP's
    /// pause). The controller follows: the lock screen's Play resumes at
    /// once (one tap, not two), and the pause is reported.
    @Test func systemPauseFollowedByRemotePlay() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("POST /api/play/9", body: try hlsResponse { $0.durationMs = 7_200_000 })
        let engine = FakeEngine()
        let c = try controller(m, engine)
        await c.start(item: movie(), fileIndex: 0, fromStart: true)
        await c.settle()
        engine.becomeReady()
        await c.settle()
        engine.currentTime = 60
        c.tick()
        #expect(c.wantsPlay)
        // the system pauses the player
        engine.rate = 0
        engine.onChange?(.time)
        #expect(!c.wantsPlay)
        let reported = { server.requests.contains { $0.method == "PUT" && $0.path == "/api/progress/7" } }
        await eventually { reported() }
        #expect(reported())
        // the remote Play command (it plays only when the player is not playing)
        if c.wantsPlay == false { c.togglePlay() }
        #expect(c.wantsPlay)
        #expect(engine.log.filter { $0 == "play" }.count == 2)
        #expect(engine.rate == 1)
        // the item stopping at its own end is not a pause
        engine.itemDuration = 100
        engine.currentTime = 99.6
        c.tick()
        engine.rate = 0
        c.tick()
        #expect(c.wantsPlay)
    }

    // «Смотреть вместе»: what the viewer does goes to the session, what the session does does not come back.
    @Test func theViewersActionsAreToldToTheSessionAndTheSessionsOwnAreNot() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("POST /api/play/9", body: try hlsResponse { $0.durationMs = 7_200_000 })
        let engine = FakeEngine()
        let c = try controller(m, engine)
        var told: [TogetherTransport] = []
        c.onTransport = { told.append($0) }
        await c.start(item: movie(), fileIndex: 0, fromStart: true)
        await c.settle()
        engine.becomeReady()
        await c.settle()
        engine.currentTime = 60
        c.tick()
        // the viewer's pause and play
        c.togglePlay()
        c.togglePlay()
        #expect(told == [.pause, .play])
        // the session's own do not come back
        c.setPlaying(false)
        c.setPlaying(true)
        await c.seek(to: 600, exact: false, announce: false)
        #expect(told == [.pause, .play] && !c.isClosed)
        // a seek of the viewer's does
        await c.seek(to: 1_200)
        #expect(told.last == .seek(1_200))
    }

    @Test func aPauseTheSystemMakesIsTheViewersAndIsToldUnlessTheVoiceCausedIt() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("POST /api/play/9", body: try hlsResponse { $0.durationMs = 7_200_000 })
        let engine = FakeEngine()
        let c = try controller(m, engine)
        var told: [TogetherTransport] = []
        c.onTransport = { told.append($0) }
        await c.start(item: movie(), fileIndex: 0, fromStart: true)
        await c.settle()
        engine.becomeReady()
        await c.settle()
        engine.currentTime = 60
        c.tick()
        // the headset's, the lock screen's, the PiP window's pause
        engine.rate = 0
        engine.onChange?(.time)
        #expect(told == [.pause] && !c.wantsPlay)
        c.togglePlay()
        told.removeAll()
        // the audio session changes for the voice: the player stops with it, and is put right
        c.shieldFromSystemPause(for: 5)
        let plays = engine.log.filter { $0 == "play" }.count
        engine.currentTime = 61
        c.tick()
        engine.rate = 0
        engine.onChange?(.time)
        #expect(told.isEmpty && c.wantsPlay)
        #expect(engine.log.filter { $0 == "play" }.count == plays + 1)
    }

    /// The PiP window's Play starts AVPlayer without a word to the controller: it follows, as it does for the
    /// PiP window's pause, so the chrome shows Pause and the room plays too.
    @Test func aPlayFromThePictureInPictureWindowIsTheViewersAndIsTold() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("POST /api/play/9", body: try hlsResponse { $0.durationMs = 7_200_000 })
        let engine = FakeEngine()
        let c = try controller(m, engine)
        var told: [TogetherTransport] = []
        c.onTransport = { told.append($0) }
        await c.start(item: movie(), fileIndex: 0, fromStart: true)
        await c.settle()
        engine.becomeReady()
        await c.settle()
        engine.currentTime = 60
        c.tick()
        c.togglePlay()
        #expect(!c.wantsPlay && told == [.pause])
        // the window's Play: the engine runs, the controller was not asked
        engine.rate = 1
        engine.onChange?(.time)
        #expect(c.wantsPlay && told == [.pause, .play])
        // and the next pause is the viewer's again
        c.togglePlay()
        #expect(!c.wantsPlay && told == [.pause, .play, .pause])
    }

    /// Alone (no session) the player is as it always was: the PiP window's Play is not followed.
    @Test func aPlayFromThePictureInPictureWindowIsLeftAloneOutsideASession() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("POST /api/play/9", body: try hlsResponse { $0.durationMs = 7_200_000 })
        let engine = FakeEngine()
        let c = try controller(m, engine)
        await c.start(item: movie(), fileIndex: 0, fromStart: true)
        await c.settle()
        engine.becomeReady()
        await c.settle()
        engine.currentTime = 60
        c.tick()
        c.togglePlay()
        #expect(!c.wantsPlay)
        engine.rate = 1
        engine.onChange?(.time)
        #expect(!c.wantsPlay)
    }

    /// An intro that skips by itself is the device's own business: in a session it neither moves the room
    /// (the others skip by themselves or do not) nor is it taken back by the session's loop at once; a tap on the
    /// pill is the viewer's seek and is told.
    @Test func inASessionAnIntroDoesNotSkipByItselfAndThePillsTapIsTold() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        routeAutoSkip(server, #"{"recap":false,"intro":true,"credits":false}"#)
        server.route("POST /api/play/9", body: try hlsResponse {
            $0.durationMs = 7_200_000
            $0.segments = [PlaySegment(.intro, startSec: 60, endSec: 100)]
        })
        let engine = FakeEngine()
        let c = try controller(m, engine)
        var told: [TogetherTransport] = []
        c.onTransport = { told.append($0) }
        await c.start(item: movie(), fileIndex: 0, fromStart: true)
        await c.settle()
        engine.becomeReady()
        await c.settle()
        #expect(c.autoSkip == AutoSkip(intro: true))
        engine.seekableTimeRanges = [0...120]
        engine.currentTime = 61
        engine.rate = 1
        playOutTheWait(c)
        await c.settle()
        #expect(engine.seeks.isEmpty && told.isEmpty, "in a session nothing skips by itself")
        let pill = try #require(c.skipPill(controlsShown: true))
        c.activateSkip(pill)
        await c.settle()
        #expect(engine.seeks.last == 100 && told == [.seek(100)], "the viewer's tap is told")
    }

    /// Outside a session the same intro skips by itself, and nothing is told to anybody.
    @Test func outsideASessionTheIntroStillSkipsByItself() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        routeAutoSkip(server, #"{"recap":false,"intro":true,"credits":false}"#)
        server.route("POST /api/play/9", body: try hlsResponse {
            $0.durationMs = 7_200_000
            $0.segments = [PlaySegment(.intro, startSec: 60, endSec: 100)]
        })
        let engine = FakeEngine()
        let c = try controller(m, engine)
        await c.start(item: movie(), fileIndex: 0, fromStart: true)
        await c.settle()
        engine.becomeReady()
        await c.settle()
        engine.seekableTimeRanges = [0...120]
        engine.currentTime = 61
        c.tick()
        await c.settle()
        // the pill first, filling: no jump yet
        #expect(engine.seeks.isEmpty)
        #expect(c.skipCounting)
        playOutTheWait(c)
        await c.settle()
        #expect(engine.seeks.last == 100)
        #expect(!c.skipCounting)
    }

    /// The session's corrective seeks land on the frame asked for: a keyframe near it would leave the drift over its
    /// limit, and the loop would seek again every three seconds.
    @Test func theSessionsSeeksAreExactAndTheUsersAreNotTold() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("POST /api/play/9", body: try hlsResponse { $0.durationMs = 7_200_000 })
        let engine = FakeEngine()
        let c = try controller(m, engine)
        var told: [TogetherTransport] = []
        c.onTransport = { told.append($0) }
        await c.start(item: movie(), fileIndex: 0, fromStart: true)
        await c.settle()
        engine.becomeReady()
        await c.settle()
        let port = VideoPlayerTogetherPort(c)
        engine.seekableTimeRanges = [0...7_200]
        port.seek(to: 80)
        await c.work?.value
        #expect(engine.exactSeeks.last == true && told.isEmpty)
        // a scrub of the viewer's keeps its own tolerance
        await c.seek(to: 90)
        #expect(engine.exactSeeks.last == false && told == [.seek(90)])
    }

    /// The port holds the player weakly: the session may outlive a closed or replaced player by a moment.
    @Test func aPortOutlivingItsPlayerIsInertNotACrash() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        var c: VideoPlayerController? = try controller(m, FakeEngine())
        let port = VideoPlayerTogetherPort(try #require(c))
        #expect(!port.isBlocked())
        c = nil
        #expect(port.isBlocked() && port.itemId == 0 && port.position() == 0 && port.isPaused() && !port.isReady())
        port.seek(to: 10)
        port.play()
        port.pause()
        port.setGain(0.5)
        port.setRate(0.95)
        port.goToItem(3)
        port.audioSessionChanging()
        port.keepPlaying()
    }

    @Test func aRefusedNextEpisodeKeepsThePlayerWhereItIs() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("POST /api/play/9", body: try hlsResponse())
        let engine = FakeEngine()
        let c = try controller(m, engine)
        let (item, series) = episode()
        var asked: [Int64] = []
        c.nextGate = { id in
            asked.append(id)
            return false
        }
        await c.start(item: item, fileIndex: 0, fromStart: true, series: series)
        await c.settle()
        engine.becomeReady()
        await c.settle()
        #expect(c.next?.id == 8)
        await c.playNext()
        #expect(asked == [8] && c.item?.id == 7, "it stays on the episode the session cannot leave")
        #expect(c.upNextDismissed, "and the card does not ask again")
        // the session's own move (it already goes there) does not ask, and starts at the start
        server.route("GET /api/items/8", body: Data(#"{"id":8,"kind":"episode","title":"Two","files":[{"id":9,"name":"s01e02.mkv","size":1,"durationMs":1300000}]}"#.utf8))
        c.syncedStart = true
        await c.playNext(following: true)
        #expect(asked == [8] && c.item?.id == 8)
        #expect(c.playRequests.last?.startSec == 0)
    }

    @Test func heartbeatGoneShowsRetry() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("POST /api/play/9", body: try hlsResponse { $0.durationMs = 7_200_000 })
        let engine = FakeEngine()
        let c = try controller(m, engine)
        await c.start(item: movie(), fileIndex: 0, fromStart: true)
        await c.settle()
        engine.becomeReady()
        await c.settle()
        server.route("PUT /api/hls/\(Self.sid)", status: 404, body: Data(#"{"error":"Не найдено"}"#.utf8))
        server.error("POST /api/play/9", status: 404, message: "Не найдено")
        await c.heartbeat()
        await c.settle()
        #expect(plays(server) == 2)
        #expect(c.error == "Не удалось воспроизвести")
    }

    @Test func burnInRestartsWithImageSubtitle() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        let pgs = SubTrack(index: 4, codec: "hdmv_pgs_subtitle", lang: "eng", title: "", burnIn: true)
        server.route("POST /api/play/9", body: try hlsResponse { $0.subtitles.append(pgs) })
        let engine = FakeEngine()
        let c = try controller(m, engine)
        await c.start(item: movie(), fileIndex: 0, fromStart: true)
        await c.settle()
        let row = try #require(c.tracks.subtitles.first { $0.id == 4 })
        #expect(!row.disabled)
        #expect(row.detail.contains("Вшиваются"))
        #expect(row.title == "Английский")
        let before = plays(server)
        await c.chooseSubtitle(4)
        await c.settle()
        // a new session asks the server to burn the track in; no text is fetched
        #expect(c.subIndex == 4)
        #expect(c.burnChoice == 4)
        #expect(plays(server) == before + 1)
        #expect(c.playRequests.last?.burnSubtitle == 4)
        #expect(!server.requests.contains { $0.path.hasPrefix("/api/subs/") })
        // a text track drops the burn-in again
        server.route("GET /api/subs/3/3.vtt", headers: ["Content-Type": "text/vtt"],
                     body: Data("WEBVTT\n\n00:00.500 --> 00:03.000\nHello\n".utf8))
        await c.chooseSubtitle(3)
        await c.settle()
        #expect(c.burnChoice == nil)
        #expect(c.playRequests.last?.burnSubtitle == nil)
        #expect(c.subIndex == 3)
        #expect(c.cues.count == 1)
        #expect(server.requests.last { $0.path == "/api/subs/3/3.vtt" }?.authorization == "Bearer tok")
    }

    @Test func commandTargetSteps() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        var direct = try APIClient.decoder.decode(PlayResponse.self, from: FakeServer.capture("play-direct"))
        direct.durationMs = 7_200_000
        server.route("POST /api/play/9", body: try APIClient.encoder.encode(direct))
        server.route("GET /api/items/7", body: try APIClient.encoder.encode(movie()))
        server.route("GET /api/progress/7", body: Data(#"{"positionMs":0,"durationMs":0,"finished":false,"locator":"","fraction":0,"updatedAt":null}"#.utf8))
        let engine = FakeEngine()
        m.makePlayerEngine = { engine }
        m.perform(.playVideo(itemId: 7, fileId: nil, fromStart: false))
        let c = try #require(m.video)
        await m.videoTask?.value
        await c.settle()
        engine.becomeReady()
        await c.settle()
        m.videoAppeared()
        #expect(m.commandTarget === c)
        #expect(m.hasCommandTarget)
        engine.currentTime = 100
        c.step(1)
        await c.settle()
        #expect(engine.seeks.last == 110)
        c.step(-1)
        await c.settle()
        #expect(engine.seeks.last == 100)
        c.togglePlay()
        #expect(engine.rate == 0)
        m.commandTarget?.close()
        #expect(m.commandTarget == nil)
        #expect(!m.hasCommandTarget)
        #expect(m.video == nil)
    }

    @Test func localCopyPreferred() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("GET /api/progress/7", body: Data(#"{"positionMs":0,"durationMs":0,"finished":false,"locator":"","fraction":0,"updatedAt":null}"#.utf8))
        let file = URL(fileURLWithPath: "/tmp/vault-local/movie-7.mp4")
        let engine = FakeEngine()
        let c = try controller(m, engine, local: OneLocalVideo(video: LocalVideo(parts: [file], partDurationsMs: [6000])))
        await c.start(item: movie(), fileIndex: 0, fromStart: false)
        await c.settle()
        #expect(plays(server) == 0)
        #expect(engine.loaded == [file])
        #expect(c.total == 6)
    }

    // MARK: «Смотреть вместе» with a saved copy

    private func savedCopy(fileIds: [Int64], durationMs: Int64 = 7_200_000) -> OneLocalVideo {
        OneLocalVideo(video: LocalVideo(parts: [URL(fileURLWithPath: "/tmp/vault-local/movie-7.mp4")], partDurationsMs: [durationMs],
                                        fileIds: fileIds))
    }

    /// A saved copy of the files a session streams (the title's default ones) offers the session and keeps playing
    /// from the device in it: the places match.
    @Test func savedCopyOfTheSessionFilesPlaysInASession() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        let engine = FakeEngine()
        let c = try controller(m, engine, local: savedCopy(fileIds: [9]))
        c.syncedStart = true
        await c.start(item: movie(), fileIndex: 0, fromStart: true)
        await c.settle()
        #expect(c.isLocal)
        #expect(c.canWatchTogether)
        #expect(plays(server) == 0)
        #expect(engine.loaded == [URL(fileURLWithPath: "/tmp/vault-local/movie-7.mp4")])
        c.close()
    }

    /// A copy saved before its files were recorded counts as the session's when its parts last as the server's do.
    @Test func savedCopyWithoutFileIdsMatchesByLength() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        let same = try controller(m, FakeEngine(), local: savedCopy(fileIds: [], durationMs: 7_200_900))
        await same.start(item: movie(), fileIndex: 0, fromStart: true)
        #expect(same.isLocal && same.localCopyFitsSession)
        same.close()
        let other = try controller(m, FakeEngine(), local: savedCopy(fileIds: [], durationMs: 5_400_000))
        await other.start(item: movie(), fileIndex: 0, fromStart: true)
        #expect(other.isLocal && !other.localCopyFitsSession)
        other.close()
    }

    /// A saved copy of another file (an edition no longer the default) would put the places apart: in a session the
    /// title streams instead.
    @Test func savedCopyOfAnotherFileStreamsInASession() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("POST /api/play/9", body: try hlsResponse())
        let engine = FakeEngine()
        let c = try controller(m, engine, local: savedCopy(fileIds: [5]))
        c.syncedStart = true
        await c.start(item: movie(), fileIndex: 0, fromStart: true)
        await c.settle()
        #expect(!c.isLocal)
        #expect(plays(server) == 1)
        c.close()
    }

    /// The host on such a copy offers the session too; once in it, the player streams on from the same place.
    @Test func hostOnAnotherFileStreamsOnFromTheSamePlace() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("POST /api/play/9", body: try hlsResponse())
        let engine = FakeEngine()
        let c = try controller(m, engine, local: savedCopy(fileIds: [5]))
        await c.start(item: movie(), fileIndex: 0, fromStart: true)
        await c.settle()
        engine.becomeReady()
        await c.settle()
        #expect(c.isLocal && c.canWatchTogether)
        engine.currentTime = 600
        c.tick()
        c.syncedStart = true
        await c.followSessionFiles()
        await c.settle()
        #expect(!c.isLocal)
        #expect(plays(server) == 1)
        let asked = try #require(server.requests.last { $0.path == "/api/play/9" }?.json)
        #expect((asked["startSec"] as? Double).map { abs($0 - 600) < 1 } == true)
        c.close()
    }

    /// A stream that is not a library title has no session to offer.
    @Test func wayStreamOffersNoSession() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        let c = try controller(m, FakeEngine())
        await c.start(stream: WayStream(title: "Live", open: { _ in PlayResponse(mode: .direct, url: "/x") }))
        #expect(!c.canWatchTogether)
        c.close()
    }

    /// A saved copy's tracks are read when it gets ready, whenever that is;
    /// only then is the ready handler over (`readySettled`).
    @Test func savedCopyTracksAreReadWhenItGetsReady() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("GET /api/progress/7", body: Data(#"{"positionMs":0,"durationMs":0,"finished":false,"locator":"","fraction":0,"updatedAt":null}"#.utf8))
        let engine = FakeEngine()
        engine.audibleNames = ["Русский", "English"]
        engine.legibleNames = ["English"]
        let c = try controller(m, engine, local: OneLocalVideo(video: LocalVideo(parts: [URL(fileURLWithPath: "/tmp/vault-local/movie-7.mp4")],
                                                                                 partDurationsMs: [6000])))
        await c.start(item: movie(), fileIndex: 0, fromStart: false)
        #expect(!c.readySettled)
        #expect(c.localAudio.isEmpty)
        engine.becomeReady()
        await c.settle()
        #expect(c.readySettled)
        #expect(c.localAudio == ["Русский", "English"])
        #expect(c.localSubtitles == ["English"])
    }

    #if DEBUG
    /// Demo mode's pretend tracks wait for the clip's own (empty) lists to
    /// be read, however late the clip gets ready, so that read (the same
    /// one as for any saved copy) does not replace them.
    @Test func demoTracksGoInAfterTheClipsOwn() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("GET /api/progress/7", body: Data(#"{"positionMs":0,"durationMs":0,"finished":false,"locator":"","fraction":0,"updatedAt":null}"#.utf8))
        let engine = FakeEngine()
        let c = try controller(m, engine, local: OneLocalVideo(video: LocalVideo(parts: [URL(fileURLWithPath: "/tmp/vault-local/movie-7.mp4")],
                                                                                 partDurationsMs: [6000])))
        await c.start(item: movie(), fileIndex: 0, fromStart: false)
        let demo = Task { await c.demoTracks() }
        // asked for before the clip is ready: nothing yet
        try await Task.sleep(for: .milliseconds(150))
        #expect(c.localAudio.isEmpty)
        engine.becomeReady()
        await demo.value
        await c.settle()
        #expect(c.localAudio == DemoTrackNames.audio)
        #expect(c.localSubtitles == DemoTrackNames.subtitles)
        #expect(c.localAudioIndex == 0)
    }
    #endif

    @Test func startUsesNewestProgress() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("POST /api/play/9", body: try hlsResponse { $0.durationMs = 7_200_000 })
        let now = Date()
        // this device's clock runs 3 minutes fast
        let clock = try #require(m.api?.clock)
        await clock.update(serverDate: now.addingTimeInterval(-180), at: now)
        // the Mac saved 70:00 two minutes ago (server time); this device queued 40:00
        // one minute ago by its own clock, i.e. four minutes ago in server time
        let remote = ServerProgress(positionMs: 4_200_000, durationMs: 7_200_000, updatedAt: now.addingTimeInterval(-120))
        server.route("GET /api/progress/7", body: try APIClient.encoder.encode(remote))
        let sync = try #require(m.progressSync())
        let userId = try #require(m.account?.userId)
        await sync.record(PendingProgress(itemId: 7, userId: userId, at: now.addingTimeInterval(-60), positionMs: 2_400_000, durationMs: 7_200_000))
        let c = try controller(m, FakeEngine())
        await c.start(item: movie(), fileIndex: 0, fromStart: false)
        await c.settle()
        // compared on raw device time the queued 40:00 would look newer
        #expect(c.startSec == 4200)
        #expect(c.playRequests.first?.startSec == 4200)
    }

    @Test func startUsesNewerLocalProgress() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("POST /api/play/9", body: try hlsResponse { $0.durationMs = 7_200_000 })
        let now = Date()
        let remote = ServerProgress(positionMs: 4_200_000, durationMs: 7_200_000, updatedAt: now.addingTimeInterval(-7200))
        server.route("GET /api/progress/7", body: try APIClient.encoder.encode(remote))
        let sync = try #require(m.progressSync())
        let userId = try #require(m.account?.userId)
        await sync.record(PendingProgress(itemId: 7, userId: userId, at: now.addingTimeInterval(-60), positionMs: 2_400_000, durationMs: 7_200_000))
        let c = try controller(m, FakeEngine())
        await c.start(item: movie(), fileIndex: 0, fromStart: false)
        await c.settle()
        #expect(c.startSec == 2400)
    }

    @Test func setWatchedDiscardsPending() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("POST /api/items/7/watched", status: 204, body: Data())
        let sync = try #require(m.progressSync())
        let userId = try #require(m.account?.userId)
        await sync.record(PendingProgress(itemId: 7, userId: userId, at: Date(), positionMs: 2_400_000, durationMs: 7_200_000))
        await sync.record(PendingProgress(itemId: 8, userId: userId, at: Date(), positionMs: 1000, durationMs: 7_200_000))
        // another profile's position of the item on this device is not this profile's mark
        await sync.record(PendingProgress(itemId: 7, userId: userId + 1, at: Date(), positionMs: 9000, durationMs: 7_200_000))
        try await m.setWatched(movie(), watched: true)
        #expect(await sync.pending().map { "\($0.itemId)/\($0.userId == userId)" }.sorted() == ["7/false", "8/true"])
        #expect(server.requests.contains { $0.method == "POST" && $0.path == "/api/items/7/watched" })
        #expect(!server.requests.contains { $0.path == "/api/progress/7" })
    }

    @Test func failedMarkKeepsPending() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("POST /api/items/7/watched", status: 500, body: Data(#"{"error":"Что-то пошло не так"}"#.utf8))
        let sync = try #require(m.progressSync())
        let userId = try #require(m.account?.userId)
        await sync.record(PendingProgress(itemId: 7, userId: userId, at: Date(), positionMs: 2_400_000, durationMs: 7_200_000))
        await #expect(throws: (any Error).self) { try await m.setWatched(movie(), watched: false) }
        #expect(await sync.pending().map(\.itemId) == [7])
    }

    @Test func closeSendsFinalProgressAndStopsSession() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("POST /api/play/9", body: try hlsResponse { $0.durationMs = 7_200_000 })
        let engine = FakeEngine()
        let c = try controller(m, engine)
        await c.start(item: movie(), fileIndex: 0, fromStart: true)
        await c.settle()
        engine.becomeReady()
        await c.settle()
        engine.currentTime = 42
        c.close()
        await c.closeTask?.value
        #expect(server.requests.contains { $0.method == "PUT" && $0.path == "/api/progress/7" })
        #expect(server.requests.contains { $0.method == "DELETE" && $0.path == "/api/hls/\(Self.sid)" })
        #expect(await m.progressSync()?.pending().isEmpty == true)
    }

    @Test func multiPartLabels() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        let c = try controller(m, FakeEngine(), local: OneLocalVideo(video: LocalVideo(parts: [URL(fileURLWithPath: "/tmp/a.mp4"), URL(fileURLWithPath: "/tmp/b.mp4")],
                                                                                   partDurationsMs: [3000, 3000])))
        let files = [MediaFile(id: 1, name: "Film cd1.mkv", size: 1, durationMs: 3000), MediaFile(id: 2, name: "Film cd2.mkv", size: 1, durationMs: 3000)]
        let item = ItemDetail(card: Card(id: 7, kind: "movie", title: "Film"), files: files)
        await c.start(item: item, fileIndex: 0, fromStart: true)
        await c.settle()
        #expect(c.chrome.partLabel == "Часть 1 из 2")
        #expect(c.total == 6)
    }

    @Test func closedControllerIsFreed() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("POST /api/play/9", body: try hlsResponse { $0.durationMs = 7_200_000 })
        server.route("GET /api/items/7", body: try APIClient.encoder.encode(movie()))
        server.route("GET /api/progress/7", body: Data(#"{"positionMs":0,"durationMs":0,"finished":false,"locator":"","fraction":0,"updatedAt":null}"#.utf8))
        let engine = FakeEngine()
        m.makePlayerEngine = { engine }
        m.perform(.playVideo(itemId: 7, fileId: nil, fromStart: false))
        weak var freed = m.video
        do {
            let c = try #require(m.video)
            await m.videoTask?.value
            await c.settle()
            engine.becomeReady()
            await c.settle()
            // what VideoPlayerView does on appear: a restore callback that holds the player
            c.pip.onRestore = { _ = c.title }
            m.videoAppeared()
            c.close()
            await c.closeTask?.value
            await c.settle()
        }
        // AppModel's after-close refresh holds it for a moment
        await eventually { freed == nil }
        #expect(freed == nil)
        #expect(m.video == nil)
    }

    /// An audio file beside the video: chosen by its index and its id.
    @Test func externalAudioSendsItsSource() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        let lostFilm = AudioTrack(index: 2000, codec: "ac3", lang: "ru", title: "LostFilm", channels: 6, external: true, src: "1a2b3c4d",
                                  studio: "LostFilm")
        server.route("POST /api/play/9", body: try hlsResponse { $0.audio.append(lostFilm) })
        let engine = FakeEngine()
        let c = try controller(m, engine)
        await c.start(item: movie(), fileIndex: 0, fromStart: true)
        await c.settle()
        #expect(c.playRequests.last?.audioSrc == nil)
        await c.chooseAudio(2000)
        await c.settle()
        #expect(c.playRequests.last?.audioIndex == 2000)
        #expect(c.playRequests.last?.audioSrc == "1a2b3c4d")
    }

    /// «Усиление диалогов»: auto until switched here; the switch opens the session again with the
    /// same audio, and the choice stays for what is loaded after.
    @Test func dialogueSwitchReopensTheSession() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("POST /api/play/9", body: try hlsResponse { $0.dialogue = PlayDialogue(on: false, state: "off") })
        let engine = FakeEngine()
        let c = try controller(m, engine)
        await c.start(item: movie(), fileIndex: 0, fromStart: true)
        await c.settle()
        #expect(c.playRequests.last?.enhanceDialogue == "auto")
        #expect(c.tracks.dialogue == PlayDialogue(on: false, state: "off"))
        let audioIndex = c.audioIndex
        await c.chooseDialogue(true)
        await c.settle()
        #expect(c.playRequests.count == 2)
        #expect(c.playRequests.last?.enhanceDialogue == "on")
        #expect(c.playRequests.last?.replaceSession == Self.sid)
        #expect(c.playRequests.last?.audioIndex == (audioIndex >= 0 ? audioIndex : nil))
        await c.reload()
        await c.settle()
        #expect(c.playRequests.last?.enhanceDialogue == "on")
        await c.start(item: movie(), fileIndex: 0, fromStart: true)
        await c.settle()
        #expect(c.playRequests.last?.enhanceDialogue == "on")
        await c.chooseDialogue(false)
        await c.settle()
        #expect(c.playRequests.last?.enhanceDialogue == "off")
    }

    @Test func oldItemFailingDuringTrackSwitchIsIgnored() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("POST /api/play/9", body: try hlsResponse { $0.durationMs = 7_200_000 })
        let engine = FakeEngine()
        let c = try controller(m, engine)
        await c.start(item: movie(), fileIndex: 0, fromStart: true)
        await c.settle()
        engine.becomeReady()
        await c.settle()
        // the switch's /api/play is slow; the replaced item fails meanwhile
        let slow = try hlsResponse { $0.durationMs = 7_200_000 }
        server.respond { seen in
            seen.path == "/api/play/9" ? ((200, ["Content-Type": "application/json"], slow), 0.3) : nil
        }
        let switching = Task { await c.chooseAudio(2) }
        try await Task.sleep(for: .milliseconds(100))
        #expect(engine.log.last == "pause")
        engine.status = .failed
        engine.onChange?(.status)
        await switching.value
        await c.settle()
        #expect(plays(server) == 2) // the switch only, no extra reload
        #expect(c.playRequests.last?.audioIndex == 2)
        #expect(c.error == nil)
    }

    @Test func nextEpisodeFollowsSeriesOrder() {
        func ep(_ id: Int64, _ s: Int, _ e: Int) -> Episode {
            Episode(card: Card(id: id, kind: "episode", title: "E\(e)"), seasonNo: s, episodeNo: e)
        }
        let s1 = Season(id: 1, number: 1, title: "", episodes: [ep(12, 1, 2), ep(11, 1, 1)])
        let s2 = Season(id: 2, number: 2, title: "", episodes: [ep(21, 2, 1)])
        let specials = Season(id: 3, number: 0, title: "", episodes: [ep(1, 0, 1)])
        var series = ItemDetail(card: Card(id: 100, kind: "series", title: "Show"), seasons: [specials, s2, s1])
        #expect(VideoPlayerController.nextEpisode(after: 11, in: series)?.id == 12)
        #expect(VideoPlayerController.nextEpisode(after: 12, in: series)?.id == 21)
        #expect(VideoPlayerController.nextEpisode(after: 21, in: series)?.id == 1) // specials last
        #expect(VideoPlayerController.nextEpisode(after: 1, in: series) == nil)
        #expect(VideoPlayerController.nextEpisode(after: 11, in: nil) == nil)
        // a series' own «next» (where the profile is up to) is not where this episode goes on:
        // it can lie ahead by seasons (owner: S1E4 → «Следующая серия» played an S3 episode)
        series.next = ep(21, 2, 1)
        #expect(VideoPlayerController.nextEpisode(after: 11, in: series)?.id == 12)
        #expect(VideoPlayerController.nextEpisode(after: 12, in: series)?.id == 21)
    }

    /// Billions as the owner had it: S1E4 playing, the profile's progress in S3 —
    /// the next episode is S1E5, never the series' resume point.
    @Test func nextEpisodeIgnoresTheSeriesResumePoint() {
        func ep(_ id: Int64, _ s: Int, _ e: Int) -> Episode {
            Episode(card: Card(id: id, kind: "episode", title: "E\(e)"), seasonNo: s, episodeNo: e)
        }
        let seasons = (1...3).map { s in
            Season(id: Int64(s), number: s, title: "", episodes: (1...5).map { ep(Int64(s * 10 + $0), s, $0) })
        }
        var series = ItemDetail(card: Card(id: 100, kind: "series", title: "Billions"), seasons: seasons)
        series.next = ep(32, 3, 2)
        let next = VideoPlayerController.nextEpisode(after: 14, in: series)
        #expect(next?.id == 15 && next?.seasonNo == 1 && next?.episodeNo == 5)
        // the last episode of a season goes on to the next season's first
        #expect(VideoPlayerController.nextEpisode(after: 15, in: series)?.id == 21)
        // the last of the series: nothing, whatever the resume point says
        #expect(VideoPlayerController.nextEpisode(after: 35, in: series) == nil)
        // an episode the series does not list: nothing
        #expect(VideoPlayerController.nextEpisode(after: 999, in: series) == nil)
    }

    /// The controller's «next» (the up-next card, «Следующая серия») follows it as well.
    @Test func startingAnEpisodeOffersTheNextOneNotTheResumePoint() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("POST /api/play/9", body: try hlsResponse())
        let c = try controller(m, FakeEngine())
        let (item, listed) = episode()
        var series = listed
        // the profile is up to season 3, far ahead of this episode
        let resume = Episode(card: Card(id: 31, kind: "episode", title: "Three"), seasonNo: 3, episodeNo: 1)
        series.seasons.append(Season(id: 3, number: 3, title: "", episodes: [resume]))
        series.next = resume
        await c.start(item: item, fileIndex: 0, fromStart: true, series: series)
        await c.settle()
        #expect(c.next?.id == 8)
    }

    /// The lock screen's picture: the series' poster for an episode, kept for the next one, gone when the player closes.
    @Test func lockScreenShowsThePoster() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("POST /api/play/9", body: try hlsResponse())
        server.route("GET /api/images/show.jpg", body: try NowPlayingTests.png())
        let engine = FakeEngine()
        let c = try controller(m, engine)
        var (item, series) = episode()
        item.card.poster = "/api/images/still.jpg"
        series.card.poster = "/api/images/show.jpg"
        await c.start(item: item, fileIndex: 0, fromStart: true, series: series)
        await c.settle()
        engine.becomeReady()
        c.nowPlaying.update(title: "Show", subtitle: "One", duration: 1_300, elapsed: 5, rate: 0) // paused: no tick after it
        await c.nowPlaying.artwork.settle()
        let shown = MPNowPlayingInfoCenter.default().nowPlayingInfo
        #expect(shown?[MPMediaItemPropertyArtwork] != nil)
        #expect(shown?[MPMediaItemPropertyTitle] as? String == "Show")
        func asked(_ path: String) -> Int { server.requests.filter { $0.path == path }.count }
        #expect(asked("/api/images/show.jpg") == 1 && asked("/api/images/still.jpg") == 0)
        // the next episode: the same poster, not fetched again
        await c.start(item: item, fileIndex: 0, fromStart: true, series: series)
        await c.nowPlaying.artwork.settle()
        #expect(asked("/api/images/show.jpg") == 1 && c.nowPlaying.artwork.image != nil)
        c.close()
        await c.settle()
        #expect(c.nowPlaying.artwork.image == nil)
        #expect(MPNowPlayingInfoCenter.default().nowPlayingInfo == nil)
    }

    /// A series without a poster: the episode's own picture; offline: the saved cover, the server not asked.
    @Test func lockScreenPosterFallsBack() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        let api = try #require(m.api)
        server.route("GET /api/images/still.jpg", body: try NowPlayingTests.png())
        var (item, series) = episode()
        item.card.poster = "/api/images/still.jpg"
        series.card.poster = "/api/images/gone.jpg"
        let now = VideoNowPlaying()
        now.setArtwork(VideoPlayerController.artwork(item, series: series, offline: false), local: NoLocalMedia(), api: api)
        await now.artwork.settle()
        #expect(now.artwork.image != nil)
        now.clear()
        let file = FileManager.default.temporaryDirectory.appending(path: "cover-\(UUID().uuidString).png")
        try NowPlayingTests.png().write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let before = server.requests.count
        now.setArtwork(VideoPlayerController.artwork(item, series: series, offline: true), local: SavedAudio(covers: ["episode:7": file]), api: api)
        await now.artwork.settle()
        #expect(now.artwork.image != nil && server.requests.count == before)
        now.clear()
    }

    @Test func returningToAppEndsPictureInPicture() throws {
        #expect(PictureInPicture.endsOnReturn(pipActive: true, playerOpen: true))
        #expect(!PictureInPicture.endsOnReturn(pipActive: false, playerOpen: true))
        #expect(!PictureInPicture.endsOnReturn(pipActive: true, playerOpen: false))
        // the wiring: PiP reported active → coming back ends it, once
        let pip = PictureInPicture()
        var stops = 0
        pip.endPictureInPicture = { stops += 1 }
        pip.returnedToApp(playerOpen: true)
        #expect(stops == 0) // PiP not up: nothing to end
        let pipController = try #require(AVPictureInPictureController(playerLayer: AVPlayerLayer()))
        pip.pictureInPictureControllerWillStartPictureInPicture(pipController)
        pip.returnedToApp(playerOpen: false)
        #expect(stops == 0)
        pip.returnedToApp(playerOpen: true)
        #expect(stops == 1)
        pip.pictureInPictureControllerDidStopPictureInPicture(pipController)
        pip.returnedToApp(playerOpen: true)
        #expect(stops == 1)
    }

    @Test func completePlaylistSeeksByServerSegments() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("POST /api/play/9", body: try hlsResponse { $0.durationMs = 7_200_000; $0.hlsComplete = true })
        let engine = FakeEngine()
        let c = try controller(m, engine)
        await c.start(item: movie(), fileIndex: 0, fromStart: true)
        await c.settle()
        engine.becomeReady()
        await c.settle()
        #expect(c.response?.hlsComplete == true)
        // a VOD playlist is seekable to the end at once: that is not what the server has
        engine.seekableTimeRanges = [0...7200]
        engine.currentTime = 1
        c.tick()
        #expect(c.reachableEnd < 10)
        // the server has written 20 segments (120 s): 100 s is a plain seek, asked first
        server.route("PUT /api/hls/\(Self.sid)", body: Data(#"{"segments":20,"running":true,"paused":false}"#.utf8))
        await c.seek(to: 100)
        #expect(plays(server) == 1)
        #expect(engine.seeks.last == 100)
        #expect(server.requests.contains { $0.method == "PUT" && $0.path == "/api/hls/\(Self.sid)" })
        // far past it (and the 30 s slack): a new session there
        await c.seek(to: 3000)
        await c.settle()
        #expect(plays(server) == 2)
        #expect(c.playRequests.last?.replaceSession == Self.sid)
        #expect(c.playRequests.last?.startSec == 3000)
    }

    @Test func completePlaylistFailureAtTheEndEnds() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("POST /api/play/9", body: try hlsResponse { $0.durationMs = 60_000; $0.hlsComplete = true })
        let engine = FakeEngine()
        let c = try controller(m, engine)
        await c.start(item: movie(durationMs: 60_000), fileIndex: 0, fromStart: true)
        await c.settle()
        engine.becomeReady()
        await c.settle()
        engine.currentTime = 52
        c.tick()
        // a last sliver ffmpeg never wrote: the item fails 8 s before the end
        engine.status = .failed
        engine.onChange?(.status)
        await c.settle()
        #expect(plays(server) == 1) // no reload
        #expect(c.error == nil)
        #expect(c.isClosed) // the film ended (no next episode)
    }

    /// An episode (id 7, the progress route) of a series with one after it (id 8).
    private func episode() -> (ItemDetail, ItemDetail) {
        let item = ItemDetail(card: Card(id: 7, kind: "episode", title: "One"),
                              files: [MediaFile(id: 9, name: "s01e01.mkv", size: 1, durationMs: 1_300_000)])
        let eps = [Episode(card: Card(id: 7, kind: "episode", title: "One"), seasonNo: 1, episodeNo: 1),
                   Episode(card: Card(id: 8, kind: "episode", title: "Two"), seasonNo: 1, episodeNo: 2)]
        let series = ItemDetail(card: Card(id: 100, kind: "series", title: "Show"), seasons: [Season(id: 1, number: 1, title: "", episodes: eps)])
        return (item, series)
    }

    /// The pills use the file clock: an HLS session started mid-file adds its start.
    @Test func skipIntroOnTheFileClock() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("POST /api/play/9", body: try hlsResponse {
            $0.durationMs = 7_200_000
            $0.startSec = 50
            $0.segments = [PlaySegment(.intro, startSec: 60, endSec: 100)]
        })
        let engine = FakeEngine()
        let c = try controller(m, engine)
        await c.start(item: movie(), fileIndex: 0, fromStart: true)
        await c.settle()
        engine.becomeReady()
        await c.settle()
        engine.seekableTimeRanges = [0...120]
        engine.currentTime = 5 // file 55
        c.tick()
        #expect(c.skipPill(controlsShown: true) == nil)
        engine.currentTime = 11 // file 61
        c.tick()
        let pill = try #require(c.skipPill(controlsShown: false))
        #expect(pill == .skip(.intro, to: 100))
        c.activateSkip(pill)
        await c.settle()
        #expect(engine.seeks.last == 50) // 100 s of the file, 50 s into the stream
        #expect(engine.exactSeeks.last == true) // a keyframe before the end would stay inside it
        #expect(plays(server) == 1)
        c.tick()
        #expect(c.skipPill(controlsShown: true) == nil)
    }

    /// Now, to the whole second: ticks at k + 0.5 s differ by exactly that (the countdown adds them up).
    private func wholeSecond() -> Date { Date(timeIntervalSinceReferenceDate: Date().timeIntervalSinceReferenceDate.rounded()) }

    /// The 2 s an automatic skip waits, played: a tick a second.
    private func playOutTheWait(_ c: VideoPlayerController) {
        let t0 = wholeSecond()
        for k in 0...2 { c.tick(now: t0.addingTimeInterval(Double(k))) }
    }

    /// The track prefs of item 7 with the profile's «Пропускать сам» (nil: an older server says none).
    private func routeAutoSkip(_ server: FakeServer, _ autoSkip: String?) {
        let skip = autoSkip.map { #","autoSkip":\#($0)"# } ?? ""
        server.route("GET /api/items/7/track-prefs", body: Data(
            #"{"prefs":{"audioLangs":["ru"],"subMode":"off","subLangs":[],"subSize":"m","subBackground":"none","custom":true\#(skip)},"series":null,"offsets":{}}"#.utf8))
        server.route("PUT /api/me/playback-prefs/auto-skip", body: Data(#"{"audioLangs":["ru"],"subMode":"off"}"#.utf8))
    }

    private func autoSkipPuts(_ server: FakeServer) -> [[String: Any]] {
        server.requests.filter { $0.method == "PUT" && $0.path == "/api/me/playback-prefs/auto-skip" }.compactMap(\.json)
    }

    /// The background save (`rememberTask`) is not the player's `work`: wait for the PUTs.
    private func waitForAutoSkipPuts(_ server: FakeServer, _ count: Int) async throws {
        await eventually { autoSkipPuts(server).count >= count }
    }

    @Test func autoSkipFollowsTheProfileAndIsTakenBack() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        routeAutoSkip(server, #"{"recap":true,"intro":false,"credits":false}"#)
        server.route("POST /api/play/9", body: try hlsResponse {
            $0.durationMs = 7_200_000
            $0.segments = [PlaySegment(.recap, startSec: 0, endSec: 40), PlaySegment(.credits, startSec: 7100, endSec: 7200)]
        })
        let engine = FakeEngine()
        let c = try controller(m, engine)
        await c.start(item: movie(), fileIndex: 0, fromStart: true)
        await c.settle()
        #expect(c.autoSkip == AutoSkip(recap: true))
        // the menu has all three kinds for a file with segments, as the profile has them
        #expect(c.chrome.tracks.autoSkip == AutoSkip(recap: true))
        engine.seekableTimeRanges = [0...120]
        engine.becomeReady()
        await c.settle()
        engine.currentTime = 0.5
        playOutTheWait(c)
        await c.settle()
        #expect(engine.seeks.last == 40)
        #expect(c.skipNote()?.kind == .recap)
        c.undoSkip()
        await c.settle()
        #expect(engine.seeks.last == 0)
        #expect(engine.exactSeeks.suffix(2) == [true, true])
        #expect(c.skipNote() == nil)
        // taken back: it plays, and is not skipped again
        let seeks = engine.seeks.count
        engine.currentTime = 1
        playOutTheWait(c)
        await c.settle()
        #expect(engine.seeks.count == seeks)
        // the menu: only the kind that changed goes to the server
        c.setAutoSkip(.recap, false)
        c.setAutoSkip(.credits, true)
        #expect(c.autoSkip == AutoSkip(credits: true))
        try await waitForAutoSkipPuts(server, 2)
        let puts = autoSkipPuts(server)
        #expect(puts.count == 2)
        #expect(puts.first?.count == 1 && puts.first?["recap"] as? Bool == false)
        #expect(puts.last?.count == 1 && puts.last?["credits"] as? Bool == true)
        // nothing of it stays on this device
        #expect(defaults.object(forKey: "vault.player.autoSkipRecap") == nil)
    }

    /// An older server keeps no «Пропускать сам»: the menu works for this player only.
    @Test func olderServerKeepsTheChoiceInThePlayer() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        routeAutoSkip(server, nil)
        server.error("PUT /api/me/playback-prefs/auto-skip", status: 404, message: "Не найдено")
        server.route("POST /api/play/9", body: try hlsResponse {
            $0.durationMs = 7_200_000
            $0.segments = [PlaySegment(.intro, startSec: 60, endSec: 100)]
        })
        let c = try controller(m, FakeEngine())
        await c.start(item: movie(), fileIndex: 0, fromStart: true)
        await c.settle()
        #expect(c.autoSkip == AutoSkip())
        c.setAutoSkip(.intro, true)
        #expect(c.autoSkip == AutoSkip(intro: true))
        try await waitForAutoSkipPuts(server, 1)
        #expect(c.autoSkip == AutoSkip(intro: true)) // the refusal changes nothing here
    }

    /// What this device kept before the profile did moves to it once (the web does
    /// the same), unless the profile has chosen already.
    @Test func theDevicesOldChoiceMovesToTheProfileOnce() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        routeAutoSkip(server, #"{"recap":false,"intro":false,"credits":false}"#)
        server.route("POST /api/play/9", body: try hlsResponse { $0.durationMs = 7_200_000 })
        defaults.set(true, forKey: "vault.player.autoSkipRecap")
        let c = try controller(m, FakeEngine())
        await c.start(item: movie(), fileIndex: 0, fromStart: true)
        await c.settle()
        #expect(c.autoSkip == AutoSkip(recap: true))
        try await waitForAutoSkipPuts(server, 1)
        #expect(autoSkipPuts(server).count == 1 && autoSkipPuts(server).first?["recap"] as? Bool == true)
        await eventually { defaults.object(forKey: "vault.player.autoSkipRecap") == nil }
        #expect(defaults.object(forKey: "vault.player.autoSkipRecap") == nil)

        // a profile that has its own choice wins: the keys go without being sent
        routeAutoSkip(server, #"{"recap":false,"intro":true,"credits":false}"#)
        defaults.set(true, forKey: "vault.player.autoSkipRecap")
        let c2 = try controller(m, FakeEngine())
        await c2.start(item: movie(), fileIndex: 0, fromStart: true)
        await c2.settle()
        #expect(c2.autoSkip == AutoSkip(intro: true))
        #expect(defaults.object(forKey: "vault.player.autoSkipRecap") == nil)
        #expect(autoSkipPuts(server).count == 1)
    }

    /// The resume seek is under way while the clock still reads ≈0:00 inside
    /// a recap: «Пропускать сам» must not act on it and lose the place.
    @Test func resumeSeekOverARecapIsNotSkipped() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("POST /api/play/9", body: try hlsResponse {
            $0.durationMs = 7_200_000
            $0.segments = [PlaySegment(.recap, startSec: 0, endSec: 40)]
        })
        routeAutoSkip(server, #"{"recap":true,"intro":false,"credits":false}"#)
        let remote = ServerProgress(positionMs: 600_000, durationMs: 7_200_000, updatedAt: Date())
        server.route("GET /api/progress/7", body: try APIClient.encoder.encode(remote))
        let engine = FakeEngine()
        let c = try controller(m, engine)
        await c.start(item: movie(), fileIndex: 0, fromStart: false)
        await c.settle()
        #expect(c.startSec == 600)
        engine.duringSeek = {
            engine.currentTime = 0.2
            engine.rate = 1
            c.tick()
        }
        engine.becomeReady()
        await c.settle()
        engine.duringSeek = nil
        playOutTheWait(c)
        await c.settle()
        #expect(engine.seeks == [600])
        #expect(c.skipNote() == nil)
    }

    @Test func creditsOfAFilmSkipToItsEnd() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("POST /api/play/9", body: try hlsResponse {
            $0.durationMs = 7_200_000
            $0.hlsComplete = true
            $0.segments = [PlaySegment(.credits, startSec: 7100, endSec: 7200)]
        })
        let engine = FakeEngine()
        let c = try controller(m, engine)
        await c.start(item: movie(), fileIndex: 0, fromStart: true)
        await c.settle()
        engine.becomeReady()
        await c.settle()
        engine.currentTime = 7101
        c.tick()
        let pill = try #require(c.skipPill(controlsShown: false))
        #expect(pill == .skipCredits(to: 7200, endsFile: true))
        c.activateSkip(pill)
        await c.settle()
        #expect(c.isClosed) // as the end of the film does
    }

    @Test func nextEpisodeAtTheCreditsHoldsTheUpNextCard() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("POST /api/play/9", body: try hlsResponse {
            $0.durationMs = 1_300_000
            $0.segments = [PlaySegment(.credits, startSec: 1250, endSec: 1300)]
        })
        let engine = FakeEngine()
        let c = try controller(m, engine)
        let (item, series) = episode()
        await c.start(item: item, fileIndex: 0, fromStart: true, series: series)
        await c.settle()
        engine.becomeReady()
        await c.settle()
        // the last 30 s, inside the credits: the pill, not the card
        engine.currentTime = 1275
        c.tick()
        #expect(c.skipPill(controlsShown: false) == .next(fill: 0))
        #expect(!c.showsUpNext)
        // «Смотреть титры»: the card is back
        c.dismissCredits()
        #expect(c.skipPill(controlsShown: true) == nil)
        #expect(c.showsUpNext)
    }

    /// The series asked for while the player gets ready gives the title
    /// line and the next episode, as one handed over does.
    @Test func aSeriesOnItsWayGivesTheNextEpisode() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("POST /api/play/9", body: try hlsResponse { $0.durationMs = 1_300_000 })
        let c = try controller(m, FakeEngine())
        let (item, series) = episode()
        let given = try controller(m, FakeEngine())
        await given.start(item: item, fileIndex: 0, fromStart: true, series: series)
        await c.start(item: item, fileIndex: 0, fromStart: true, seriesLoad: Task { series })
        #expect(c.next != nil && c.next == given.next)
        #expect(c.title == given.title && c.subtitle == given.subtitle)
        #expect(c.upNext == given.upNext)
    }

    /// «Следующая серия» fills with the time the credits have played: a tick a
    /// second for ten seconds, then it plays; a seek inside them adds nothing.
    @Test func nextEpisodeCountdownPlaysIt() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("POST /api/play/9", body: try hlsResponse {
            $0.durationMs = 1_300_000
            $0.segments = [PlaySegment(.credits, startSec: 1250, endSec: 1300)]
        })
        server.error("GET /api/items/8", status: 404, message: "Не найдено")
        let engine = FakeEngine()
        let c = try controller(m, engine)
        let (item, series) = episode()
        await c.start(item: item, fileIndex: 0, fromStart: true, series: series)
        await c.settle()
        engine.becomeReady()
        await c.settle()
        let t0 = wholeSecond()
        func tick(_ file: Double, _ s: Double) {
            engine.currentTime = file
            c.tick(now: t0.addingTimeInterval(s))
        }
        tick(1251, 0)
        for k in 1...5 { tick(1251 + Double(k), Double(k)) }
        #expect(c.skipPill(controlsShown: false, now: t0.addingTimeInterval(5)) == .next(fill: 0.5))
        // +20 s inside the credits: the position moved, the fill did not
        tick(1276, 5.5)
        #expect(c.skipPill(controlsShown: false, now: t0.addingTimeInterval(5.5)) == .next(fill: 0.55))
        await c.settle()
        #expect(!server.requests.contains { $0.path == "/api/items/8" })
        for k in 6...10 { tick(1271 + Double(k), Double(k)) }
        await c.settle()
        #expect(server.requests.contains { $0.path == "/api/items/8" })
    }

    /// The item of the next episode is on its way: the old file's credits (its clock
    /// still reads them) show no pill, no card, and no tick acts on them.
    @Test func nothingStepsWhileTheNextEpisodeIsBeingOpened() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("POST /api/play/9", body: try hlsResponse {
            $0.durationMs = 1_300_000
            $0.segments = [PlaySegment(.credits, startSec: 1250, endSec: 1300)]
        })
        server.respond { seen in
            seen.path == "/api/items/8" ? ((404, [:], Data(#"{"error":"Не найдено"}"#.utf8)), 0.4) : nil
        }
        let engine = FakeEngine()
        let c = try controller(m, engine)
        let (item, series) = episode()
        await c.start(item: item, fileIndex: 0, fromStart: true, series: series)
        await c.settle()
        engine.becomeReady()
        await c.settle()
        let t0 = wholeSecond()
        engine.currentTime = 1251
        c.tick(now: t0)
        let pill = try #require(c.skipPill(controlsShown: false))
        c.activateSkip(pill)
        try await Task.sleep(for: .milliseconds(100))
        // the item request is held: the player has gone on, the file under it has not
        #expect(server.requests.filter { $0.path == "/api/items/8" }.count == 1)
        #expect(c.skipPill(controlsShown: true) == nil)
        #expect(!c.showsUpNext)
        #expect(c.chrome.tracks.autoSkip == nil)
        // a tick on the old clock does nothing (no second item request, no seek)
        let seeks = engine.seeks.count
        engine.currentTime = 1260
        for k in 1...12 { c.tick(now: t0.addingTimeInterval(Double(k))) }
        #expect(engine.seeks.count == seeks)
        #expect(server.requests.filter { $0.path == "/api/items/8" }.count == 1)
        await c.settle()
        // the request failed: the error shows, and a retry offers the old file's pills again
        #expect(c.error != nil)
    }

    /// With «Титры» on in the profile, the credits go on by themselves: to the
    /// next episode, or (a film, the last episode) they end it.
    @Test func autoCreditsGoOnToTheNextEpisodeOrEndTheFilm() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        routeAutoSkip(server, #"{"recap":false,"intro":false,"credits":true}"#)
        server.route("POST /api/play/9", body: try hlsResponse {
            $0.durationMs = 1_300_000
            $0.segments = [PlaySegment(.credits, startSec: 1250, endSec: 1300)]
        })
        server.error("GET /api/items/8", status: 404, message: "Не найдено")
        let engine = FakeEngine()
        let c = try controller(m, engine)
        let (item, series) = episode()
        await c.start(item: item, fileIndex: 0, fromStart: true, series: series)
        await c.settle()
        engine.becomeReady()
        await c.settle()
        engine.currentTime = 1250.5
        c.tick()
        await c.settle()
        #expect(!server.requests.contains { $0.path == "/api/items/8" })
        // not the 10 s countdown: the 2 s of an automatic skip
        playOutTheWait(c)
        await c.settle()
        #expect(server.requests.contains { $0.path == "/api/items/8" })
        c.close()

        // a film: no next episode, the credits end it
        let filmEngine = FakeEngine()
        let film = try controller(m, filmEngine)
        server.route("POST /api/play/9", body: try hlsResponse {
            $0.durationMs = 7_200_000
            $0.hlsComplete = true
            $0.segments = [PlaySegment(.credits, startSec: 7100, endSec: 7200)]
        })
        await film.start(item: movie(), fileIndex: 0, fromStart: true)
        await film.settle()
        filmEngine.becomeReady()
        await film.settle()
        filmEngine.currentTime = 7101
        playOutTheWait(film)
        await film.settle()
        #expect(film.isClosed)
    }

    /// A scene after the credits, or «Смотреть титры»: «Титры» on does not take the viewer away.
    @Test func autoCreditsLeaveASceneAndWatchCreditsAlone() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        routeAutoSkip(server, #"{"recap":false,"intro":false,"credits":true}"#)
        server.route("POST /api/play/9", body: try hlsResponse {
            $0.durationMs = 1_300_000
            $0.segments = [PlaySegment(.credits, startSec: 1200, endSec: 1250)] // 50 s of scene after
        })
        server.error("GET /api/items/8", status: 404, message: "Не найдено")
        let engine = FakeEngine()
        let c = try controller(m, engine)
        let (item, series) = episode()
        await c.start(item: item, fileIndex: 0, fromStart: true, series: series)
        await c.settle()
        engine.becomeReady()
        await c.settle()
        let t0 = wholeSecond()
        for k in 0...15 {
            engine.currentTime = 1201 + Double(k)
            c.tick(now: t0.addingTimeInterval(Double(k)))
        }
        await c.settle()
        #expect(c.skipPill(controlsShown: false) == .next(fill: nil))
        #expect(!server.requests.contains { $0.path == "/api/items/8" })
        c.dismissCredits()
        engine.currentTime = 1240
        c.tick(now: t0.addingTimeInterval(20))
        await c.settle()
        #expect(!server.requests.contains { $0.path == "/api/items/8" })
    }

    @Test func withoutSegmentsTheUpNextCardStays() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("POST /api/play/9", body: try hlsResponse { $0.durationMs = 1_300_000 })
        let engine = FakeEngine()
        let c = try controller(m, engine)
        let (item, series) = episode()
        await c.start(item: item, fileIndex: 0, fromStart: true, series: series)
        await c.settle()
        engine.becomeReady()
        await c.settle()
        engine.currentTime = 1280
        c.tick()
        #expect(c.skipPill(controlsShown: true) == nil)
        #expect(c.showsUpNext)
        #expect(c.chrome.tracks.hasAutoSkip == false)
    }

    @Test func decodeHlsComplete() throws {
        let complete = try APIClient.decoder.decode(PlayResponse.self, from: Data(#"{"mode":"transcode","url":"/api/hls/x/index.m3u8","hlsComplete":true}"#.utf8))
        #expect(complete.hlsComplete)
        let old = try APIClient.decoder.decode(PlayResponse.self, from: FakeServer.capture("play-hls"))
        #expect(!old.hlsComplete)
    }
}

// MARK: tracks that follow the profile (web trackMemory.test.tsx)

extension VideoPlayerControllerTests {
    private func episode() throws -> ItemDetail {
        let r = try APIClient.decoder.decode(PlayResponse.self, from: FakeServer.capture("play-hls"))
        return ItemDetail(card: Card(id: 7, kind: "episode", title: "Fixture Episode", year: 2021),
                          files: [MediaFile(id: 9, name: "e02.mkv", size: 1, durationMs: 7_200_000, audio: r.audio, subs: r.subtitles)])
    }

    private func routeTracks(_ server: FakeServer, _ json: String) throws {
        server.route("GET /api/items/7/track-prefs", body: Data(json.utf8))
        server.route("PUT /api/items/7/track-prefs", status: 204, body: Data())
        server.route("PUT /api/files/9/subtitle-offset", body: Data(#"{"offsetMs":-750}"#.utf8))
        server.route("POST /api/play/9", body: try hlsResponse())
        server.route("GET /api/subs/3/3.vtt", headers: ["Content-Type": "text/vtt"],
                     body: Data("WEBVTT\n\n00:00.500 --> 00:03.000\nHello\n".utf8))
    }

    @Test func profileLanguagesPickTheStartTracks() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        try routeTracks(server, #"{"prefs":{"audioLangs":["en"],"subMode":"always","subLangs":["ru"],"subSize":"m","subBackground":"none","custom":true},"series":null,"offsets":{"9":500}}"#)
        let c = try controller(m, FakeEngine())
        await c.start(item: try episode(), fileIndex: 0, fromStart: true)
        await c.settle()
        // English first: not the file's default (Russian)
        #expect(c.playRequests.first?.audioIndex == 2)
        #expect(c.subIndex == 3)
        #expect(c.subtitleOffsetMs == 500)
        #expect(c.tracks.subtitleOffsetMs == 500)
    }

    @Test func seriesVoiceWinsAndChoicesAreRemembered() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        try routeTracks(server, #"{"prefs":{"audioLangs":["en"],"subMode":"off","subLangs":[],"subSize":"m","subBackground":"none","custom":true},"series":{"audio":{"lang":"rus","title":""},"subtitle":null,"subtitlesOff":false},"offsets":{}}"#)
        let c = try controller(m, FakeEngine())
        await c.start(item: try episode(), fileIndex: 0, fromStart: true)
        await c.settle()
        // the series' Russian is the file's default: nothing to ask for
        #expect(c.playRequests.first?.audioIndex == nil)
        #expect(c.subIndex == -1)
        await c.chooseAudio(2)
        await c.chooseSubtitle(3)
        await c.settle()
        try await Task.sleep(for: .milliseconds(200))
        let puts = server.requests.filter { $0.method == "PUT" && $0.path == "/api/items/7/track-prefs" }.compactMap(\.json)
        #expect(puts.count == 2)
        #expect((puts.first?["audio"] as? [String: String]) == ["lang": "eng", "title": ""])
        #expect((puts.last?["subtitle"] as? [String: String]) == ["lang": "rus", "title": ""])
    }

    @Test func subtitleOffsetMovesTheCuesAndIsSaved() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        try routeTracks(server, #"{"prefs":{"audioLangs":["ru"],"subMode":"always","subLangs":["ru"],"subSize":"m","subBackground":"none","custom":true},"series":null,"offsets":{}}"#)
        let c = try controller(m, FakeEngine())
        c.offsetSaveDelay = .zero
        await c.start(item: try episode(), fileIndex: 0, fromStart: true)
        await c.settle()
        #expect(c.subIndex == 3)
        #expect(c.activeCueLines.isEmpty) // the cue starts at 0,5 s
        c.setSubtitleOffset(-760) // on the 0,25 s grid: −0,75 s
        #expect(c.subtitleOffsetMs == -750)
        #expect(c.activeCueLines == ["Hello"])
        await c.settleOffset()
        let put = server.requests.last { $0.method == "PUT" && $0.path == "/api/files/9/subtitle-offset" }
        #expect(put?.json?["offsetMs"] as? Int == -750)
    }
}

// MARK: the audio of each part (review M1/M2)

extension VideoPlayerControllerTests {
    private func twoParts(_ a1: [AudioTrack], _ a2: [AudioTrack], progress: Double = 0) -> ItemDetail {
        ItemDetail(card: Card(id: 7, kind: "movie", title: "Fixture Two", year: 2021, progress: progress),
                   files: [MediaFile(id: 9, name: "Film cd1.mkv", size: 1, durationMs: 3_600_000, audio: a1),
                           MediaFile(id: 10, name: "Film cd2.mkv", size: 1, durationMs: 3_600_000, audio: a2)])
    }

    private func routeParts(_ server: FakeServer, _ a1: [AudioTrack], _ a2: [AudioTrack]) throws {
        server.route("GET /api/items/7/track-prefs", body: Data(#"{"prefs":{"audioLangs":["ru"],"subMode":"off","subLangs":[],"subSize":"m","subBackground":"none","custom":true},"series":null,"offsets":{}}"#.utf8))
        server.route("POST /api/play/9", body: try hlsResponse { $0.audio = a1; $0.subtitles = [] })
        server.route("POST /api/play/10", body: try hlsResponse { $0.audio = a2; $0.subtitles = [] })
    }

    @Test func resumingInALaterPartPicksAmongItsOwnTracks() async throws {
        let a1 = [AudioTrack(index: 1, codec: "aac", lang: "eng", title: "", default: true), AudioTrack(index: 2, codec: "aac", lang: "rus", title: "")]
        let a2 = [AudioTrack(index: 1, codec: "aac", lang: "eng", title: "", default: true), AudioTrack(index: 3, codec: "aac", lang: "rus", title: "")]
        let server = FakeServer()
        let m = try await signedIn(server)
        try routeParts(server, a1, a2)
        let c = try controller(m, FakeEngine())
        // 75 % of two hours: an hour and a half, in cd2
        await c.start(item: twoParts(a1, a2, progress: 0.75), fileIndex: 0, fromStart: false)
        await c.settle()
        let play = try #require(server.requests.first { $0.method == "POST" && $0.path.hasPrefix("/api/play/") })
        #expect(play.path == "/api/play/10")
        #expect(c.playRequests.first?.audioIndex == 3)
    }

    @Test func theNextPartKeepsTheVoiceByTitle() async throws {
        let kubik = "Кубик в кубе"
        let a1 = [AudioTrack(index: 1, codec: "aac", lang: "und", title: kubik, default: true), AudioTrack(index: 2, codec: "aac", lang: "eng", title: "")]
        let a2 = [AudioTrack(index: 1, codec: "aac", lang: "und", title: "Другая"), AudioTrack(index: 2, codec: "aac", lang: "eng", title: "", default: true),
                  AudioTrack(index: 5, codec: "aac", lang: "und", title: kubik)]
        let server = FakeServer()
        let m = try await signedIn(server)
        try routeParts(server, a1, a2)
        let engine = FakeEngine()
        let c = try controller(m, engine)
        await c.start(item: twoParts(a1, a2), fileIndex: 0, fromStart: true)
        await c.settle()
        // part 1's default is the profile's Russian: nothing asked for
        #expect(c.playRequests.first?.audioIndex == nil)
        engine.becomeReady()
        await c.settle()
        engine.onChange?(.ended)
        await c.settle()
        #expect(c.playRequests.count == 2)
        #expect(c.playRequests.last?.audioIndex == 5)
    }
}

// MARK: «Семья» in the player

extension VideoPlayerControllerTests {
    private static let zeroProgress = Data(#"{"positionMs":0,"durationMs":0,"finished":false,"locator":"","fraction":0,"updatedAt":null}"#.utf8)
    private static let family = Data(#"""
    {"members":[
      {"userId":2,"name":"Alex","itemId":7,"positionMs":2040000,"durationMs":7200000,"fraction":0.28,"updatedAt":"2026-11-25T09:30:00Z"},
      {"userId":3,"name":"Sam","itemId":7,"finished":true,"fraction":1},
      {"userId":4,"name":"Kim","itemId":99,"positionMs":60000}]}
    """#.utf8)

    private func savedCopy(_ m: AppModel, _ engine: FakeEngine) throws -> VideoPlayerController {
        try controller(m, engine, local: OneLocalVideo(video: LocalVideo(parts: [URL(fileURLWithPath: "/tmp/vault-local/movie-7.mp4")],
                                                                         partDurationsMs: [7_200_000])))
    }

    /// Who is where in this very film: a profile that finished and one whose place is in another item are not offered.
    @Test func theMenuListsTheProfilesThatAreInThisFilm() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("GET /api/progress/7", body: Self.zeroProgress)
        server.route("GET /api/items/7/family", body: Self.family)
        let c = try savedCopy(m, FakeEngine())
        // a saved copy plays without the server, but the family is on it: an online player asks
        await c.start(item: movie(), fileIndex: 0, fromStart: false)
        await eventually { !c.familyPlaces.isEmpty }
        #expect(c.familyPlaces.map(\.name) == ["Alex"])
        #expect(c.chrome.tracks.family == [TracksModel.FamilyRow(id: 2, name: "Alex", place: "34:00")])
        #expect(c.chrome.tracks.familyBack == nil)
        c.close()
    }

    @Test func aKidsPlayerNeverAsks() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("GET /api/progress/7", body: Self.zeroProgress)
        server.route("GET /api/items/7/family", body: Self.family)
        var deps = try savedCopy(m, FakeEngine()).deps
        deps.isKid = true
        let c = VideoPlayerController(dependencies: deps, engine: FakeEngine())
        c.screenPollInterval = .seconds(3600)
        c.screenToastFor = .seconds(3600)
        await c.start(item: movie(), fileIndex: 0, fromStart: false)
        try await Task.sleep(for: .milliseconds(200))
        #expect(c.familyPlaces.isEmpty && !server.requests.contains { $0.path == "/api/items/7/family" })
        c.close()
    }

    /// A jump goes to their place and keeps this profile's own as what is saved; the way back goes to it.
    @Test func aJumpKeepsTheOwnPlaceUntilItPlaysOnAndTheWayBackReturns() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("GET /api/progress/7", body: Self.zeroProgress)
        server.route("GET /api/items/7/family", body: Self.family)
        let engine = FakeEngine()
        let c = try savedCopy(m, engine)
        await c.start(item: movie(), fileIndex: 0, fromStart: false)
        await eventually { !c.familyPlaces.isEmpty }
        engine.becomeReady()
        await c.settle()
        engine.currentTime = 600
        await c.seek(to: 600)
        await c.jumpToFamily(2)
        #expect(engine.seeks.last == 2040)
        #expect(c.familyBack == 600)
        #expect(c.chrome.tracks.familyBack == "10:00")
        // someone who is not listed: nothing happens
        await c.jumpToFamily(9)
        #expect(engine.seeks.last == 2040)
        // another seek ends the way back
        await c.seek(to: 100)
        #expect(c.familyBack == nil)
        // and the way back goes to where this profile was
        await c.seek(to: 600)
        await c.jumpToFamily(2)
        await c.returnFromFamily()
        #expect(engine.seeks.last == 600 && c.familyBack == nil)
        c.close()
    }

    /// A second jump keeps the way back to where this profile was before the first.
    @Test func aSecondJumpKeepsTheFirstWayBack() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("GET /api/progress/7", body: Self.zeroProgress)
        server.route("GET /api/items/7/family", body: Data(#"""
        {"members":[{"userId":2,"name":"Alex","itemId":7,"positionMs":2040000},{"userId":4,"name":"Kim","itemId":7,"positionMs":300000}]}
        """#.utf8))
        let engine = FakeEngine()
        let c = try savedCopy(m, engine)
        await c.start(item: movie(), fileIndex: 0, fromStart: false)
        await eventually { c.familyPlaces.count >= 2 }
        engine.becomeReady()
        await c.settle()
        engine.currentTime = 600
        await c.seek(to: 600)
        await c.jumpToFamily(2)
        await c.jumpToFamily(4)
        #expect(engine.seeks.last == 300)
        #expect(c.familyBack == 600)
        c.close()
    }

    // MARK: a saved copy offline: its kept segments, «Пропускать сам», the next saved episode

    /// The player as the app makes it while the server cannot be reached.
    private func offlineController(_ m: AppModel, _ engine: FakeEngine, local: LocalMedia) throws -> VideoPlayerController {
        var deps = try controller(m, engine, local: local).deps
        deps.isOffline = { true }
        return VideoPlayerController(dependencies: deps, engine: engine)
    }

    private func savedMovie(_ segments: [PlaySegment]) -> SavedVideos {
        SavedVideos(videos: [7: LocalVideo(parts: [URL(fileURLWithPath: "/tmp/vault-local/movie-7.mp4")], partDurationsMs: [7_200_000],
                                           fileIds: [9], segments: [segments])])
    }

    @Test func savedCopyOfflineShowsTheKeptSkipPills() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        let engine = FakeEngine()
        let c = try offlineController(m, engine, local: savedMovie([PlaySegment(.intro, startSec: 60, endSec: 100)]))
        await c.start(item: movie(), fileIndex: 0, fromStart: true)
        await c.settle()
        engine.becomeReady()
        await c.settle()
        engine.currentTime = 61
        c.tick()
        let pill = try #require(c.skipPill(controlsShown: false))
        #expect(pill == .skip(.intro, to: 100))
        c.activateSkip(pill)
        await c.settle()
        #expect(engine.seeks.last == 100)
        #expect(plays(server) == 0)
        #expect(server.requests.allSatisfy { !$0.path.hasPrefix("/api/files/") })
    }

    /// A saved copy played with the server there: the pills come with the
    /// segments fetched again (none were known at the download).
    @Test func savedCopyOnlineTakesSegmentsFoundLater() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("GET /api/progress/7", body: Data(#"{"positionMs":0,"durationMs":0,"finished":false,"locator":"","fraction":0,"updatedAt":null}"#.utf8))
        var local = savedMovie([])
        local.refreshed[7] = savedMovie([PlaySegment(.intro, startSec: 60, endSec: 100)]).videos[7]
        let engine = FakeEngine()
        let c = try controller(m, engine, local: local)
        await c.start(item: movie(), fileIndex: 0, fromStart: true)
        await c.settle()
        engine.becomeReady()
        await c.settle()
        await eventually { c.skips.hasSegments }
        engine.currentTime = 61
        c.tick()
        #expect(c.skipPill(controlsShown: false) == .skip(.intro, to: 100))
        #expect(plays(server) == 0)
    }

    /// «Пропускать сам» as the profile had it when last online, and a choice
    /// made offline sent with the next player opened online.
    @Test func autoSkipOfflineUsesTheLastKnownAndSendsAChoiceLater() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        routeAutoSkip(server, #"{"recap":false,"intro":true,"credits":false}"#)
        server.route("POST /api/play/9", body: try hlsResponse { $0.durationMs = 7_200_000 })
        let online = try controller(m, FakeEngine())
        await online.start(item: movie(), fileIndex: 0, fromStart: true)
        await online.settle()
        #expect(online.autoSkip == AutoSkip(intro: true))
        online.close()

        let engine = FakeEngine()
        let c = try offlineController(m, engine, local: savedMovie([PlaySegment(.intro, startSec: 60, endSec: 100)]))
        await c.start(item: movie(), fileIndex: 0, fromStart: true)
        await c.settle()
        #expect(c.autoSkip == AutoSkip(intro: true))
        engine.becomeReady()
        await c.settle()
        engine.currentTime = 61
        playOutTheWait(c)
        await c.settle()
        #expect(engine.seeks.last == 100) // skipped by itself, offline
        #expect(c.skipNote()?.kind == .intro)
        // a choice offline: kept here, nothing sent
        c.setAutoSkip(.credits, true)
        #expect(autoSkipPuts(server).isEmpty)
        c.close()
        let c2 = try offlineController(m, FakeEngine(), local: savedMovie([]))
        await c2.start(item: movie(), fileIndex: 0, fromStart: true)
        await c2.settle()
        #expect(c2.autoSkip == AutoSkip(intro: true, credits: true))
        c2.close()

        // online again: the profile still says intro only; the choice goes to it
        let c3 = try controller(m, FakeEngine())
        await c3.start(item: movie(), fileIndex: 0, fromStart: true)
        await c3.settle()
        #expect(c3.autoSkip == AutoSkip(intro: true, credits: true))
        try await waitForAutoSkipPuts(server, 1)
        let puts = autoSkipPuts(server)
        #expect(puts.count == 1 && puts.first?.count == 1 && puts.first?["credits"] as? Bool == true)
        await eventually { defaults.data(forKey: c3.autoSkipPendingKey) == nil }
        #expect(defaults.data(forKey: c3.autoSkipPendingKey) == nil)
    }

    /// A player opened offline and still open when the server comes back: a change made in it then reaches the
    /// profile at once and the choice kept from offline follows it, so the next player does not send the older one.
    @Test func autoSkipChangedOnlineAfterAnOfflineChoiceIsNotUndone() async throws {
        final class Net { var offline = true }
        let server = FakeServer()
        let m = try await signedIn(server)
        routeAutoSkip(server, #"{"recap":false,"intro":true,"credits":false}"#)
        server.route("POST /api/play/9", body: try hlsResponse { $0.durationMs = 7_200_000 })
        let online = try controller(m, FakeEngine())
        await online.start(item: movie(), fileIndex: 0, fromStart: true)
        await online.settle()
        online.close()

        let net = Net()
        let engine = FakeEngine()
        var deps = try controller(m, engine, local: savedMovie([])).deps
        deps.isOffline = { net.offline }
        let c = VideoPlayerController(dependencies: deps, engine: engine)
        await c.start(item: movie(), fileIndex: 0, fromStart: true)
        await c.settle()
        c.setAutoSkip(.credits, true) // offline: kept for later
        net.offline = false
        c.setAutoSkip(.intro, false) // the server is back: sent now
        try await waitForAutoSkipPuts(server, 1)
        #expect(autoSkipPuts(server).first?["intro"] as? Bool == false)
        c.close()

        // the profile now says no intro; the credits chosen offline are still to be sent
        routeAutoSkip(server, #"{"recap":false,"intro":false,"credits":false}"#)
        let c3 = try controller(m, FakeEngine())
        await c3.start(item: movie(), fileIndex: 0, fromStart: true)
        await c3.settle()
        #expect(c3.autoSkip == AutoSkip(credits: true))
        try await waitForAutoSkipPuts(server, 2)
        let puts = autoSkipPuts(server)
        #expect(puts.count == 2 && puts.last?.count == 1 && puts.last?["credits"] as? Bool == true)
    }

    /// Offline, the next saved episode: the credits pill and the card, then it plays from its saved copy.
    @Test func offlineNextSavedEpisodePlays() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        let (item, _) = episode()
        let nextItem = ItemDetail(card: Card(id: 8, kind: "episode", title: "Two"),
                                  files: [MediaFile(id: 10, name: "s01e02.mkv", size: 1, durationMs: 1_300_000)])
        let nextFile = URL(fileURLWithPath: "/tmp/vault-local/episode-8.mp4")
        let local = SavedVideos(
            videos: [7: LocalVideo(parts: [URL(fileURLWithPath: "/tmp/vault-local/episode-7.mp4")], partDurationsMs: [1_300_000],
                                   fileIds: [9], segments: [[PlaySegment(.credits, startSec: 1250, endSec: 1300)]]),
                     8: LocalVideo(parts: [nextFile], partDurationsMs: [1_300_000], fileIds: [10], segments: [[]])],
            items: [8: nextItem],
            nexts: [7: Episode(card: Card(id: 8, kind: "episode", title: "Two"), seasonNo: 1, episodeNo: 2)])
        let engine = FakeEngine()
        let c = try offlineController(m, engine, local: local)
        await c.start(item: item, fileIndex: 0, fromStart: true)
        await c.settle()
        #expect(c.upNext?.title == "Two")
        engine.becomeReady()
        await c.settle()
        engine.currentTime = 1275
        c.tick()
        let pill = try #require(c.skipPill(controlsShown: false))
        #expect(pill == .next(fill: 0))
        // after the credits: the card, as online
        c.dismissCredits()
        #expect(c.showsUpNext)
        await c.playNext()
        await c.settle()
        #expect(engine.loaded.last == nextFile)
        #expect(c.item?.id == 8)
        #expect(server.requests.allSatisfy { $0.path != "/api/items/8" })
    }

    /// The next episode not saved (or the last one): no card, the credits only skip.
    @Test func offlineNoSavedNextEpisodeNoCard() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        let (item, series) = episode()
        let local = SavedVideos(videos: [7: LocalVideo(parts: [URL(fileURLWithPath: "/tmp/vault-local/episode-7.mp4")], partDurationsMs: [1_300_000],
                                                       fileIds: [9], segments: [[PlaySegment(.credits, startSec: 1250, endSec: 1290)]])])
        let engine = FakeEngine()
        let c = try offlineController(m, engine, local: local)
        // even with the series at hand (from before): offline only a saved episode is next
        await c.start(item: item, fileIndex: 0, fromStart: true, series: series)
        await c.settle()
        #expect(c.upNext == nil)
        engine.becomeReady()
        await c.settle()
        engine.currentTime = 1275
        c.tick()
        #expect(c.skipPill(controlsShown: false) == .skipCredits(to: 1290, endsFile: false))
        #expect(!c.showsUpNext)
    }
}

// MARK: the next episode keeps the sound and the subtitles

extension VideoPlayerControllerTests {
    /// Two Russian voices (the file's default first), the original, and three subtitle tracks.
    private static let voices = [
        AudioTrack(index: 1, codec: "ac3", lang: "rus", title: "Многоголосый (Studio A) AC3 5.1 @ 384 kbps", default: true),
        AudioTrack(index: 2, codec: "ac3", lang: "rus", title: "Многоголосый (Studio B) AC3 5.1 @ 384 kbps"),
        AudioTrack(index: 3, codec: "ac3", lang: "eng", title: "Оригинал AC3 5.1 @ 384 kbps"),
    ]
    private static let captions = [
        SubTrack(index: 4, codec: "subrip", lang: "rus", title: "Полные", default: true, url: "/api/subs/9/4.vtt"),
        SubTrack(index: 5, codec: "subrip", lang: "rus", title: "Форсированные", forced: true, url: "/api/subs/9/5.vtt"),
        SubTrack(index: 6, codec: "subrip", lang: "eng", title: "Full (SDH)", url: "/api/subs/9/6.vtt"),
    ]
    /// The profile keeps the household's defaults: Russian, then English; subtitles off.
    private static let household = #""prefs":{"audioLangs":["ru","en"],"subMode":"off","subLangs":["ru","en"],"subSize":"m","subBackground":"none","custom":false}"#

    private func seriesEpisode(_ id: Int64, file: Int64) -> ItemDetail {
        ItemDetail(card: Card(id: id, kind: "episode", title: "Episode \(id)", seriesId: 3),
                   files: [MediaFile(id: file, name: "e\(id).mkv", size: 1, durationMs: 1_300_000, audio: Self.voices, subs: Self.captions)])
    }

    private var show: ItemDetail {
        ItemDetail(card: Card(id: 3, kind: "series", title: "Show"),
                   seasons: [Season(id: 30, number: 1, title: "", episodes: [
                       Episode(card: Card(id: 7, kind: "episode", title: "Episode 7", seriesId: 3), seasonNo: 1, episodeNo: 1),
                       Episode(card: Card(id: 8, kind: "episode", title: "Episode 8", seriesId: 3), seasonNo: 1, episodeNo: 2),
                   ])])
    }

    private func routeShow(_ server: FakeServer, second: String) throws {
        server.route("GET /api/items/7/track-prefs", body: Data(#"{\#(Self.household),"series":null,"offsets":{}}"#.utf8))
        server.route("PUT /api/items/7/track-prefs", status: 204, body: Data())
        server.route("PUT /api/progress/8", status: 204, body: Data())
        server.route("GET /api/items/8", body: try APIClient.encoder.encode(seriesEpisode(8, file: 10)))
        server.route("GET /api/items/8/track-prefs", status: second.isEmpty ? 500 : 200, body: Data(second.utf8))
        for (file, path) in [(9, "9"), (10, "10")] {
            server.route("POST /api/play/\(file)", body: try played(audio: 1))
            for sub in 4...6 {
                server.route("GET /api/subs/\(path)/\(sub).vtt", headers: ["Content-Type": "text/vtt"],
                             body: Data("WEBVTT\n\n00:00.500 --> 00:03.000\nHello\n".utf8))
            }
        }
    }

    private func played(audio: Int) throws -> Data {
        try hlsResponse {
            $0.durationMs = 1_300_000
            $0.audio = Self.voices
            $0.subtitles = Self.captions
            $0.audioIndex = audio
            $0.segments = [PlaySegment(.credits, startSec: 1250, endSec: 1300)]
        }
    }

    /// Chooses the voice `audio` and the subtitles `sub` in the first episode.
    private func chosen(_ server: FakeServer, _ engine: FakeEngine, audio: Int, sub: Int) async throws -> VideoPlayerController {
        let m = try await signedIn(server)
        let c = try controller(m, engine)
        await c.start(item: seriesEpisode(7, file: 9), fileIndex: 0, fromStart: true, series: show)
        await c.settle()
        engine.becomeReady()
        await c.settle()
        server.route("POST /api/play/9", body: try played(audio: audio))
        await c.chooseAudio(audio)
        await c.settle()
        await c.chooseSubtitle(sub)
        await c.settle()
        return c
    }

    private static let englishRemembered = #"{\#(household),"series":{"audio":{"lang":"eng","title":"Оригинал AC3 5.1 @ 384 kbps"},"subtitle":{"lang":"eng","title":"Full (SDH)"},"subtitlesOff":false},"offsets":{}}"#

    @Test(arguments: [false, true])
    func theNextEpisodeKeepsTheSoundAndTheSubtitles(automatic: Bool) async throws {
        let server = FakeServer()
        try routeShow(server, second: Self.englishRemembered)
        let engine = FakeEngine()
        let c = try await chosen(server, engine, audio: 3, sub: 6)
        if automatic {
            engine.becomeReady()
            await c.settle()
            engine.onChange?(.ended)
        } else {
            await c.playNext()
        }
        await c.settle()
        #expect(c.item?.id == 8)
        #expect(c.playRequests.last?.audioIndex == 3)
        #expect(c.subIndex == 6)
        // the choices were sent before the next episode asked what was chosen
        let order = server.requests.filter { $0.path.hasSuffix("/track-prefs") }.map { "\($0.method) \($0.path)" }
        #expect(order.suffix(3) == ["PUT /api/items/7/track-prefs", "PUT /api/items/7/track-prefs", "GET /api/items/8/track-prefs"])
    }

    /// The server does not answer for the second episode: what was chosen is not lost, the second voice of a language too.
    @Test func aFailedAskKeepsTheLastChoice() async throws {
        let server = FakeServer()
        try routeShow(server, second: "")
        let c = try await chosen(server, FakeEngine(), audio: 2, sub: 6)
        await c.playNext()
        await c.settle()
        #expect(c.item?.id == 8)
        #expect(c.playRequests.last?.audioIndex == 2)
        #expect(c.subIndex == 6)
    }

    private func savedShow() throws -> SavedVideos {
        let files = [7: "/tmp/vault-local/episode-7.mp4", 8: "/tmp/vault-local/episode-8.mp4"]
        return SavedVideos(
            videos: [7: LocalVideo(parts: [URL(fileURLWithPath: files[7]!)], partDurationsMs: [1_300_000], fileIds: [9]),
                     8: LocalVideo(parts: [URL(fileURLWithPath: files[8]!)], partDurationsMs: [1_300_000], fileIds: [10])],
            items: [8: seriesEpisode(8, file: 10)],
            nexts: [7: Episode(card: Card(id: 8, kind: "episode", title: "Episode 8", seriesId: 3), seasonNo: 1, episodeNo: 2)])
    }

    /// A saved copy's own tracks: the voices by their names, the subtitles by their languages alone.
    private func savedEngine() -> FakeEngine {
        let engine = FakeEngine()
        engine.audibleNames = [Self.voices[0].title, Self.voices[2].title]
        engine.audibleLangs = ["ru", "en"]
        engine.legibleNames = ["Russian", "Russian (forced)", "English"]
        engine.legibleLangs = ["ru", "ru", "en"]
        return engine
    }

    @Test(arguments: [false, true])
    func aSavedNextEpisodeKeepsTheSoundAndTheSubtitles(automatic: Bool) async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        let engine = savedEngine()
        let c = try offlineController(m, engine, local: savedShow())
        await c.start(item: seriesEpisode(7, file: 9), fileIndex: 0, fromStart: true)
        await c.settle()
        engine.becomeReady()
        await c.settle()
        await c.chooseAudio(1)
        await c.chooseSubtitle(2)
        engine.selections = []
        if automatic {
            engine.onChange?(.ended)
        } else {
            await c.playNext()
        }
        await c.settle()
        engine.becomeReady()
        await c.settle()
        #expect(c.item?.id == 8)
        #expect(engine.selections.last { $0.hasPrefix("audio ") } == "audio \(Self.voices[2].title)")
        #expect(engine.selections.last == "subs English")
        #expect(c.localAudioIndex == 1 && c.subIndex == 2)
    }

    /// The choice made in a stream is what a saved next episode plays with, and «off» stays off.
    @Test func aStreamedChoiceCarriesToASavedEpisodeAndOffStaysOff() async throws {
        let server = FakeServer()
        try routeShow(server, second: "")
        let m = try await signedIn(server)
        let engine = savedEngine()
        let local = SavedVideos(videos: [8: LocalVideo(parts: [URL(fileURLWithPath: "/tmp/vault-local/episode-8.mp4")],
                                                       partDurationsMs: [1_300_000], fileIds: [10])])
        let c = try controller(m, engine, local: local)
        await c.start(item: seriesEpisode(7, file: 9), fileIndex: 0, fromStart: true, series: show)
        await c.settle()
        server.route("POST /api/play/9", body: try played(audio: 3))
        await c.chooseAudio(3)
        await c.chooseSubtitle(6)
        await c.chooseSubtitle(-1)
        await c.settle()
        await c.playNext()
        await c.settle()
        engine.becomeReady()
        await c.settle()
        #expect(c.localAudioIndex == 1)
        #expect(c.subIndex == -1)
    }
}
