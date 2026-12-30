import AVFoundation
import Foundation
import Synchronization
import Observation
import Testing
import VaultCore
@testable import VaultUI

/// A scripted queue player: tests set the clock and finish items.
@MainActor
final class FakeAudioEngine: AudioEngine {
    var currentTime: Double = 0
    var itemDuration: Double = .nan
    var status: PlayerEngineStatus = .unknown
    var rate: Float = 0
    var defaultRate: Float = 1
    var volume: Float = 1
    var spectral = false
    var isBuffering = false
    var onChange: (@MainActor (AudioEngineEvent) -> Void)?
    /// A fake has no AVPlayer for the AirPlay picker.
    var avPlayer: AVPlayer? { nil }

    /// The current item first, then the pre-enqueued ones.
    var items: [URL] = []
    /// Every URL handed over (loads and enqueues), in order.
    var loaded: [URL] = []
    var seeks: [Double] = []
    var log: [String] = []
    /// «Выравнивание громкости»: the gain asked for each URL.
    var gains: [URL: Float] = [:]

    func setGain(_ gain: Float, for url: URL) { gains[url] = gain }

    var upcomingCount: Int { max(0, items.count - 1) }

    func replace(with url: URL, startAt: Double) {
        items = [url]
        loaded.append(url)
        currentTime = startAt
        status = .unknown
        log.append(startAt > 0 ? "load @\(Int(startAt))" : "load")
    }

    func enqueue(_ url: URL) {
        items.append(url)
        loaded.append(url)
        log.append("enqueue")
    }

    func removeUpcoming() {
        items = Array(items.prefix(1))
        log.append("dequeue")
    }

    func play() {
        rate = defaultRate
        log.append("play")
    }

    func pause() {
        rate = 0
        log.append("pause")
    }

    func seek(to seconds: Double) async {
        seeks.append(seconds)
        currentTime = seconds
        log.append("seek \(Int(seconds.rounded()))")
    }

    func unload() {
        items = []
        rate = 0
        log.append("unload")
    }

    /// The current item played to its end: the next pre-enqueued one goes on.
    func finishCurrent() {
        currentTime = 0
        if items.count > 1 {
            items.removeFirst()
            onChange?(.advanced)
        } else {
            items = []
            onChange?(.ended)
        }
    }

    func becomeReady() {
        status = .readyToPlay
        onChange?(.status)
    }

    func fail() {
        status = .failed
        onChange?(.status)
    }
}

/// Saved files for the local-source tests.
struct SavedAudio: LocalMedia {
    var tracks: [Int64: URL] = [:]
    var covers: [String: URL] = [:]
    func localAudio(trackId: Int64) async -> URL? { tracks[trackId] }
    func localCover(key: String) async -> URL? { covers[key] }
}

/// Saved files that can go away while a queue made with them is playing.
@MainActor final class GoneAudio: LocalMedia {
    var tracks: [Int64: URL]
    init(_ tracks: [Int64: URL]) { self.tracks = tracks }
    func localAudio(trackId: Int64) async -> URL? { tracks[trackId] }
}

/// Saved files whose lookup for a queue waits until it is let go.
@MainActor final class HeldAudio: LocalMedia {
    private var waiting: [Int64: CheckedContinuation<Void, Never>] = [:]
    func localAudio(trackId: Int64) async -> URL? { nil }
    func localAudio(trackIds: [Int64]) async -> [Int64: URL] {
        await withCheckedContinuation { waiting[trackIds[0]] = $0 }
        return [:]
    }
    /// Once the lookup of the queue that begins with `first` has come.
    func came(_ first: Int64) async throws {
        let end = ContinuousClock.now + .seconds(10)
        while waiting[first] == nil {
            try #require(ContinuousClock.now < end, "the saved files of track \(first) were not asked for")
            await Task.yield()
        }
    }
    func letGo(_ first: Int64) { waiting.removeValue(forKey: first)?.resume() }
}

func query(_ url: URL?, _ name: String) -> String? {
    url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == name }?.value }
}

@MainActor
@Suite(.serialized, .mediaCenter) struct AudioPlayerTests {
    init() { AudioPlayer.freshRetryDelay = 0 }
    private let defaults = UserDefaults(suiteName: UUID().uuidString)!
    private let support = FileManager.default.temporaryDirectory.appending(path: "vault-tests-\(UUID().uuidString)")

    /// A signed-in model on a fake server with the audio routes.
    func signedIn(_ server: FakeServer) async throws -> AppModel {
        let m = AppModel(defaults: defaults, tokens: MemoryTokenStore(), session: FakeServer.session(),
                         plainSession: FakeServer.session(), supportDirectory: support)
        await m.connect(address: server.base)
        let profiles = try APIClient.decoder.decode([ProfileSummary].self, from: FakeServer.capture("profiles"))
        let admin = try #require(profiles.first { $0.hasPassword })
        await m.signIn(admin, password: "fixture-admin", deviceName: "iPhone")
        #expect(m.phase == .main)
        server.route("POST /api/auth/media-key", body: Data(#"{"key":"mk-test","expiresAt":"2099-01-01T00:00:00Z"}"#.utf8))
        // a direct file answers the Range probe with 206 and no transcode header
        for id in 10...12 { server.route("GET /api/tracks/\(id)/stream", status: 206, headers: ["Accept-Ranges": "bytes"], body: Data("ab".utf8)) }
        for id in [12, 13, 21, 22] { server.route("GET /api/audio/\(id)", status: 206, headers: ["Accept-Ranges": "bytes"], body: Data("ab".utf8)) }
        return m
    }

    func album() throws -> [TrackDTO] {
        try APIClient.decoder.decode(AlbumDetail.self, from: FakeServer.capture("album")).tracks
    }

    func player(_ m: AppModel, _ engine: FakeAudioEngine, local: LocalMedia = NoLocalMedia()) -> AudioPlayer {
        m.audio.makeEngine = { engine }
        m.localMedia = local
        return m.audio
    }

    func play(_ m: AppModel, _ tracks: [TrackDTO], at index: Int = 0, shuffle: Bool = false) async {
        m.perform(.playAudio(AudioRequest(.tracks(tracks, startIndex: index), shuffle: shuffle)))
        await m.audioTask?.value
        await m.audio.settle()
    }

    /// A 2-part book: 3600 s + 1800 s, a chapter per part plus one inside part 1.
    static func book() -> BookDetail {
        BookDetail(card: Card(id: 30, kind: "audiobook", title: "Book"), kind: "audiobook", authors: ["Author"],
                   files: [BookFile(id: 21, format: "M4B", size: 1, durationMs: 3_600_000),
                           BookFile(id: 22, format: "M4B", size: 1, durationMs: 1_800_000)],
                   durationMs: 5_400_000,
                   chapters: [BookChapter(idx: 0, title: "One", fileId: 21, startMs: 0, endMs: 1_800_000),
                              BookChapter(idx: 1, title: "Two", fileId: 21, startMs: 1_800_000, endMs: 3_600_000),
                              BookChapter(idx: 2, title: "Three", fileId: 22, startMs: 3_600_000, endMs: 5_400_000)])
    }

    func playBook(_ m: AppModel, _ server: FakeServer, fromMs: Int64?) async throws {
        server.route("GET /api/books/30", body: try APIClient.encoder.encode(Self.book()))
        m.perform(.playAudio(AudioRequest(.audiobook(bookId: 30, fromMs: fromMs))))
        await m.audioTask?.value
        await m.audio.settle()
    }

    // MARK: the mini player

    /// The tab bar's accessory draws no progress line: a tick of the clock does not invalidate what it read.
    @Test func theMiniPlayerWithoutProgressIgnoresTheClock() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        let engine = FakeAudioEngine()
        let p = player(m, engine)
        try await playBook(m, server, fromMs: 1000)
        engine.status = .readyToPlay
        p.tick()
        let changed = Mutex(false)
        let state = withObservationTracking { MiniPlayerState(p, clock: false) } onChange: { changed.withLock { $0 = true } }
        #expect(state?.subtitle == "One" && state?.progress == 0)
        engine.currentTime += 1
        p.tick()
        #expect(p.time == 2)
        #expect(!changed.withLock { $0 })
        // with a progress line the clock is read
        let drawn = withObservationTracking { MiniPlayerState(p) } onChange: { changed.withLock { $0 = true } }
        #expect((drawn?.progress ?? 0) > 0)
        engine.currentTime += 1
        p.tick()
        #expect(changed.withLock { $0 })
    }

    // MARK: transcoded streams

    @Test func transcodedSeekUsesT() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        let engine = FakeAudioEngine()
        let p = player(m, engine)
        var t = try album()[0]
        t.cue = true // a slice of a CUE image: always transcoded
        t.durationMs = 300_000
        await play(m, [t])
        #expect(engine.loaded.count == 1)
        #expect(query(engine.loaded.first, "mk") == "mk-test")
        #expect(query(engine.loaded.first, "accept") == "aac,alac,mp3,flac")
        #expect(query(engine.loaded.first, "t") == nil)
        #expect(query(engine.loaded.first, "maxBitRate") == nil)
        engine.becomeReady()
        await p.seek(to: 95)
        // the item is replaced by one that starts at 95 s; the clock counts from there
        #expect(engine.loaded.count == 2)
        #expect(query(engine.loaded.last, "t") == "95")
        #expect(engine.seeks.isEmpty)
        #expect(p.time == 95)
        engine.currentTime = 2
        p.tick()
        #expect(p.time == 97)
        // no Range probe for a CUE slice
        #expect(!server.requests.contains { $0.path == "/api/tracks/\(t.id)/stream" })
    }

    @Test func transcodedDurationFromDTO() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        let engine = FakeAudioEngine()
        engine.itemDuration = .nan // a transcode has no length of its own
        let p = player(m, engine)
        var t = try album()[0]
        t.durationMs = 245_000
        server.route("GET /api/tracks/\(t.id)/stream", headers: ["X-Vault-Transcode": "1", "Accept-Ranges": "none"], body: Data("ab".utf8))
        await play(m, [t])
        engine.becomeReady()
        p.tick()
        #expect(p.duration == 245)
        #expect(p.currentIsTranscoded)
        #expect(!p.currentIsLossy) // a transcode at home (APE → FLAC) stays lossless
    }

    @Test func directTrackSeeksInPlace() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        let engine = FakeAudioEngine()
        let p = player(m, engine)
        var t = try album()[0]
        t.durationMs = 300_000
        await play(m, [t])
        engine.becomeReady()
        await p.seek(to: 95)
        #expect(engine.loaded.count == 1)
        #expect(engine.seeks == [95])
        #expect(p.time == 95)
        #expect(!p.currentIsTranscoded)
    }

    // MARK: gapless

    @Test func directTracksArePreEnqueued() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        let engine = FakeAudioEngine()
        let p = player(m, engine)
        let tracks = try album()
        await play(m, tracks)
        // the next direct track waits in the queue player: no gap at the change
        #expect(engine.items.count == 2)
        #expect(engine.items[1].path(percentEncoded: false) == "/api/tracks/\(tracks[1].id)/stream")
        #expect(engine.log.prefix(3) == ["load", "play", "enqueue"])
        engine.finishCurrent()
        await p.settle()
        #expect(p.queue.index == 1)
        #expect(p.time == 0)
        #expect(engine.items.count == 2)
        #expect(engine.items[1].path(percentEncoded: false) == "/api/tracks/\(tracks[2].id)/stream")
        engine.finishCurrent()
        await p.settle()
        #expect(p.queue.index == 2)
        #expect(engine.items.count == 1) // the end of the queue (repeat off)
        engine.finishCurrent()
        await p.settle()
        #expect(!p.isPlaying)
        #expect(p.queue.index == 2)
    }

    // MARK: a choice still looking for its saved files

    @Test func theLaterTapWinsWhicheverLookupEndsFirst() async throws {
        let m = try await signedIn(FakeServer())
        let held = HeldAudio()
        let p = player(m, FakeAudioEngine(), local: held)
        p.dependencies = m.makeAudioDependencies()
        let t = try album()
        let first = Task { await p.play(tracks: [t[0]], startAt: 0, shuffle: false) }
        try await held.came(t[0].id)
        let second = Task { await p.play(tracks: [t[1]], startAt: 0, shuffle: false) }
        try await held.came(t[1].id)
        held.letGo(t[1].id)
        await second.value
        held.letGo(t[0].id)
        await first.value
        await p.settle()
        #expect(p.currentTrack?.id == t[1].id)
    }

    @Test func nextDuringTheLookupDoesNotDropTheNewQueue() async throws {
        let m = try await signedIn(FakeServer())
        let held = HeldAudio()
        let p = player(m, FakeAudioEngine(), local: held)
        p.dependencies = m.makeAudioDependencies()
        let t = try album()
        let old = Task { await p.play(tracks: [t[0], t[1]], startAt: 0, shuffle: false) }
        try await held.came(t[0].id)
        held.letGo(t[0].id)
        await old.value
        let new = Task { await p.play(tracks: [t[2]], startAt: 0, shuffle: false) }
        try await held.came(t[2].id)
        await p.next()
        #expect(p.currentTrack?.id == t[1].id)
        held.letGo(t[2].id)
        await new.value
        await p.settle()
        #expect(p.currentTrack?.id == t[2].id)
    }

    @Test func aFilmOpenedDuringTheLookupIsNotPlayedOver() async throws {
        let m = try await signedIn(FakeServer())
        let held = HeldAudio()
        let engine = FakeAudioEngine()
        let p = player(m, engine, local: held)
        p.dependencies = m.makeAudioDependencies()
        let t = try album()
        let music = Task { await p.play(tracks: [t[0]], startAt: 0, shuffle: false) }
        try await held.came(t[0].id)
        p.yieldSession()
        held.letGo(t[0].id)
        await music.value
        await p.settle()
        #expect(!p.isPlaying)
        #expect(engine.loaded.isEmpty)
    }

    // MARK: volume leveling

    /// Each item gets its own gain before it is handed over, the enqueued
    /// one too (gapless keeps each level); an album in order levels by
    /// album under «Авто», shuffled by track; never above 1.
    @Test func levelingGainsPerItem() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        let engine = FakeAudioEngine()
        let p = player(m, engine)
        var tracks = try album()
        #expect(Set(tracks.map(\.albumId)).count == 1)
        tracks[0].gainTrackDb = -10
        tracks[0].gainAlbumDb = -12
        tracks[1].gainTrackDb = -14
        tracks[1].gainAlbumDb = -12
        tracks[2].gainTrackDb = 3 // a quiet track: the mix cannot raise it
        await play(m, tracks)
        #expect(p.leveling == .auto)
        let first = try #require(engine.items.first), second = try #require(engine.items.last)
        // an album in order: the album gain (-12 + 4 = -8 dB) for both
        #expect(abs(Double(engine.gains[first] ?? 1) - pow(10, -8.0 / 20)) < 1e-5)
        #expect(abs(Double(engine.gains[second] ?? 1) - pow(10, -8.0 / 20)) < 1e-5)
        // «По треку»: the playing and the enqueued item follow at once
        p.setLeveling(.track)
        #expect(VolumeLeveling.load(m.defaults) == .track)
        #expect(abs(Double(engine.gains[first] ?? 1) - pow(10, -6.0 / 20)) < 1e-5)
        #expect(abs(Double(engine.gains[second] ?? 1) - pow(10, -10.0 / 20)) < 1e-5)
        engine.finishCurrent()
        await p.settle()
        let third = try #require(engine.items.last)
        #expect(engine.gains[third] == 1)
        // «Выкл»: unity
        p.setLeveling(.off)
        #expect(engine.gains[third] == 1)
        #expect(engine.gains[second] == 1)
    }

    @Test func transcodedTrackIsNotPreEnqueued() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        let engine = FakeAudioEngine()
        let p = player(m, engine)
        var tracks = try album()
        tracks[1].cue = true
        await play(m, tracks)
        #expect(engine.items.count == 1)
        // its turn comes: it is loaded then
        engine.finishCurrent()
        await p.settle()
        #expect(p.queue.index == 1)
        #expect(engine.loaded.count == 2)
        #expect(engine.items.first?.path(percentEncoded: false) == "/api/tracks/\(tracks[1].id)/stream")
        #expect(engine.log.last == "play")
    }

    @Test func localFileWinsOverStream() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        let engine = FakeAudioEngine()
        let file = URL(fileURLWithPath: "/tmp/one.m4a")
        let tracks = try album()
        _ = player(m, engine, local: SavedAudio(tracks: [tracks[0].id: file]))
        await play(m, Array(tracks.prefix(1)))
        #expect(engine.loaded == [file])
        #expect(!server.requests.contains { $0.path.hasPrefix("/api/tracks/") })
    }

    /// A copy held or removed after the queue was made (the server stopped showing the song) is not played from
    /// the file the queue was made with.
    @Test func aCopyGoneSinceTheQueueWasMadeIsNotPlayedFromItsFile() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        let engine = FakeAudioEngine()
        let tracks = try album()
        let files = [tracks[0].id: URL(fileURLWithPath: "/tmp/one.m4a"), tracks[1].id: URL(fileURLWithPath: "/tmp/two.m4a")]
        let local = GoneAudio(files)
        let p = player(m, engine, local: local)
        await play(m, Array(tracks.prefix(2)))
        local.tracks = [:]
        await p.next()
        await p.settle()
        #expect(p.queue.index == 1)
        #expect(engine.loaded.last?.path(percentEncoded: false) == "/api/tracks/\(tracks[1].id)/stream")
    }

    @Test func nextPreviousAndRepeat() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        let engine = FakeAudioEngine()
        let p = player(m, engine)
        let tracks = try album()
        await play(m, tracks, at: 1)
        #expect(p.queue.index == 1)
        engine.currentTime = 4
        p.tick()
        await p.previous() // past 3 s: the same track from the start
        #expect(p.queue.index == 1)
        #expect(engine.seeks.last == 0)
        await p.previous()
        #expect(p.queue.index == 0)
        await p.next()
        #expect(p.queue.index == 1)
        p.cycleRepeat() // all
        p.cycleRepeat() // one
        #expect(p.queue.repeatMode == .one)
        // repeat one: no next item waits; the end replays the track
        #expect(engine.items.count == 1)
        engine.currentTime = 4
        engine.finishCurrent()
        await p.settle()
        #expect(p.queue.index == 1)
        #expect(p.time == 0)
    }

    // MARK: plays

    @Test func playCountedOnceAfterThreshold() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("POST /api/music/plays", status: 503, body: Data())
        let engine = FakeAudioEngine()
        let p = player(m, engine)
        var t = try album()[0]
        t.durationMs = 50_000
        await play(m, [t])
        engine.becomeReady()
        // 25 s heard (half of 50 s) in 1 s steps; a seek does not count
        for s in 1...24 {
            engine.currentTime = Double(s)
            p.tick()
        }
        await p.settle()
        #expect(try await m.playSync()?.pending().isEmpty == true)
        engine.currentTime = 25
        p.tick()
        engine.currentTime = 26
        p.tick()
        await p.settle()
        let pending = try #require(await m.playSync()?.pending())
        #expect(pending.map(\.trackId) == [t.id])
        #expect(server.requests.contains { $0.method == "POST" && $0.path == "/api/music/plays" })
    }

    // MARK: audiobooks

    @Test func audiobookProgressAbsolute() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("PUT /api/progress/30", status: 503, body: Data()) // stays queued for the check
        let engine = FakeAudioEngine()
        let p = player(m, engine)
        try await playBook(m, server, fromMs: 3_690_000)
        // part 2 from 90 s
        #expect(engine.loaded.last?.path(percentEncoded: false) == "/api/audio/22")
        #expect(engine.log.contains("load @90"))
        #expect(p.part == 1)
        #expect(engine.spectral)
        engine.becomeReady()
        for s in 91...100 {
            engine.currentTime = Double(s)
            p.tick()
        }
        #expect(p.time == 3700)
        #expect(p.duration == 5400)
        p.pause()
        await p.settle()
        let pending = try #require(await m.progressSync()?.pending().first { $0.itemId == 30 })
        #expect(pending.positionMs == 3_700_000)
        #expect(pending.durationMs == 5_400_000)
    }

    @Test func audiobookSeeksAcrossFiles() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("PUT /api/progress/30", status: 204, body: Data())
        let engine = FakeAudioEngine()
        let p = player(m, engine)
        try await playBook(m, server, fromMs: nil)
        #expect(engine.loaded.last?.path(percentEncoded: false) == "/api/audio/21")
        engine.becomeReady()
        #expect(p.chapterIndex == 0)
        await p.seek(to: 3700) // into part 2
        #expect(p.part == 1)
        #expect(engine.loaded.last?.path(percentEncoded: false) == "/api/audio/22")
        #expect(engine.log.last == "play" || engine.log.contains("load @100"))
        #expect(p.time == 3700)
        // the chapter is published with the seek, not with the next tick
        #expect(p.chapterIndex == 2)
        await p.skip(-150) // back across the boundary
        #expect(p.part == 0)
        #expect(p.time == 3550)
        #expect(p.chapterIndex == 1)
        await p.seek(to: 3500) // inside the part: a plain seek
        #expect(engine.seeks.last == 3500)
        await p.nextChapter()
        #expect(p.part == 1)
        #expect(p.time == 3600)
    }

    /// The page of «Сейчас играет» is rebuilt when its state changes: the clock
    /// is not in it (the scrubber reads it itself), a chapter change is.
    @Test func nowPlayingStateIgnoresTheClock() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("PUT /api/progress/30", status: 204, body: Data())
        let engine = FakeAudioEngine()
        let p = player(m, engine)
        try await playBook(m, server, fromMs: nil)
        engine.becomeReady()
        let before = try #require(NowPlayingState(p))
        engine.currentTime = 25
        p.tick()
        #expect(p.time == 25)
        #expect(NowPlayingState(p) == before)
        // nor is what a sleep timer has left (its label reads it itself)
        let now = Date()
        p.setSleep(.minutes(15), now: now)
        let timed = NowPlayingState(p)
        let left = p.sleepRemaining
        engine.currentTime = 40
        p.tick(now: now.addingTimeInterval(15))
        #expect(p.sleepRemaining != left)
        #expect(NowPlayingState(p) == timed)
        p.setSleep(.off)
        engine.currentTime = 1900 // chapter «Two» starts at 1800 s
        p.tick()
        #expect(p.chapterIndex == 1)
        let after = try #require(NowPlayingState(p))
        #expect(after != before)
        #expect(after.caption == "Two")
    }

    @Test func bookRateRememberedMusicAlwaysOne() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("PUT /api/progress/30", status: 204, body: Data())
        let engine = FakeAudioEngine()
        let p = player(m, engine)
        try await playBook(m, server, fromMs: nil)
        p.setRate(1.5)
        #expect(engine.defaultRate == 1.5)
        #expect(engine.rate == 1.5)
        #expect(SpeedSteps.load(defaults) == 1.5)
        await play(m, try album())
        #expect(p.rate == 1)
        #expect(engine.defaultRate == 1)
        #expect(!engine.spectral)
        try await playBook(m, server, fromMs: nil)
        #expect(p.rate == 1.5)
    }

    @Test func sleepTimerFadesAndPauses() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("PUT /api/progress/30", status: 204, body: Data())
        let engine = FakeAudioEngine()
        let p = player(m, engine)
        try await playBook(m, server, fromMs: 1_790_000) // 10 s before chapter «Two»
        engine.becomeReady()
        p.setSleep(.endOfChapter)
        engine.currentTime = 1795
        p.tick()
        #expect(p.sleepRemaining == 5)
        #expect(engine.volume == 0.5)
        engine.currentTime = 1800
        p.tick()
        #expect(!p.isPlaying)
        #expect(p.sleepRemaining == nil)
        #expect(engine.volume == 1) // back for the next play
        let now = Date()
        p.setSleep(.minutes(15), now: now)
        p.tick(now: now.addingTimeInterval(60))
        #expect(p.sleepRemaining == 840)
        p.setSleep(.off)
        #expect(p.sleepRemaining == nil)
    }

    // MARK: rate and remote play

    @Test func resumeKeepsRate() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("PUT /api/progress/30", status: 204, body: Data())
        let engine = FakeAudioEngine()
        let p = player(m, engine)
        try await playBook(m, server, fromMs: nil)
        engine.becomeReady()
        p.setRate(1.5)
        p.pause()
        #expect(engine.rate == 0)
        p.nowPlaying.handle(.play) // the lock screen's play
        #expect(engine.rate == 1.5)
        #expect(p.isPlaying)
    }

    @Test func starOnlineOnly() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("POST /api/music/star/10", status: 204, body: Data())
        let engine = FakeAudioEngine()
        let p = player(m, engine)
        await play(m, Array(try album().prefix(1)))
        await p.toggleStar()
        #expect(p.currentTrack?.starred == true)
        m.isOffline = true
        await p.toggleStar()
        #expect(p.currentTrack?.starred == true) // nothing sent offline
        #expect(server.requests.filter { $0.path.hasPrefix("/api/music/star/") }.count == 1)
    }

    // MARK: video coexistence

    @Test func videoTakesOverAndHandsBack() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        let engine = FakeAudioEngine()
        let p = player(m, engine)
        await play(m, try album())
        #expect(p.isPlaying)
        #expect(p.ownsNowPlaying)
        m.makePlayerEngine = { FakeEngine() }
        m.perform(.playVideo(itemId: 7, fileId: nil, fromStart: true))
        #expect(!p.isPlaying)
        #expect(!p.ownsNowPlaying)
        await m.videoTask?.value
        m.video?.close()
        #expect(p.ownsNowPlaying)
        #expect(!p.isPlaying) // it does not start by itself
    }

    @Test func signOutStopsAudio() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        let engine = FakeAudioEngine()
        let p = player(m, engine)
        await play(m, try album())
        // the picker over the live session plays on («Назад» returns to it)
        await m.switchProfile()
        #expect(!p.queue.items.isEmpty)
        m.cancelSwitch()
        // a session that has really expired stops it
        server.error("GET /api/me", status: 401, message: "Нужно войти")
        m.handle(APIError.unauthorized(nil))
        await m.sessionCheck?.value
        #expect(m.phase == .profiles)
        #expect(p.queue.items.isEmpty)
        #expect(!p.ownsNowPlaying)
        #expect(engine.log.last == "unload")
    }

    // MARK: fix round 1

    /// I1: a busy server's 503 says nothing about the kind: it is not cached,
    /// and a seek asks again (and gets `t=`).
    @Test func busyProbeIsNotCachedSeekProbesAgain() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        let probes = Mutex(0)
        let tries = AudioPlayer.probeTries
        server.respond { seen in
            guard seen.path == "/api/tracks/10/stream" else { return nil }
            let n = probes.withLock { $0 += 1; return $0 }
            if n <= tries {
                return ((503, ["Retry-After": "0"], Data(#"{"error":"busy"}"#.utf8)), 0)
            }
            return ((200, ["X-Vault-Transcode": "1", "Accept-Ranges": "none"], Data("ab".utf8)), 0)
        }
        let engine = FakeAudioEngine()
        let p = player(m, engine)
        var t = try album()[0]
        t.durationMs = 300_000
        await play(m, [t])
        #expect(probes.withLock { $0 } == AudioPlayer.probeTries) // asked again after Retry-After
        #expect(query(engine.loaded.first, "t") == nil)
        engine.becomeReady()
        await p.seek(to: 95)
        #expect(query(engine.loaded.last, "t") == "95")
        #expect(engine.seeks.isEmpty)
        #expect(p.currentIsTranscoded)
        #expect(p.time == 95)
    }

    /// I1: the passwordless-remote 403 on the probe reaches the app.
    @Test func probePasswordlessReachesApp() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("GET /api/tracks/10/stream", status: 403, headers: ["X-Vault-Error": "remote-passwordless"],
                     body: Data(#"{"error":"x"}"#.utf8))
        let engine = FakeAudioEngine()
        _ = player(m, engine)
        await play(m, Array(try album().prefix(1)))
        #expect(m.phase == .blocked(L10n.remotePasswordless))
        #expect(engine.loaded.isEmpty)
    }

    /// I2: listening queued on this device (newer, in server time) wins over the server's older position.
    @Test func audiobookResumesNewestQueuedPosition() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        let hourAgo = RFC3339.string(from: Date().addingTimeInterval(-3600))
        server.route("GET /api/progress/30", body: Data("""
            {"positionMs":1000000,"durationMs":5400000,"finished":false,"locator":"","fraction":0.18,"updatedAt":"\(hourAgo)"}
            """.utf8))
        server.route("PUT /api/progress/30", status: 503, body: Data())
        let sync = try #require(m.progressSync())
        let user = try #require(m.account?.userId)
        await sync.record(PendingProgress(itemId: 30, userId: user, at: Date().addingTimeInterval(-60), positionMs: 2_000_000, durationMs: 5_400_000))
        let engine = FakeAudioEngine()
        let p = player(m, engine)
        try await playBook(m, server, fromMs: nil)
        #expect(p.time == 2000)
        // a queued position older than the server's loses
        await sync.discard(itemId: 30)
        await sync.record(PendingProgress(itemId: 30, userId: user, at: Date().addingTimeInterval(-7200), positionMs: 3_000_000, durationMs: 5_400_000))
        try await playBook(m, server, fromMs: nil)
        #expect(p.time == 1000)
    }

    /// I3: a prefetch that started before a queue edit never enqueues the old next track.
    @Test func prefetchDroppedAfterQueueEdit() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        // the probes of the next tracks are slow; the stale one (11) answers first
        server.respond { seen in
            switch seen.path {
            case "/api/tracks/11/stream": ((206, ["Accept-Ranges": "bytes"], Data("ab".utf8)), 0.3)
            case "/api/tracks/12/stream": ((206, ["Accept-Ranges": "bytes"], Data("ab".utf8)), 0.6)
            default: nil
            }
        }
        let engine = FakeAudioEngine()
        let p = player(m, engine)
        let tracks = try album()
        m.perform(.playAudio(AudioRequest(.tracks(tracks, startIndex: 0))))
        await m.audioTask?.value
        // playback does not wait for the next track's probe
        #expect(engine.log == ["load", "play"])
        await p.playNext([tracks[2]]) // «Three» goes next
        await p.settle()
        #expect(engine.items.count == 2)
        #expect(engine.items[1].path(percentEncoded: false) == "/api/tracks/\(tracks[2].id)/stream")
        engine.finishCurrent()
        await p.settle()
        #expect(p.currentTrack?.id == tracks[2].id)
        #expect(p.queue.index == 1)
    }

    /// I4: a busy stream is fetched again after `Retry-After`, not at once.
    @Test func transientFailureWaitsRetryAfter() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        let engine = FakeAudioEngine()
        let p = player(m, engine)
        await play(m, Array(try album().prefix(2)))
        engine.becomeReady()
        server.route("GET /api/tracks/10/stream", status: 503, headers: ["Retry-After": "1"], body: Data())
        let loads = engine.log.filter { $0.hasPrefix("load") }.count
        let started = Date()
        engine.fail()
        await p.settle()
        #expect(Date().timeIntervalSince(started) >= 0.9)
        #expect(engine.log.filter { $0.hasPrefix("load") }.count == loads + 1)
        #expect(p.queue.index == 0) // the same track again, not skipped
        #expect(p.error == nil)
        #expect(p.isPlaying)
    }

    /// I4: the limit is three failures in a row; playing in between resets it; a skip says so.
    @Test func failuresInARowResetOnPlayback() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        let engine = FakeAudioEngine()
        let p = player(m, engine)
        await play(m, try album())
        p.cycleRepeat() // all
        await p.settle()
        for round in 1...4 {
            engine.becomeReady()
            // it plays a little: the counters start over
            engine.currentTime = 1
            p.tick()
            engine.currentTime = 2
            p.tick()
            let before = p.queue.index
            engine.fail() // the file answers 206: not a passing failure; one fresh retry, then the skip
            await p.settle()
            engine.becomeReady()
            engine.fail()
            await p.settle()
            #expect(p.queue.index == (before + 1) % 3, "round \(round)")
            #expect(p.notice == L10n.trackSkipped)
            #expect(p.error == nil)
            #expect(p.isPlaying)
        }
        // three in a row without playing: music stops
        for _ in 1...3 {
            engine.becomeReady()
            engine.fail()
            await p.settle()
            engine.becomeReady()
            engine.fail()
            await p.settle()
        }
        #expect(!p.isPlaying)
        #expect(p.error == L10n.musicStopped)
    }

    /// Play and pause flip the state and reach the player at once (AirPlay lag is the route's, not ours).
    @Test func playPauseIsOptimistic() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        let engine = FakeAudioEngine()
        let p = player(m, engine)
        await play(m, Array(try album().prefix(2)))
        engine.becomeReady()
        engine.log = []
        p.togglePlay()
        #expect(!p.isPlaying)
        #expect(engine.rate == 0) // straight to the player, no re-seek or reload
        #expect(engine.log.first == "pause")
        #expect(!engine.log.contains { $0.hasPrefix("load") || $0.hasPrefix("seek") })
        p.nowPlaying.handle(.play)
        #expect(p.isPlaying)
        #expect(engine.rate == engine.defaultRate)
        #expect(engine.log.contains("play"))
        #expect(!engine.log.contains { $0.hasPrefix("load") || $0.hasPrefix("seek") })
    }

    /// A failing track is fetched once more (same track, fresh URL) before it is skipped.
    @Test func failedTrackIsRetriedOnceBeforeSkipping() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        let engine = FakeAudioEngine()
        let p = player(m, engine)
        await play(m, try album())
        engine.becomeReady()
        let loads = engine.log.filter { $0.hasPrefix("load") }.count
        engine.fail()
        await p.settle()
        #expect(p.queue.index == 0)
        #expect(engine.log.filter { $0.hasPrefix("load") }.count == loads + 1)
        #expect(p.notice != L10n.trackSkipped)
        engine.becomeReady()
        engine.fail() // the retry fails too: now it is skipped
        await p.settle()
        #expect(p.queue.index == 1)
        #expect(p.notice == L10n.trackSkipped)
    }

    // MARK: fix round 2

    /// N1: a track that started gaplessly and then fails is retried like any other.
    @Test func gaplessTrackFailureIsRetried() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        let engine = FakeAudioEngine()
        let p = player(m, engine)
        await play(m, Array(try album().prefix(2)))
        engine.finishCurrent() // «Two» takes over without a load
        await p.settle()
        #expect(p.queue.index == 1)
        engine.becomeReady()
        server.route("GET /api/tracks/11/stream", status: 503, headers: ["Retry-After": "0"], body: Data())
        let loads = engine.log.filter { $0.hasPrefix("load") }.count
        engine.fail()
        await p.settle()
        #expect(engine.log.filter { $0.hasPrefix("load") }.count == loads + 1) // fetched again
        #expect(p.queue.index == 1)
        #expect(p.error == nil)
        #expect(p.isPlaying)
    }

    /// N1: the passwordless-remote 403 of a gaplessly started track reaches the app.
    @Test func gaplessTrackForbiddenReachesApp() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        let engine = FakeAudioEngine()
        let p = player(m, engine)
        await play(m, Array(try album().prefix(2)))
        engine.finishCurrent()
        await p.settle()
        server.route("GET /api/tracks/11/stream", status: 403, headers: ["X-Vault-Error": "remote-passwordless"], body: Data())
        engine.becomeReady()
        engine.fail()
        await p.settle()
        #expect(m.phase == .blocked(L10n.remotePasswordless))
    }

    /// A book that cannot be played says so: it is not music.
    @Test func aFailedBookNamesTheBook() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        let engine = FakeAudioEngine()
        let p = player(m, engine)
        try await playBook(m, server, fromMs: 1000)
        engine.becomeReady()
        engine.fail() // the file answers 206: not a passing failure
        await p.settle()
        #expect(!p.isPlaying)
        #expect(p.error == L10n.audiobookStopped)
    }

    /// N2: a seek made while the book is still finding where to resume wins.
    @Test func seekDuringBookOpenWins() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        let recent = RFC3339.string(from: Date().addingTimeInterval(-60))
        server.respond { seen in
            guard seen.path == "/api/progress/30" else { return nil }
            let body = #"{"positionMs":1000000,"durationMs":5400000,"finished":false,"locator":"","fraction":0.18,"updatedAt":"\#(recent)"}"#
            return ((200, [:], Data(body.utf8)), 0.4)
        }
        server.route("GET /api/books/30", body: try APIClient.encoder.encode(Self.book()))
        let engine = FakeAudioEngine()
        let p = player(m, engine)
        m.perform(.playAudio(AudioRequest(.audiobook(bookId: 30, fromMs: nil))))
        await eventually { p.book != nil }
        await p.seek(to: 3700) // the listener taps a chapter in part 2
        await m.audioTask?.value
        await p.settle()
        #expect(p.time == 3700)
        #expect(engine.loaded.last?.path(percentEncoded: false) == "/api/audio/22")
        #expect(!engine.log.contains("load @1000"))
    }

    /// A book opened after a 200 s track: while the book's position is
    /// fetched, a seek uses the book's length, not the track's.
    @Test func seekDuringBookOpenAfterMusicUsesTheBook() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        let recent = RFC3339.string(from: Date().addingTimeInterval(-60))
        server.respond { seen in
            guard seen.path == "/api/progress/30" else { return nil }
            let body = #"{"positionMs":1000000,"durationMs":5400000,"finished":false,"locator":"","fraction":0.18,"updatedAt":"\#(recent)"}"#
            return ((200, [:], Data(body.utf8)), 0.4)
        }
        server.route("GET /api/books/30", body: try APIClient.encoder.encode(Self.book()))
        let engine = FakeAudioEngine()
        let p = player(m, engine)
        var t = try album()[0]
        t.durationMs = 200_000
        await play(m, [t])
        engine.becomeReady()
        await p.seek(to: 150)
        await p.settle()
        #expect(p.duration == 200)
        m.perform(.playAudio(AudioRequest(.audiobook(bookId: 30, fromMs: nil))))
        await eventually { p.book != nil }
        // the book's length and its start, before its saved position arrives
        #expect(p.duration == 5400)
        #expect(p.time == 0)
        await p.seek(to: 3700)
        await m.audioTask?.value
        await p.settle()
        #expect(p.time == 3700)
        #expect(engine.loaded.last?.path(percentEncoded: false) == "/api/audio/22")
    }

    /// N4: the seek-time re-probe routes the passwordless-remote 403 to the app.
    @Test func seekReprobeForbiddenReachesApp() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        let probes = Mutex(0)
        let tries = AudioPlayer.probeTries
        server.respond { seen in
            guard seen.path == "/api/tracks/10/stream" else { return nil }
            let n = probes.withLock { $0 += 1; return $0 }
            if n <= tries { return ((503, ["Retry-After": "0"], Data()), 0) }
            return ((403, ["X-Vault-Error": "remote-passwordless"], Data()), 0)
        }
        let engine = FakeAudioEngine()
        let p = player(m, engine)
        var t = try album()[0]
        t.durationMs = 300_000
        await play(m, [t])
        engine.becomeReady()
        await p.seek(to: 95)
        #expect(m.phase == .blocked(L10n.remotePasswordless))
        #expect(!p.isPlaying)
    }

    // MARK: AirPlay

    @Test func routePlayerNilBeforeFirstPlay() {
        let p = AudioPlayer()
        var made = 0
        p.makeEngine = {
            made += 1
            return FakeAudioEngine()
        }
        #expect(p.routePlayer == nil)
        #expect(p.engineStatus == .unknown)
        #expect(made == 0)
    }

    @Test func routePlayerIsEnginePlayer() {
        let real = AVQueueAudioEngine()
        let p = AudioPlayer()
        p.makeEngine = { real }
        _ = p.engine
        #expect(p.routePlayer === real.player)

        let fake = AudioPlayer()
        fake.makeEngine = { FakeAudioEngine() }
        _ = fake.engine
        #expect(fake.routePlayer == nil)
    }
}
