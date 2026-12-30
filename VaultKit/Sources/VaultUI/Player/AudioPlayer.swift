import AVFoundation
import Foundation
import Observation
import os
import VaultCore

/// What the audio player needs from the app (AppModel builds it).
public struct AudioPlayerDependencies {
    public var api: APIClient
    public var userId: Int64
    public var progress: ProgressSync
    public var plays: PlaySync
    public var local: LocalMedia
    public var defaults: UserDefaults
    public var mediaKeys: MediaKeyProvider
    /// The app knows the server is unreachable: writes are only queued.
    public var isOffline: @MainActor () -> Bool
    /// The active address is the away one (lossless music is transcoded there).
    public var isRemote: @Sendable () async -> Bool
    /// The answer to a `Range: bytes=0-1` request (`AudioSource.probe`).
    public var probe: @Sendable (URL) async -> ProbeResult
    /// A 401 or the remote-passwordless 403 reaches the app (`AppModel.consume`).
    public var consume: @MainActor (Error) -> Void

    public init(api: APIClient, userId: Int64, progress: ProgressSync, plays: PlaySync, local: LocalMedia, defaults: UserDefaults,
                mediaKeys: MediaKeyProvider, isOffline: @escaping @MainActor () -> Bool, isRemote: @escaping @Sendable () async -> Bool,
                probe: @escaping @Sendable (URL) async -> ProbeResult, consume: @escaping @MainActor (Error) -> Void) {
        self.api = api
        self.userId = userId
        self.progress = progress
        self.plays = plays
        self.local = local
        self.defaults = defaults
        self.mediaKeys = mediaKeys
        self.isOffline = isOffline
        self.isRemote = isRemote
        self.probe = probe
        self.consume = consume
    }
}

/// The one audio player of the app (web engine.ts): music and audiobooks,
/// on an `AVQueuePlayer`.
///
/// - Music: a direct file has the next direct track enqueued behind it
///   (gapless). A transcode is never enqueued ahead: it loads on its turn,
///   its length comes from `TrackDTO`, and a seek replaces it with
///   `…&t=<sec>`. A listen counts after 30 s or half the track (`PlayCounter`
///   → `PlaySync`).
/// - Audiobooks: one item per file; `time` is on the whole book and seeks
///   cross files through `AudiobookTimeline`. The position goes through
///   `ProgressReporter`/`ProgressSync` every 10 s, on pause and when the queue
///   is replaced, once the book was really heard. Speed is the remembered one
///   (`SpeedSteps`), pitch kept.
/// - «Выравнивание громкости» (`VolumeLeveling`, remembered on the device):
///   each music item, the enqueued one too, gets its track's or album's
///   ReplayGain as an audio mix before it loads (`AudioEngine.setGain`). Until
///   the mix is in place, and under external playback (the receiver decodes),
///   the engine scales the player's volume instead. A mix only lowers: a quiet
///   track plays as in the file.
/// - The lock screen and remote commands go through `NowPlayingBridge`; a
///   video takes them over and hands them back.
@MainActor @Observable
public final class AudioPlayer: RemoteCommandTarget {
    public enum Content: Sendable, Equatable { case music, audiobook }

    /// Consecutive failures before music stops (web MAX_ERRORS).
    static let maxErrors = 3
    /// A stream that fails for a passing reason is fetched again this many
    /// times, after `Retry-After` or 1/2/4 s (web MAX_RETRIES, RETRY_MS).
    static let maxRetries = 3
    /// The wait before a failed track is fetched once more with a fresh URL (tests set it to 0).
    nonisolated(unsafe) static var freshRetryDelay: Double = 0.8
    static let retryDelays: [Double] = [1, 2, 4]
    static let retryAfterMax: Double = 10
    /// Range probes of a busy server before the kind is left undecided.
    static let probeTries = 3
    /// A move further than this between two ticks is a jump, not playback
    /// reaching a chapter's end (web sleep.ts NATURAL_MS).
    static let naturalStepMs: Int64 = 6000

    /// The engine of the first play (tests swap in a fake).
    @ObservationIgnored public var makeEngine: @MainActor () -> AudioEngine = { AVQueueAudioEngine() }
    /// The signed-in profile's services; AppModel sets them before a play.
    @ObservationIgnored public var dependencies: AudioPlayerDependencies?
    /// Extra query items on every stream URL (app tests: `maxBitRate=128`
    /// makes the server transcode as for a remote client).
    @ObservationIgnored public var extraStreamQuery: [URLQueryItem] = []
    @ObservationIgnored let nowPlaying = NowPlayingBridge()
    @ObservationIgnored private var engineStorage: AudioEngine?

    // MARK: what plays

    public private(set) var content: Content?
    public private(set) var queue = PlayQueue()
    /// The queued tracks' details by id.
    public private(set) var tracks: [Int64: TrackDTO] = [:]
    public private(set) var book: BookDetail?
    public private(set) var timeline: AudiobookTimeline?
    /// The audiobook file playing now.
    public private(set) var part = 0

    // MARK: on screen

    /// Music: seconds into the track. A book: seconds into the whole book.
    public private(set) var time: Double = 0
    /// A book: the chapter `time` is in. Written only when it changes, so the
    /// screens that mark the current chapter do not follow every tick of the clock.
    public private(set) var chapterIndex: Int?
    /// Music: the track's length. A book: the whole book's.
    public private(set) var duration: Double = 0
    /// Playing, or asked to play.
    public private(set) var isPlaying = false
    public private(set) var waiting = false
    /// `stoppedMessage` or the server's message.
    public private(set) var error: String?
    /// A passing message (`L10n.trackSkipped`), cleared after 4 s.
    public private(set) var notice: String?
    /// A passing error from outside the player (`showError`), cleared after
    /// 4 s. Its own field: `error` is the player's, and `resume()` and the
    /// buffering state read it.
    public private(set) var toast: String?
    public private(set) var rate: Double = 1
    /// «Выравнивание громкости» (read from the defaults when music starts).
    public private(set) var leveling: VolumeLeveling = .auto
    public private(set) var sleep: SleepTimer?
    /// Seconds until the sleep timer pauses (nil: off).
    public private(set) var sleepRemaining: TimeInterval?
    #if DEBUG
    /// Every URL handed to the engine, for the app tests. It exists in Debug
    /// builds only: a Release build that read it would not compile, instead
    /// of getting an empty list.
    @ObservationIgnored public private(set) var loadedURLs: [URL] = []
    #endif
    public private(set) var currentIsTranscoded = false
    /// The playing stream is cut down to «Музыка вне дома» (MP3): a lossless
    /// file then plays lossy, so «Lossless» is not shown. A transcode at home
    /// (APE, WavPack → FLAC) stays lossless.
    public private(set) var currentIsLossy = false

    // MARK: the loaded item

    /// Seconds of the item before the stream's zero (a transcode's `t`).
    @ObservationIgnored private var clockOffset: Double = 0
    @ObservationIgnored private var currentKind: AudioSourceKind = .direct
    /// The kind came from a definitive answer (else a seek probes again).
    @ObservationIgnored private var currentDecided = true
    /// The URL of the current item.
    @ObservationIgnored private var currentURL: URL?
    /// The queue item enqueued behind the current one, and where it was.
    @ObservationIgnored private var enqueued: (index: Int, item: QueueItem, url: URL)?
    /// Bumped whenever the item behind the current one must be chosen
    /// again: a prefetch started before it is dropped.
    @ObservationIgnored private var queueGeneration = 0
    /// Probed source kinds (definitive answers only) by track id / audiobook file id.
    @ObservationIgnored private var trackKinds: [Int64: AudioSourceKind] = [:]
    @ObservationIgnored private var partKinds: [Int64: AudioSourceKind] = [:]
    /// Bumped by every load: answers for an older one are dropped.
    @ObservationIgnored private var token = 0
    /// Bumped by every choice of what to play (a queue, a book, a stop, a film):
    /// an older one still looking for its files is dropped. Not by a seek or
    /// «next», which move within what is chosen.
    @ObservationIgnored private var choice = 0
    /// The queue ran out: «Играть» starts the current item over.
    @ObservationIgnored private var ended = false
    /// Failures in a row (reset once an item really plays).
    @ObservationIgnored private var errors = 0
    /// Retries of the current item since it last played.
    @ObservationIgnored private var retries = 0
    /// The track whose one fresh-URL retry has been spent (cleared once something plays).
    @ObservationIgnored private var freshTried: Int64?

    // MARK: listening

    @ObservationIgnored private var lastPos: Double = 0
    @ObservationIgnored private var listened: Double = 0
    @ObservationIgnored private var counted = false
    @ObservationIgnored private var reporter = ProgressReporter(durationSec: 0)
    /// The book was really heard since it started (opening is not listening).
    @ObservationIgnored private var heard = false
    @ObservationIgnored private var shownChapter: Int?
    @ObservationIgnored private var sleepChapterEndMs: Int64?
    @ObservationIgnored private var sleepChapter: Int?
    @ObservationIgnored private var sleepIndex = 0
    @ObservationIgnored private var sleepLastMs: Int64 = 0
    @ObservationIgnored private var sleepReached = false
    @ObservationIgnored private var tasks: [UUID: Task<Void, Never>] = [:]
    /// Bumped by every new queue, stop and seek: a book still resolving
    /// where to start drops its answer when the listener already acted.
    @ObservationIgnored private var intent = 0
    /// A book is open but none of its files is loaded yet (a seek loads one).
    @ObservationIgnored private var opening = false
    /// `newestProgress` of the book being opened (asked twice in a row).
    @ObservationIgnored private var resumeCache: (bookId: Int64, progress: BookProgress?)?
    #if os(iOS)
    @ObservationIgnored private var sessionObservers: [NSObjectProtocol] = []
    @ObservationIgnored private var resumeAfterInterruption = false
    #endif
    @ObservationIgnored private let log = Logger(subsystem: AppIdentifiers.logSubsystem, category: "audio")

    public init() {}

    var engine: AudioEngine {
        if let engineStorage { return engineStorage }
        let e = makeEngine()
        e.onChange = { [weak self] event in self?.engineChanged(event) }
        engineStorage = e
        return e
    }

    public var currentTrack: TrackDTO? { queue.current.flatMap { tracks[$0.trackId] } }
    /// Something is queued (the mini player shows). Reads no clock, so its
    /// readers are not redrawn on every tick.
    public var hasNowPlaying: Bool {
        switch content {
        case .music?: currentTrack != nil
        case .audiobook?: book != nil
        case nil: false
        }
    }
    #if DEBUG
    public var engineStatus: PlayerEngineStatus { engineStorage?.status ?? .unknown }
    #endif
    /// The player the AirPlay picker routes. Never creates the engine
    /// (Now Playing in snapshots, demo and tests must not make one).
    public var routePlayer: AVPlayer? { engineStorage?.avPlayer }
    #if DEBUG
    /// The lock screen and remote commands are this player's.
    public var ownsNowPlaying: Bool { nowPlaying.isAttached }
    #endif
    /// A book's chapter at `time`.
    public var chapter: BookChapter? { timeline?.chapter(at: timeMs) }
    private var timeMs: Int64 { Int64((time * 1000).rounded()) }

    private func syncChapter() {
        let index = content == .audiobook ? timeline?.chapterIndex(at: timeMs) : nil
        if index != chapterIndex { chapterIndex = index }
    }

    // MARK: start

    /// Replaces the queue with `list` and plays `list[startAt]`.
    public func play(tracks list: [TrackDTO], startAt: Int, shuffle: Bool) async {
        guard let deps = dependencies, !list.isEmpty else { return }
        leaveCurrent()
        let mine = choice
        // what was there stays whole meanwhile: «next» on the lock screen still works on it
        let files = await deps.local.localAudio(trackIds: list.map(\.id))
        // another tap, a stop or a film came while the files were looked up: it wins
        guard mine == choice else { return }
        content = .music
        book = nil
        timeline = nil
        var byId: [Int64: TrackDTO] = [:]
        var items: [QueueItem] = []
        for t in list {
            byId[t.id] = t
            items.append(QueueItem(trackId: t.id, fileURL: files[t.id]))
        }
        tracks = byId
        leveling = VolumeLeveling.load(deps.defaults)
        let repeatMode = queue.repeatMode
        queue = PlayQueue(items: items, index: startAt)
        queue.repeatMode = repeatMode
        if shuffle { queue = queue.shuffled(seed: UInt64.random(in: 0...UInt64.max)) }
        setEngineRate(1)
        engine.spectral = false
        begin(spoken: false, mode: .music)
        await start(index: queue.index, at: 0)
    }

    /// Plays a book from `fromMs` (nil: where it was left; from the start once heard to the end).
    public func playBook(_ detail: BookDetail, fromMs: Int64?) async {
        guard dependencies != nil, !detail.files.isEmpty else { return }
        leaveCurrent()
        resumeCache = nil
        let line = AudiobookTimeline(book: detail)
        content = .audiobook
        book = detail
        timeline = line
        // the book's clock from now on: a seek or skip while its saved
        // position is fetched works on the book, not the previous item
        duration = Double(line.totalMs) / 1000
        time = fromMs.map { Double(min(max(0, $0), line.totalMs)) / 1000 } ?? 0
        syncChapter()
        tracks = [:]
        let repeatMode = queue.repeatMode
        queue = PlayQueue()
        queue.repeatMode = repeatMode
        reporter = ProgressReporter(durationSec: Double(line.totalMs) / 1000, maxRate: 3)
        heard = false
        shownChapter = nil
        setEngineRate(SpeedSteps.load(dependencies!.defaults))
        engine.spectral = true
        begin(spoken: true, mode: .book)
        intent += 1
        let mine = intent
        opening = true
        let ms: Int64
        if let fromMs {
            ms = fromMs
        } else {
            let best = await newestProgress(detail)
            // a seek, another book or a stop came first: it wins
            guard mine == intent else { return }
            if case .resume = line.startAction(progress: best), let p = best {
                ms = min(p.positionMs, line.totalMs)
            } else {
                ms = 0
            }
        }
        let loc = line.locate(ms)
        await loadPart(loc.part, offset: Double(loc.offsetMs) / 1000)
    }

    /// The newest of the server's position and this device's queued one,
    /// compared in server time (as the video player does): listening done
    /// offline and not sent yet is never replaced by an older server position.
    private func newestProgress(_ detail: BookDetail) async -> BookProgress? {
        guard let deps = dependencies else { return detail.progress }
        if let cached = resumeCache, cached.bookId == detail.card.id { return cached.progress }
        let id = detail.card.id
        var best = detail.progress
        var bestAt: Date?
        // without the server a saved book starts from what this device knows
        if !deps.isOffline() {
            do {
                let r = try await deps.api.progress(itemId: id)
                if r.updatedAt != nil || best == nil {
                    best = BookProgress(fraction: r.fraction, positionMs: r.positionMs, durationMs: r.durationMs, finished: r.finished)
                }
                bestAt = r.updatedAt
            } catch {
                log.info("book progress unavailable: \(String(describing: error), privacy: .public)")
            }
        }
        if let q = await deps.progress.queuedNewer(itemId: id, userId: deps.userId, than: bestAt, where: { $0.positionMs != nil }),
           let pos = q.positionMs {
            best = BookProgress(fraction: 0, positionMs: pos, durationMs: q.durationMs ?? 0, finished: false)
        }
        resumeCache = (id, best)
        return best
    }

    /// The common part of a new queue: playing, the session and the lock screen.
    private func begin(spoken: Bool, mode: NowPlayingBridge.Mode) {
        error = nil
        errors = 0
        retries = 0
        ended = false
        isPlaying = true
        cancelSleep()
        AudioSessionConfig.activateForAudio(spoken: spoken)
        observeSession()
        nowPlaying.attach(mode: mode, to: self)
    }

    /// The queue is replaced or stopped: the book's position is saved once more.
    private func leaveCurrent() {
        token += 1
        choice += 1
        intent += 1
        opening = false
        if content == .audiobook, heard, let e = reporter.close(positionSec: time, now: Date()) { report(e) }
        engineStorage?.pause()
    }

    /// Makes `queue[index]` current from `startSec`.
    private func start(index: Int, at startSec: Double) async {
        token += 1
        let my = token
        queue.index = index
        listened = 0
        counted = false
        ended = false
        dropEnqueued()
        time = startSec
        lastPos = startSec
        duration = currentTrack.map { Double($0.durationMs) / 1000 } ?? 0
        waiting = true
        do {
            let src = try await trackSource(index: index, startSec: startSec)
            guard my == token else { return }
            load(src, startSec: startSec)
            // play first: the next track's probe must not delay this one
            if isPlaying { engine.play() }
            publish()
            if let t = currentTrack, let deps = dependencies {
                nowPlaying.setArtwork(key: "album:\(t.albumId)", ref: t.cover, local: deps.local, api: deps.api)
            }
            spawn { await self.enqueueNext(token: my) }
        } catch {
            guard my == token else { return }
            loadFailed(error)
        }
    }

    /// Loads audiobook `p` from `offset` seconds into it.
    private func loadPart(_ p: Int, offset: Double) async {
        guard let line = timeline, line.parts.indices.contains(p) else { return }
        opening = false
        token += 1
        let my = token
        part = p
        ended = false
        dropEnqueued()
        time = Double(line.absolute(part: p, offsetMs: Int64((offset * 1000).rounded()))) / 1000
        syncChapter()
        lastPos = offset
        duration = Double(line.totalMs) / 1000
        waiting = true
        do {
            let src = try await partSource(p, startSec: offset)
            guard my == token else { return }
            load(src, startSec: offset)
            if isPlaying { engine.play() }
            publish()
            if let b = book, let deps = dependencies {
                nowPlaying.setArtwork(key: "audiobook:\(b.card.id)", ref: b.card.poster, local: deps.local, api: deps.api)
            }
        } catch {
            guard my == token else { return }
            loadFailed(error)
        }
    }

    private func load(_ src: Source, startSec: Double) {
        currentKind = src.kind
        currentDecided = src.decided
        currentURL = src.url
        currentIsTranscoded = src.kind == .transcoded
        currentIsLossy = src.lossy
        clockOffset = src.kind == .transcoded ? startSec : 0
        if content == .music { engine.setGain(gain(at: queue.index), for: src.url) }
        engine.replace(with: src.url, startAt: src.kind == .direct ? startSec : 0)
        #if DEBUG
        loadedURLs.append(src.url) // read by tests only
        #endif
    }

    /// The «Выравнивание громкости» gain of queue item `i` (1 for an unknown track).
    func gain(at i: Int) -> Float {
        guard queue.items.indices.contains(i), let t = tracks[queue.items[i].trackId] else { return 1 }
        // only the neighbours decide (`resolved`): the queue is not mapped per call; 0 = no such item
        let album = { (j: Int) -> Int64 in
            self.queue.items.indices.contains(j) ? self.tracks[self.queue.items[j].trackId]?.albumId ?? 0 : 0
        }
        let mode = leveling.resolved(albumIds: [album(i - 1), album(i), album(i + 1)], index: 1, shuffled: queue.isShuffled)
        return Float(VolumeLeveling.linearGain(t.replayGain, mode: mode))
    }

    /// Changes «Выравнивание громкости»: remembered; the playing and the
    /// enqueued tracks follow at once.
    public func setLeveling(_ mode: VolumeLeveling) {
        leveling = mode
        if let deps = dependencies { VolumeLeveling.save(mode, deps.defaults) }
        guard content == .music, let engineStorage else { return }
        if let url = currentURL { engineStorage.setGain(gain(at: queue.index), for: url) }
        if let e = enqueued { engineStorage.setGain(gain(at: e.index), for: e.url) }
    }

    private func loadFailed(_ error: Error) {
        if error is CancellationError {
            waiting = false
            return
        }
        log.error("audio source: \(error.logDescription, privacy: .public)")
        dependencies?.consume(error)
        waiting = false
        isPlaying = false
        self.error = AppModel.message(for: error, fallback: stoppedMessage)
        publish()
    }

    /// Gapless: the next direct track waits behind a direct one. A transcode
    /// (or a track whose kind is still open) is loaded only when its turn
    /// comes; repeat one replays instead. A prefetch that outlived a queue
    /// change (generation) or a new item (token) is dropped.
    private func enqueueNext(token my: Int) async {
        guard content == .music, currentKind == .direct, enqueued == nil,
              let ni = queue.next(auto: true), ni != queue.index
        else { return }
        let gen = queueGeneration
        let expected = queue.items[ni]
        guard let src = try? await trackSource(index: ni, startSec: 0), my == token, gen == queueGeneration,
              queue.items.indices.contains(ni), queue.items[ni] == expected,
              src.kind == .direct, src.decided, enqueued == nil, engine.upcomingCount == 0
        else { return }
        engine.setGain(gain(at: ni), for: src.url)
        engine.enqueue(src.url)
        #if DEBUG
        loadedURLs.append(src.url) // read by tests only
        #endif
        enqueued = (ni, expected, src.url)
    }

    /// Forgets the item behind the current one (the engine drops it on replace).
    private func dropEnqueued() {
        queueGeneration += 1
        enqueued = nil
    }

    /// The queue changed (repeat, shuffle, edits): the item waiting behind
    /// the current one is chosen again.
    private func requeue() {
        guard content == .music else { return }
        engine.removeUpcoming()
        dropEnqueued()
        let my = token
        spawn { await self.enqueueNext(token: my) }
    }

    // MARK: sources

    private struct Source {
        var url: URL
        var kind: AudioSourceKind
        /// The kind came from a rule or a definitive probe answer.
        var decided = true
        /// Transcoded away from home: lossy whatever the file is.
        var lossy = false
    }

    /// The headers of a definitive (2xx) probe answer; nil when the
    /// question stays open (no answer, a busy or failing server). A busy
    /// server is asked again after `Retry-After`. 401/403 are thrown so
    /// they reach the app.
    private func probeHeaders(_ url: URL, _ deps: AudioPlayerDependencies) async throws -> [String: String]? {
        for attempt in 0..<Self.probeTries {
            let r = await deps.probe(url)
            if r.isDefinitive { return r.headers }
            if let e = r.authError { throw e }
            guard r.status != nil, r.isTransient, attempt + 1 < Self.probeTries else { return nil }
            do {
                try await Task.sleep(for: .seconds(min(r.retryAfter ?? Self.retryDelays[attempt], Self.retryAfterMax)))
            } catch {
                return nil // cancelled (a newer load): no verdict, no error
            }
        }
        return nil
    }

    private func trackSource(index: Int, startSec: Double) async throws -> Source {
        guard let deps = dependencies, queue.items.indices.contains(index) else { throw APIError.notFound(nil) }
        let item = queue.items[index]
        // the saved file is asked for again: the copy may have been held or removed since the queue was made
        if item.fileURL != nil, let file = await deps.local.localAudio(trackId: item.trackId) { return Source(url: file, kind: .direct) }
        guard let track = tracks[item.trackId] else { throw APIError.notFound(nil) }
        let kind: AudioSourceKind
        var decided = true
        let remote = await deps.isRemote()
        if let known = trackKinds[track.id] {
            kind = known
        } else {
            if AudioSource.needsProbe(track, remote: remote) {
                let headers = try await probeHeaders(try await streamURL(AudioURL.track(id: track.id, download: false)), deps)
                kind = AudioSource.kind(for: track, remote: remote, probeHeaders: headers)
                decided = headers != nil
            } else {
                kind = AudioSource.kind(for: track, remote: remote, probeHeaders: nil)
            }
            if decided { trackKinds[track.id] = kind }
        }
        let start = kind == .transcoded && startSec > 0 ? startSec : nil
        return Source(url: try await streamURL(AudioURL.track(id: track.id, download: false, startSec: start)), kind: kind, decided: decided,
                      lossy: kind == .transcoded && remote)
    }

    private func partSource(_ p: Int, startSec: Double) async throws -> Source {
        guard let deps = dependencies, let line = timeline, line.parts.indices.contains(p) else { throw APIError.notFound(nil) }
        let fileId = line.parts[p].fileId
        if let file = await deps.local.localAudiobookPart(fileId: fileId) { return Source(url: file, kind: .direct) }
        let kind: AudioSourceKind
        var decided = true
        if let known = partKinds[fileId] {
            kind = known
        } else {
            let headers = try await probeHeaders(try await streamURL(AudioURL.audiobookPart(fileId: fileId, download: false)), deps)
            kind = headers.map(AudioSource.isTranscode) == true ? .transcoded : .direct
            decided = headers != nil
            if decided { partKinds[fileId] = kind }
        }
        let start = kind == .transcoded && startSec > 0 ? startSec : nil
        return Source(url: try await streamURL(AudioURL.audiobookPart(fileId: fileId, download: false, startSec: start)),
                      kind: kind, decided: decided)
    }

    /// The `mk`-keyed URL on the active address.
    private func streamURL(_ ref: (path: String, query: [URLQueryItem])) async throws -> URL {
        guard let deps = dependencies else { throw APIError.unauthorized(nil) }
        let extra = extraStreamQuery.filter { e in !ref.query.contains { $0.name == e.name } }
        let url = await deps.api.url(ref.path, query: ref.query + extra)
        return try await deps.mediaKeys.keyed(url)
    }

    // MARK: engine

    private func engineChanged(_ event: AudioEngineEvent) {
        switch event {
        case .time:
            tick()
        case .status:
            switch engine.status {
            case .readyToPlay:
                waiting = isPlaying && engine.isBuffering
            case .failed:
                itemFailed()
            case .unknown:
                break
            }
        case .advanced:
            advanced()
        case .ended:
            itemEnded()
        }
    }

    /// The pre-enqueued track took over without a gap.
    private func advanced() {
        guard content == .music, let e = enqueued else { return }
        countIfDue()
        // the item that plays now, wherever queue edits moved it
        let ni = queue.items.indices.contains(e.index) && queue.items[e.index] == e.item
            ? e.index : (queue.items.firstIndex(of: e.item) ?? e.index)
        queue.index = min(ni, max(0, queue.items.count - 1))
        dropEnqueued()
        clockOffset = 0
        currentKind = .direct
        currentDecided = true
        // its own URL: a failure is probed, retried and routed like any other
        currentURL = e.url
        currentIsTranscoded = false
        currentIsLossy = false
        listened = 0
        counted = false
        retries = 0
        time = 0
        lastPos = 0
        duration = currentTrack.map { Double($0.durationMs) / 1000 } ?? 0
        publish()
        if let t = currentTrack, let deps = dependencies {
            nowPlaying.setArtwork(key: "album:\(t.albumId)", ref: t.cover, local: deps.local, api: deps.api)
        }
        let my = token
        spawn { await self.enqueueNext(token: my) }
    }

    /// The item ended with nothing behind it.
    private func itemEnded() {
        switch content {
        case .music:
            countIfDue()
            if let ni = queue.next(auto: true) {
                spawn { await self.start(index: ni, at: 0) }
            } else {
                finish()
            }
        case .audiobook:
            if let line = timeline, part + 1 < line.parts.count {
                let next = part + 1
                spawn { await self.loadPart(next, offset: 0) }
            } else {
                if heard, let e = reporter.finished(now: Date()) { report(e) }
                finish()
            }
        case nil:
            break
        }
    }

    /// The end of the queue: paused at the end.
    private func finish() {
        ended = true
        isPlaying = false
        waiting = false
        time = duration
        syncChapter()
        publish()
    }

    /// The current item failed. Its URL is probed for the reason (web
    /// `verdict`): a passing one (no answer, 408, 429, 5xx) fetches it again
    /// where it was after `Retry-After` (at most `retryAfterMax`) or 1/2/4 s,
    /// up to 3 times; 401/403 reach the app. Anything else: music fetches the
    /// same track once more with a new URL after `freshRetryDelay`, then skips
    /// it (with «Не удалось воспроизвести трек — включаю следующий») and stops
    /// after 3 failures in a row; a book shows the error.
    private func itemFailed() {
        guard isPlaying, let deps = dependencies else { return }
        let my = token
        let url = currentURL
        spawn {
            var verdict: ProbeResult = .answer(status: 200, headers: [:])
            if let url, !url.isFileURL { verdict = await deps.probe(url) }
            guard my == self.token, self.isPlaying else { return }
            if let e = verdict.authError {
                deps.consume(e)
                self.stopWithError(AppModel.message(for: e))
                return
            }
            if verdict.isTransient, self.retries < Self.maxRetries {
                self.retries += 1
                self.waiting = true
                let wait = min(verdict.retryAfter ?? Self.retryDelays[self.retries - 1], Self.retryAfterMax)
                try? await Task.sleep(for: .seconds(wait))
                guard my == self.token, self.isPlaying else { return }
                await self.reload(at: self.time)
                return
            }
            // one more try of the same track before skipping: a new URL and key (a
            // restarted server forgets keys); on AirPlay a direct file the receiver cannot
            // decode (lossless FLAC) is asked as the transcoded fallback
            if self.content == .music, let t = self.currentTrack, self.freshTried != t.id, !(url?.isFileURL ?? true) {
                self.freshTried = t.id
                if self.engine.avPlayer?.isExternalPlaybackActive == true, self.currentKind == .direct {
                    self.trackKinds[t.id] = .transcoded
                } else {
                    self.trackKinds[t.id] = nil
                }
                self.log.info("retrying track \(t.id) once with a fresh URL")
                self.waiting = true
                try? await Task.sleep(for: .seconds(Self.freshRetryDelay))
                guard my == self.token, self.isPlaying else { return }
                await self.reload(at: self.time)
                return
            }
            await self.skipFailed()
        }
    }

    private func skipFailed() async {
        errors += 1
        retries = 0
        if content == .music, errors < Self.maxErrors, let ni = queue.next(auto: false), ni != queue.index {
            show(L10n.trackSkipped)
            await start(index: ni, at: 0)
            return
        }
        stopWithError(stoppedMessage)
    }

    private var stoppedMessage: String { content == .audiobook ? L10n.audiobookStopped : L10n.musicStopped }

    private static func isAuth(_ e: APIError) -> Bool {
        switch e {
        case .unauthorized, .forbidden: true
        default: false
        }
    }

    private func stopWithError(_ message: String) {
        isPlaying = false
        waiting = false
        engineStorage?.pause()
        error = message
        publish()
    }

    /// An error from outside the player (a failed «Перемешать» or star):
    /// shown like `stopWithError`'s, but what plays keeps playing and the
    /// player's own `error` stays. Gone after 4 s, so it never sticks over a
    /// queue that plays on (or over nothing).
    func showError(_ text: String) {
        toast = text
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            if self?.toast == text { self?.toast = nil }
        }
    }

    /// A passing notice from outside the player («Добавлено в «Дорога»»).
    func showNotice(_ text: String) { show(text) }

    /// A passing notice under the player, gone after 4 s.
    private func show(_ text: String) {
        notice = text
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            if self?.notice == text { self?.notice = nil }
        }
    }

    /// Fetches the current item again at `at` (seconds on `time`'s scale).
    private func reload(at: Double) async {
        switch content {
        case .music:
            await start(index: queue.index, at: at)
        case .audiobook:
            guard let line = timeline else { return }
            let loc = line.locate(Int64((at * 1000).rounded()))
            await loadPart(loc.part, offset: Double(loc.offsetMs) / 1000)
        case nil:
            return
        }
    }

    // MARK: the clock

    /// Reads the engine (twice a second while playing, and after every
    /// command): the clock, what was heard, the play count, the 10-second
    /// book save, the chapter on the lock screen and the sleep timer.
    public func tick(now: Date = Date()) {
        guard content != nil, let engine = engineStorage else { return }
        let pos = clockOffset + engine.currentTime
        let delta = pos - lastPos
        lastPos = pos
        if isPlaying && delta > 0 && delta < 2 {
            listened += delta
            heard = true
            if engine.status == .readyToPlay {
                // it really plays: the failure counters start over
                errors = 0
                retries = 0
                freshTried = nil
            }
        }
        // only what changed is written: a paused player's views stay as they are
        let at = absolute(pos)
        if time != at { time = at }
        let waits = isPlaying && error == nil && (engine.status != .readyToPlay || engine.isBuffering)
        if waiting != waits { waiting = waits }
        if content == .music {
            if duration <= 0, currentKind == .direct, engine.itemDuration.isFinite, engine.itemDuration > 0 {
                duration = engine.itemDuration
            }
            countIfDue()
        } else {
            if heard, let e = reporter.tick(positionSec: time, playing: isPlaying, now: now) { report(e) }
            syncChapter()
            if chapterIndex != shownChapter {
                shownChapter = chapterIndex
                publish()
            }
        }
        sleepTick(now: now)
    }

    /// Seconds into the item → `time` (music: the same; a book: on the whole book).
    private func absolute(_ itemSec: Double) -> Double {
        guard content == .audiobook, let line = timeline else { return itemSec }
        return Double(line.absolute(part: part, offsetMs: 0)) / 1000 + itemSec
    }

    private func countIfDue() {
        guard content == .music, !counted, let t = currentTrack, let deps = dependencies,
              PlayCounter.shouldCount(listenedSec: listened, durationSec: duration)
        else { return }
        counted = true
        let offline = deps.isOffline()
        let at = Date()
        spawn { await deps.plays.report(trackId: t.id, at: at, api: deps.api, offline: offline) }
    }

    private func report(_ event: ProgressEvent) {
        guard let deps = dependencies, let id = book?.card.id else { return }
        let offline = deps.isOffline()
        spawn { await deps.progress.report(event, itemId: id, userId: deps.userId, api: deps.api, offline: offline) }
    }

    // MARK: controls

    public func togglePlay() {
        if isPlaying { pause() } else { resume() }
    }

    public func pause() {
        guard content != nil else { return }
        isPlaying = false
        waiting = false
        engineStorage?.pause()
        tick()
        if content == .audiobook, heard, let e = reporter.pause(positionSec: time, now: Date()) { report(e) }
        publish()
    }

    /// «Играть»: after an error or the end of the queue the item is fetched again.
    public func resume() {
        guard content != nil, !isPlaying else { return }
        isPlaying = true
        let spoken = content == .audiobook
        if error != nil || ended || engine.status == .failed {
            AudioSessionConfig.activateForAudio(spoken: spoken)
            error = nil
            errors = 0
            retries = 0
            let at = ended ? 0 : time
            if content == .music, ended {
                spawn { await self.start(index: self.queue.index, at: 0) }
            } else {
                spawn { await self.reload(at: at) }
            }
            return
        }
        // the button and the lock screen flip now and the command goes straight to the player;
        // re-activating the session (slow over AirPlay) follows off the main thread
        engine.play()
        publish()
        Task.detached(priority: .userInitiated) { AudioSessionConfig.activateForAudio(spoken: spoken) }
    }

    /// «Следующий трек» (a book: the next chapter).
    public func next() async {
        switch content {
        case .music:
            countIfDue()
            if let ni = queue.next(auto: false) {
                await start(index: ni, at: 0)
            } else {
                pause()
                await seek(to: 0)
            }
        case .audiobook:
            await nextChapter()
        case nil:
            break
        }
    }

    /// «Предыдущий трек»: after 3 s the same track from the start (a book: chapters).
    public func previous() async {
        switch content {
        case .music:
            guard let pi = queue.previous(elapsed: time) else { return }
            if pi == queue.index {
                await seek(to: 0)
            } else {
                await start(index: pi, at: 0)
            }
        case .audiobook:
            await previousChapter()
        case nil:
            break
        }
    }

    public func nextChapter() async {
        guard let line = timeline, let i = line.chapterIndex(at: timeMs), i + 1 < line.chapters.count else { return }
        await seek(to: Double(line.chapters[i + 1].startMs) / 1000)
    }

    /// The chapter's start, or the previous chapter within its first 3 s.
    public func previousChapter() async {
        guard let line = timeline, let i = line.chapterIndex(at: timeMs) else {
            await seek(to: 0)
            return
        }
        let start = line.chapters[i].startMs
        let target = timeMs - start <= Int64(PlayQueue.restartAfter * 1000) && i > 0 ? line.chapters[i - 1].startMs : start
        await seek(to: Double(target) / 1000)
    }

    /// Seeks: music within the track, a book on the whole book (into another
    /// file when needed). A transcode is replaced by one that starts there.
    public func seek(to target: Double) async {
        guard content != nil, target.isFinite else { return }
        intent += 1
        let t = max(0, duration > 0 ? min(target, duration) : target)
        if content == .audiobook, let line = timeline {
            let loc = line.locate(Int64((t * 1000).rounded()))
            if loc.part != part || ended || opening {
                await loadPart(loc.part, offset: Double(loc.offsetMs) / 1000)
                return
            }
            await seekInItem(Double(loc.offsetMs) / 1000)
        } else {
            if ended {
                ended = false
                await start(index: queue.index, at: t)
                return
            }
            await seekInItem(t)
        }
        time = t
        syncChapter()
        publish()
    }

    private func seekInItem(_ local: Double) async {
        lastPos = local
        if !currentDecided {
            // the kind was left open (a busy server): ask again before seeking
            token += 1
            let my = token
            var src: Source?
            do {
                src = try await content == .audiobook ? partSource(part, startSec: local) : trackSource(index: queue.index, startSec: local)
            } catch let e as APIError where Self.isAuth(e) {
                // a 401 or the passwordless-remote 403 on the new probe reaches the app
                guard my == token else { return }
                dependencies?.consume(e)
                stopWithError(AppModel.message(for: e))
                return
            } catch {
                src = nil
            }
            guard my == token else { return }
            if let src, src.decided {
                currentDecided = true
                currentKind = src.kind
                currentIsTranscoded = src.kind == .transcoded
                currentIsLossy = src.lossy
                if src.kind == .transcoded {
                    dropEnqueued()
                    engine.removeUpcoming()
                    load(src, startSec: local)
                    if isPlaying { engine.play() }
                    return
                }
                spawn { await self.enqueueNext(token: my) }
            }
        }
        if currentKind == .transcoded {
            token += 1
            let my = token
            do {
                let src: Source
                if content == .audiobook {
                    src = try await partSource(part, startSec: local)
                } else {
                    src = try await trackSource(index: queue.index, startSec: local)
                }
                guard my == token else { return }
                dropEnqueued()
                load(src, startSec: local)
                if isPlaying { engine.play() }
            } catch {
                guard my == token else { return }
                loadFailed(error)
            }
        } else {
            await engine.seek(to: local)
        }
    }

    /// ±seconds (a book's −15 / +30, across its files).
    public func skip(_ delta: Double) async {
        await seek(to: time + delta)
    }

    /// An audiobook's speed (remembered); music always plays at 1×.
    public func setRate(_ r: Double) {
        guard content == .audiobook, let deps = dependencies else { return }
        let clamped = SpeedSteps.nearest(r)
        SpeedSteps.save(clamped, deps.defaults)
        setEngineRate(clamped)
        publish()
    }

    private func setEngineRate(_ r: Double) {
        rate = r
        engine.defaultRate = Float(r)
        if isPlaying, engine.rate > 0 { engine.play() }
    }

    /// «Повтор»: off → all → one.
    public func cycleRepeat() {
        queue.repeatMode = queue.repeatMode.next
        publishModes()
        requeue()
    }

    private func publishModes() {
        nowPlaying.setModes(shuffled: queue.isShuffled, repeatMode: queue.repeatMode)
    }

    public func setShuffle(_ on: Bool) {
        guard content == .music, on != queue.isShuffled else { return }
        queue = on ? queue.shuffled(seed: UInt64.random(in: 0...UInt64.max)) : queue.unshuffled()
        publishModes()
        requeue()
    }

    /// «Играть следующей».
    public func playNext(_ list: [TrackDTO]) async {
        guard content == .music, let deps = dependencies else { return }
        queue.playNext(await items(list, deps))
        requeue()
    }

    /// «Добавить в очередь».
    public func append(_ list: [TrackDTO]) async {
        guard content == .music, let deps = dependencies else { return }
        queue.append(await items(list, deps))
        requeue()
    }

    public func remove(at i: Int) async {
        guard content == .music, queue.items.indices.contains(i) else { return }
        let wasCurrent = i == queue.index
        queue.remove(at: i)
        if queue.items.isEmpty {
            stop()
        } else if wasCurrent {
            await start(index: queue.index, at: 0)
        } else {
            requeue()
        }
    }

    /// «Очистить»: drops every song after the one that plays.
    public func clearUpcoming() {
        guard content == .music, queue.index + 1 < queue.items.count else { return }
        for i in stride(from: queue.items.count - 1, to: queue.index, by: -1) { queue.remove(at: i) }
        requeue()
    }

    public func move(from: Int, to: Int) {
        guard content == .music else { return }
        queue.move(from: from, to: to)
        requeue()
    }

    /// Plays the queued song at `i` (a tap in «Очередь», web jumpTo); the order stays.
    public func jump(to i: Int) async {
        guard content == .music, queue.items.indices.contains(i), i != queue.index else { return }
        countIfDue()
        error = nil
        if !isPlaying {
            isPlaying = true
            AudioSessionConfig.activateForAudio(spoken: false)
        }
        await start(index: i, at: 0)
    }

    private func items(_ list: [TrackDTO], _ deps: AudioPlayerDependencies) async -> [QueueItem] {
        var out: [QueueItem] = []
        let files = await deps.local.localAudio(trackIds: list.map(\.id))
        for t in list {
            tracks[t.id] = t
            out.append(QueueItem(trackId: t.id, fileURL: files[t.id]))
        }
        return out
    }

    /// «В избранное» for the current track; only with the server reachable.
    public func toggleStar() async {
        guard let deps = dependencies, !deps.isOffline(), let t = currentTrack else { return }
        do {
            try await deps.api.setStar(id: t.id, on: !t.starred)
            tracks[t.id]?.starred = !t.starred
        } catch {
            deps.consume(error)
            log.error("star: \(String(describing: error), privacy: .public)")
        }
    }

    /// Empties the queue (sign-out, a profile switch): nothing plays on, is
    /// shown or is saved under the next profile.
    public func stop() {
        leaveCurrent()
        engineStorage?.unload()
        let repeatMode = queue.repeatMode
        queue = PlayQueue()
        queue.repeatMode = repeatMode
        content = nil
        tracks = [:]
        book = nil
        timeline = nil
        part = 0
        time = 0
        chapterIndex = nil
        duration = 0
        isPlaying = false
        waiting = false
        error = nil
        dropEnqueued()
        cancelSleep()
        nowPlaying.detach()
        AudioSessionConfig.deactivate()
    }

    // MARK: video

    /// A video starts: pause and hand the system controls over.
    public func yieldSession() {
        choice += 1
        guard content != nil else { return }
        pause()
        nowPlaying.detach()
    }

    /// The video closed: the lock screen shows the paused audio again.
    public func reclaimSession() {
        guard let content, !nowPlaying.isAttached else { return }
        nowPlaying.attach(mode: content == .audiobook ? .book : .music, to: self)
        publish()
    }

    // MARK: sleep timer

    public func setSleep(_ option: SleepOption, now: Date = Date()) {
        guard option != .off, content != nil else {
            cancelSleep()
            return
        }
        sleep = SleepTimer(option, now: now)
        sleepReached = false
        sleepIndex = queue.index
        sleepLastMs = timeMs
        if option == .endOfChapter {
            if content == .audiobook, let line = timeline {
                let i = line.chapterIndex(at: timeMs)
                sleepChapter = i
                sleepChapterEndMs = i.map { line.chapters[$0].endMs } ?? line.totalMs
            } else {
                sleepChapter = nil
                sleepChapterEndMs = Int64((duration * 1000).rounded())
            }
        }
        sleepTick(now: now)
    }

    private func cancelSleep() {
        sleep = nil
        sleepRemaining = nil
        sleepChapterEndMs = nil
        sleepChapter = nil
        engineStorage?.volume = 1
    }

    private func sleepTick(now: Date) {
        guard let sleep else { return }
        var reached = false
        if sleep.option == .endOfChapter {
            if content == .music {
                // music: the next track is the end of «the chapter»
                reached = queue.index != sleepIndex
            } else if let line = timeline, let end = sleepChapterEndMs, !sleepReached {
                let ms = timeMs
                let index = line.chapterIndex(at: ms)
                if index != sleepChapter {
                    let step = ms - sleepLastMs
                    if sleepLastMs < end, ms >= end - 1, step >= 0, Double(step) <= Double(Self.naturalStepMs) * max(rate, 1) {
                        sleepReached = true
                    } else {
                        // the listener jumped: the timer follows the new chapter
                        sleepChapter = index
                        sleepChapterEndMs = index.map { line.chapters[$0].endMs } ?? line.totalMs
                    }
                }
                sleepLastMs = ms
            }
            reached = reached || sleepReached
        }
        let left = reached ? 0 : sleep.remaining(now: now, positionMs: timeMs, chapterEndMs: sleepChapterEndMs,
                                                  rate: content == .audiobook ? rate : 1)
        guard let left else { return }
        if left <= 0 {
            cancelSleep()
            pause()
            return
        }
        sleepRemaining = left
        engineStorage?.volume = SleepTimer.fadeVolume(remaining: left)
    }

    // MARK: system controls

    func perform(_ command: RemoteCommand) {
        switch command {
        case .play: resume()
        case .pause: pause()
        case .togglePlayPause: togglePlay()
        case .nextTrack: spawn { await self.next() }
        case .previousTrack: spawn { await self.previous() }
        case .skipForward(let s): spawn { await self.skip(s) }
        case .skipBackward(let s): spawn { await self.skip(-s) }
        case .changePosition(let t): spawn { await self.seek(to: t) }
        case .changeRate(let r): setRate(r)
        case .setShuffle(let on): setShuffle(on)
        case .setRepeat(let mode):
            queue.repeatMode = mode
            publishModes()
            requeue()
        }
    }

    /// Publishes Now Playing: music shows the artist and album; a book its
    /// chapter as the artist line and the author as the album (web).
    private func publish() {
        guard nowPlaying.isAttached else { return }
        publishModes()
        let title: String
        var artist: String?
        var album: String?
        switch content {
        case .music:
            guard let t = currentTrack else { return }
            title = t.title
            artist = t.artist.isEmpty ? nil : t.artist
            album = t.album.isEmpty ? nil : t.album
        case .audiobook:
            guard let b = book else { return }
            title = b.card.title
            let authors = b.authors.joined(separator: ", ")
            artist = chapter?.title ?? (authors.isEmpty ? nil : authors)
            album = authors.isEmpty ? nil : authors
        case nil:
            return
        }
        nowPlaying.update(NowPlayingInfo(title: title, artist: artist, album: album, duration: duration, elapsed: time,
                                         rate: isPlaying ? rate : 0, defaultRate: rate))
    }

    // MARK: audio session (iOS)

    /// Interruptions (a call, Siri) resume when the system says so; the old
    /// route going away (headphones out) pauses.
    private func observeSession() {
        #if os(iOS)
        guard sessionObservers.isEmpty else { return }
        let center = NotificationCenter.default
        sessionObservers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init)
            let options = (note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt).map(AVAudioSession.InterruptionOptions.init)
            MainActor.assumeIsolated { self?.interrupted(type, options: options ?? []) }
        })
        sessionObservers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap(AVAudioSession.RouteChangeReason.init)
            MainActor.assumeIsolated {
                if reason == .oldDeviceUnavailable { self?.pause() }
            }
        })
        #endif
    }

    #if os(iOS)
    private func interrupted(_ type: AVAudioSession.InterruptionType?, options: AVAudioSession.InterruptionOptions) {
        switch type {
        case .began?:
            resumeAfterInterruption = isPlaying
            if isPlaying { pause() }
        case .ended?:
            if resumeAfterInterruption, options.contains(.shouldResume) { resume() }
            resumeAfterInterruption = false
        default:
            break
        }
    }
    #endif

    // MARK: tasks

    /// Runs `op` on the main actor; tests wait for every one with `settle`.
    private func spawn(_ op: @escaping @MainActor () async -> Void) {
        let id = UUID()
        tasks[id] = Task { [weak self] in
            await op()
            self?.tasks[id] = nil
        }
    }

    /// Waits for the background steps started so far (tests).
    func settle() async {
        while let (id, t) = tasks.first {
            await t.value
            tasks[id] = nil
        }
    }
}
