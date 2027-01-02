import Foundation
import Observation
import os
import SwiftUI
import VaultCore

/// What the video player needs from the app (AppModel builds it).
public struct VideoPlayerDependencies {
    public var api: APIClient
    public var userId: Int64
    public var progress: ProgressSync
    public var local: LocalMedia
    public var defaults: UserDefaults
    public var mediaKeys: MediaKeyProvider
    /// Fetches the keyed playlist while ffmpeg starts (no cookies, no Bearer).
    public var playlistSession: URLSession
    /// The app knows the server is unreachable: progress is only queued.
    public var isOffline: @MainActor () -> Bool
    /// A 401 or the remote-passwordless 403 reaches the app (`AppModel.consume`).
    public var consume: @MainActor (Error) -> Void
    public var caps: ClientCaps
    /// A kid profile: the player keeps an eye on its «Экранное время»
    /// (`GET /api/me/screen-time`): a toast five minutes before the end, a
    /// gentle stop at it (the server stops the stream there anyway).
    public var isKid: Bool
    /// Each series' last chosen tracks, shared by the app's players.
    public var memory: TrackMemory

    public init(api: APIClient, userId: Int64, progress: ProgressSync, local: LocalMedia, defaults: UserDefaults,
                mediaKeys: MediaKeyProvider, playlistSession: URLSession, isOffline: @escaping @MainActor () -> Bool,
                consume: @escaping @MainActor (Error) -> Void, caps: ClientCaps, isKid: Bool = false,
                memory: TrackMemory = TrackMemory()) {
        self.api = api
        self.userId = userId
        self.progress = progress
        self.local = local
        self.defaults = defaults
        self.mediaKeys = mediaKeys
        self.playlistSession = playlistSession
        self.isOffline = isOffline
        self.consume = consume
        self.caps = caps
        self.isKid = isKid
        self.memory = memory
    }
}

/// What the up-next card says.
public struct UpNextInfo: Sendable, Equatable {
    public var code: String
    public var title: String
}

/// One video on screen (web usePlayback + VideoPlayer): a saved copy or a
/// `/api/play` session (direct or HLS), the parts of a movie on one
/// timeline, the heartbeat, tracks, progress and the up-next card.
///
/// Positions: `time` is on the whole timeline (all parts), `fileTime` inside
/// the current part's file (subtitle cues use it). For HLS the stream's
/// t = 0 is `PlayResponse.startSec` of the part.
@MainActor @Observable
public final class VideoPlayerController: CommandTarget {
    public static let skip: Double = 10
    public static let upNextWindow: Double = 30
    static let audioPref = "vault.player.audioLang"
    static let subtitlePref = "vault.player.subLang"
    static let qualityPref = "vault.player.quality"
    /// What this device kept for «Пропускать сам» before the profile did
    /// (web `LEGACY_AUTO_SKIP`): it moves to the profile once (`adoptAutoSkip`).
    static let legacyAutoSkipRecapPref = "vault.player.autoSkipRecap"
    static let legacyAutoSkipIntroPref = "vault.player.autoSkipIntro"

    public let engine: PlayerEngine
    public let pip = PictureInPicture()
    @ObservationIgnored let deps: VideoPlayerDependencies
    /// The player left the screen (AppModel drops it and the command target).
    @ObservationIgnored public var onClose: (@MainActor () -> Void)?
    /// «Повторить» before anything was loaded (the item request failed).
    @ObservationIgnored public var reopen: (@MainActor () async -> Void)?
    /// The title is loaded and ready to play (the first frame is up), not stopped by an error.
    var isPlayable: Bool { readyHandled && engine.status == .readyToPlay && error == nil }
    /// The player is between two titles (the next episode is being loaded).
    var isSwitching: Bool { switching }
    /// «Смотреть вместе»: what the viewer did (play, pause, a seek), told to the session. Nothing the session
    /// itself does to the player comes through here (`setPlaying`, `seek(to:announce:)`).
    @ObservationIgnored var onTransport: (@MainActor (TogetherTransport) -> Void)?
    /// «Смотреть вместе»: asked before the player goes on to the next episode; false keeps it where it is (the
    /// session may not go there: the server's refusal is shown by the session).
    @ObservationIgnored var nextGate: (@MainActor (Int64) async -> Bool)?
    /// In a session an episode starts at its start, at the place everybody is told, not where this profile left it.
    @ObservationIgnored var syncedStart = false
    /// Until then a rate of 0 that the player did not ask for is not a pause of the viewer's (the audio session
    /// was just changed for the voice).
    @ObservationIgnored private var systemPauseShield: Date?
    /// Start playing once ready (off for demo screenshots).
    @ObservationIgnored public var autoplay = true
    @ObservationIgnored public var heartbeatInterval: Duration = .seconds(20)
    @ObservationIgnored let nowPlaying = VideoNowPlaying()

    // MARK: what plays

    public private(set) var item: ItemDetail?
    public private(set) var title = ""
    public private(set) var subtitle: String?
    /// The episode after this one (a series).
    public private(set) var next: Episode?
    @ObservationIgnored private var series: ItemDetail?
    @ObservationIgnored private var parts: [MediaFile] = []
    @ObservationIgnored private var localVideo: LocalVideo?
    /// The saved copy's segments fetched again (`refreshSaved`).
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    /// What plays when it is not a library file (a stream of an addon or an input).
    @ObservationIgnored private(set) var stream: WayStream?
    /// The stream offered while this one has no picture yet; a later stall offers nothing.
    private(set) var instead: OfferInstead?
    private var timeline = VideoTimeline(parts: [])
    public private(set) var part = 0

    // MARK: «Семья»

    /// The other profiles' places in the video that plays (library files only; none for a kid or a saved copy).
    public private(set) var familyPlaces: [FamilyMember] = []
    /// Where this profile was before it jumped to someone's place («Вернуться к 12:40»), seconds.
    public private(set) var familyBack: Double?
    @ObservationIgnored private var familyTask: Task<Void, Never>?

    // MARK: the session

    public private(set) var response: PlayResponse?
    @ObservationIgnored private var sessionId: String?
    @ObservationIgnored private var segmentsWritten = 0
    /// Bumped by every load: answers for an older load are dropped.
    @ObservationIgnored private var token = 0
    /// Where to land in the item once it is ready (item seconds).
    @ObservationIgnored private var pendingSeek: Double = 0
    /// The pending seek must land on its frame (a skip pill's), not a keyframe.
    @ObservationIgnored private var pendingSeekExact = false
    /// `pendingSeek` was given to the engine as the start position (`load(_:startAt:)`):
    /// once ready the player is already there, and only a start that did not take is seeked.
    @ObservationIgnored private var pendingSeekStarted = false
    /// A seek made while `load` was opening the stream (item seconds): it wins over the offset `load` was given.
    @ObservationIgnored private var seekDuringLoad: (offset: Double, exact: Bool)?
    /// Engine seeks under way: the clock still reads the old place, so the
    /// skip pills do not act on it (a resume seek over a recap at 0:00).
    @ObservationIgnored private var seeksInFlight = 0
    @ObservationIgnored private var readyHandled = false
    /// The ready handler has run to its end for the loaded item: the first
    /// seek is done and a saved copy's own tracks are read.
    @ObservationIgnored private(set) var readySettled = false
    @ObservationIgnored private var pausedAt: Date?
    /// The engine played since the controller asked it to: a rate of 0 after
    /// that, while `wantsPlay`, is a pause the system made.
    @ObservationIgnored private var sawPlaying = false
    @ObservationIgnored private var engineFailures = 0
    @ObservationIgnored private var audioChoice: Int?
    /// «Усиление диалогов» as sent with `/api/play`: auto until switched in this player, then
    /// on or off; kept across seeks and next episodes.
    @ObservationIgnored private var dialogueChoice = "auto"
    /// The part `audioChoice` belongs to (a stream index means nothing in another file).
    @ObservationIgnored private var audioChoicePart = -1
    /// The part `audio` (the last play answer's list) belongs to.
    @ObservationIgnored private var audioListPart = -1
    /// The audio that played last, carried to the next part by title, then language.
    @ObservationIgnored private var lastAudio: TrackChoice?
    /// The profile's track defaults, its choices in this series and the
    /// files' subtitle offsets (`GET /api/items/{id}/track-prefs`).
    @ObservationIgnored private(set) var trackPrefs = TrackPrefs()
    /// The subtitles chosen in this player: they outrank what was remembered.
    @ObservationIgnored private var chosenSubtitle: SubtitleChoice?
    /// What was chosen in this player for the series (a movie: itself), over the episodes.
    @ObservationIgnored private var chosen: (titleId: Int64, tracks: SeriesTracks)?
    /// A saved copy's own tracks, in the engine's order.
    @ObservationIgnored private var savedAudio: [AudioTrack] = []
    @ObservationIgnored private var savedSubs: [SubTrack] = []
    /// The last choice sent to the server, a track or «Пропускать сам» (the
    /// next episode waits for it).
    @ObservationIgnored private var rememberTask: Task<Void, Never>?
    /// «Субтитры раньше / позже» set in this player, by file id.
    @ObservationIgnored private var offsets: [Int64: Int] = [:]
    /// A changed offset waits this long for the next press before it is saved.
    @ObservationIgnored var offsetSaveDelay: Duration = .milliseconds(800)
    @ObservationIgnored private var offsetSave: (fileId: Int64, ms: Int, task: Task<Void, Never>)?
    /// The offset's own background step (the wait, then the write): `work` stays the player's.
    @ObservationIgnored private(set) var offsetWork: Task<Void, Never>?
    /// The image subtitle (`SubTrack.burnIn`) the viewer chose: the server burns it into the picture.
    @ObservationIgnored private(set) var burnChoice: Int?
    /// A `/api/play` + playlist wait is running: the old item's failure is not ours to recover.
    @ObservationIgnored private var loadInFlight = false
    /// The `/api/play` of that load is answered (`response` is its own): the playlist is waited for.
    @ObservationIgnored private var loadAnswered = false
    /// Every `/api/play` body sent (tests and the app tests read it).
    @ObservationIgnored public private(set) var playRequests: [PlayRequest] = []

    // MARK: on screen

    /// The resolved start on the timeline.
    public private(set) var startSec: Double = 0
    public private(set) var time: Double = 0
    /// The picture's size (zero until the item knows it): the subtitles sit
    /// at the bottom edge of the frame.
    public private(set) var videoSize: CGSize = .zero
    public private(set) var fileTime: Double = 0
    /// The end of what can be seeked to without a new session (timeline seconds).
    public private(set) var reachableEnd: Double = 0
    /// The scrub previews of the file playing (`GET /api/files/{id}/trickplay`):
    /// nil until the server has made them, for a saved copy and for a film in
    /// parts (its timeline spans several files; web VideoPlayer.tsx).
    private(set) var trickplay: TrickplayPreview?
    @ObservationIgnored private var trickplayTask: Task<Void, Never>?
    /// Playing, or asked to play (the chrome's icon).
    public private(set) var wantsPlay = false
    public private(set) var waiting = true
    /// «Не удалось воспроизвести»; `errorDetail` says why.
    public private(set) var error: String?
    public private(set) var errorDetail: String?
    public private(set) var audio: [AudioTrack] = []
    public private(set) var audioIndex = -1
    public private(set) var subtitles: [SubTrack] = []
    /// A saved copy's own subtitle options.
    public private(set) var localSubtitles: [String] = []
    /// The engine's option behind each row of `localSubtitles` (the rows leave out the «CC» of an
    /// addon's stream, so a row's place is not its option's); empty: row n is option n.
    private var legibleRows: [Int] = []
    /// A saved copy's audio tracks (AVMediaSelection) and the one that plays.
    public private(set) var localAudio: [String] = []
    public private(set) var localAudioIndex = -1
    public private(set) var subIndex = -1
    public private(set) var cues: [Cue] = []
    /// «Субтитры раньше / позже» of the part's file, ms (positive: later).
    public private(set) var subtitleOffsetMs = 0
    public private(set) var quality = "auto"
    public private(set) var qualityInfo: QualityInfo?
    /// The qualities of an addon's stream, and the one that plays (nil: it offers none to choose).
    public private(set) var streamQuality: StreamQuality?
    /// The AirPlay receiver's name while the video plays there.
    public private(set) var externalRoute: String?
    public var upNextDismissed = false
    public private(set) var isClosed = false
    /// The recap, intro and credits pills of the part that plays.
    public private(set) var skips = SkipTracker() {
        // the tracker is stepped on every tick: what the chrome asks of it is kept apart
        didSet {
            if hasSkipSegments != skips.hasSegments { hasSkipSegments = skips.hasSegments }
            if skipCounting != skips.isCounting { skipCounting = skips.isCounting }
        }
    }
    private(set) var hasSkipSegments = false
    /// An automatic skip is waiting: the pill's fill is drawn between the ticks too.
    private(set) var skipCounting = false
    /// «Пропускать сам»: the profile's, read with the track prefs of each
    /// episode (the server keeps it for every device). An older server keeps
    /// none: the choice then holds for this player only.
    public private(set) var autoSkip = AutoSkip()
    /// The player is going on to the next episode: the old file's skip state
    /// is gone and its clock is not stepped (it still reads the old credits).
    private var switching = false

    // MARK: screen time (a kid's)

    /// Minutes left, while the five-minute toast shows.
    public private(set) var screenWarning: Int?
    /// The kid's stop message: the day's time is over or outside the hours.
    public private(set) var screenOver: String?
    /// How often an open player asks again (a bonus, a limit changed).
    @ObservationIgnored public var screenPollInterval: Duration = .seconds(30)
    /// How long the toast stays.
    @ObservationIgnored var screenToastFor: Duration = .seconds(8)
    @ObservationIgnored private var screenTask: Task<Void, Never>?
    @ObservationIgnored private var screenWarned = false
    static let screenWarnSec: Int64 = 5 * 60

    @ObservationIgnored private var reporter = ProgressReporter(durationSec: 0)
    @ObservationIgnored private var heartbeatTask: Task<Void, Never>?
    @ObservationIgnored private var subtitleTask: Task<Void, Never>?
    /// The latest background step (tests await it with `settle`).
    @ObservationIgnored var work: Task<Void, Never>?
    /// The final save and `DELETE /api/hls` after close.
    @ObservationIgnored public private(set) var closeTask: Task<Void, Never>?
    @ObservationIgnored private let log = Logger(subsystem: AppIdentifiers.logSubsystem, category: "player")

    public init(dependencies: VideoPlayerDependencies, engine: PlayerEngine) {
        deps = dependencies
        self.engine = engine
        engine.onChange = { [weak self] event in self?.engineChanged(event) }
    }

    public var total: Double { timeline.total }
    private var partCount: Int { localVideo?.parts.count ?? parts.count }
    public var isLocal: Bool { localVideo != nil }

    /// «Смотреть вместе» may start here: a library title (a saved copy too), not an addon's stream. The session
    /// syncs by the place in the title, and its others stream the title's default files; a copy of other files
    /// streams once in the session (`followSessionFiles`).
    public var canWatchTogether: Bool { item != nil && stream == nil }

    /// The saved copy is of the files a session streams (the title's default ones), so places in it are the
    /// session's. A copy saved before its files were recorded counts when its parts last as the server's do.
    var localCopyFitsSession: Bool {
        guard let localVideo, let item else { return false }
        return Self.copyFits(localVideo, sessionFiles: PlaybackParts.select(item.files))
    }

    /// How far a saved copy's part may differ in length from the server's file and still be the same file.
    static let copyLengthSlackMs: Int64 = 2_000

    static func copyFits(_ copy: LocalVideo, sessionFiles: [MediaFile]) -> Bool {
        guard !sessionFiles.isEmpty, copy.parts.count == sessionFiles.count else { return false }
        if !copy.fileIds.isEmpty { return copy.fileIds == sessionFiles.map(\.id) }
        return zip(copy.partDurationsMs, sessionFiles).allSatisfy { saved, file in
            guard let server = file.durationMs, server > 0 else { return false }
            return abs(saved - server) <= copyLengthSlackMs
        }
    }

    /// In a session: a saved copy of other files than the session's gives way to the stream, at the same place
    /// (the host started the session on it). A fitting copy, or a stream, stays as it is.
    func followSessionFiles() async {
        guard !isClosed, let item, localVideo != nil, !localCopyFitsSession, !deps.isOffline() else { return }
        let place = currentAbsolute()
        if let e = reporter.close(positionSec: place, now: Date()) { report(e) }
        engine.pause()
        await start(item: item, fileIndex: 0, fromStart: false, series: series, at: place)
    }
    /// A stream the player plays as it is, whose answer lists no audio or
    /// subtitles of its own: the choices are the stream's (AVMediaSelection),
    /// as for a saved copy. Set with each answer.
    private(set) var streamSelectsInEngine = false
    /// The audio and subtitle choices are read from, and made in, the player's
    /// own media selection (a saved copy, or such a stream), not the server's lists.
    var selectsInEngine: Bool { localVideo != nil || streamSelectsInEngine }

    // MARK: start

    /// Plays `item` (a movie or an episode). `fileIndex` picks the version
    /// among alternative files; numbered parts all play in order.
    /// `seriesLoad`: the episode's series still on its way (awaited here
    /// along with the player's own requests, when `series` is not given).
    public func start(item: ItemDetail, fileIndex: Int, fromStart: Bool, series: ItemDetail? = nil,
                      seriesLoad: Task<ItemDetail?, Never>? = nil, at place: Double? = nil) async {
        reset()
        stream = nil
        self.item = item
        self.series = series
        (title, subtitle) = Self.titles(item, series: series)
        next = Self.nextEpisode(after: item.id, in: series)
        loadFamily(item)
        let chosen = item.files.indices.contains(fileIndex) ? item.files[fileIndex].id : nil
        parts = PlaybackParts.select(item.files, chosenId: chosen)
        quality = deps.defaults.string(forKey: Self.qualityPref).flatMap { TrackLabels.qualities.contains($0) ? $0 : nil } ?? "auto"
        let prefsLoad = loadTrackPrefs(itemId: item.id)
        // the server's position is asked for meanwhile too, not after them
        let progressLoad = fromStart || place != nil ? nil : loadProgress(itemId: item.id)
        localVideo = await deps.local.localVideo(itemId: item.id)
        let offline = deps.isOffline()
        if syncedStart, !offline, !localCopyFitsSession {
            // in a session a copy of other files would be off the others' places: the title streams
            localVideo = nil
        }
        trackPrefs = await prefsLoad.value
        if offline {
            autoSkip = savedAutoSkip
        } else {
            adoptAutoSkip(trackPrefs.prefs.autoSkip)
        }
        if series == nil, let loaded = await seriesLoad?.value, !isClosed {
            self.series = loaded
            (title, subtitle) = Self.titles(item, series: loaded)
            next = Self.nextEpisode(after: item.id, in: loaded)
        }
        if offline, item.kind == "episode" {
            // without the server only a saved episode plays next, and only the very next one
            next = await deps.local.savedNextEpisode(after: item.id)
        }
        recallTracks(item)
        if !offline, localVideo != nil { refreshSaved(itemId: item.id) }
        audioChoice = nil
        audioChoicePart = -1
        audioListPart = -1
        lastAudio = nil
        guard !isClosed else { return }
        timeline = localVideo.map { VideoTimeline(parts: $0.partDurationsMs) } ?? VideoTimeline(files: parts)
        reporter = makeReporter(durationSec: timeline.total)
        startSec = fromStart ? 0 : await resumePoint(item, remote: await progressLoad?.value, chosen: place)
        // closed while the spinner showed: no audio session, no remote commands
        guard !isClosed else { return }
        time = startSec
        startScreenGuard()
        AudioSessionConfig.activateForVideo()
        nowPlaying.attach(to: self)
        nowPlaying.setArtwork(Self.artwork(item, series: self.series, offline: offline), local: deps.local, api: deps.api)
        guard partCount > 0 else {
            showError(APIError.notFound(nil))
            return
        }
        let loc = timeline.locate(startSec)
        await load(part: loc.part, offset: loc.offset, replace: nil)
    }

    /// Plays a stream that is not a library file, as `start(item:)` plays a
    /// movie: one part, no skip pills, no up-next card. It starts where the
    /// stream says (or at `position`, a stream that takes the place of another),
    /// and its position goes back to where it came from.
    public func start(stream: WayStream, at position: Double? = nil) async {
        reset()
        self.stream = stream
        instead = stream.instead
        item = nil
        series = nil
        (title, subtitle) = (stream.title, stream.subtitle)
        next = nil
        // one part: the stream itself, its length known or read from it once it plays
        parts = [MediaFile(id: 0, name: stream.title, size: 0, durationMs: stream.durationMs > 0 ? stream.durationMs : nil)]
        localVideo = nil
        trackPrefs = TrackPrefs()
        quality = stream.choosesQuality
            ? deps.defaults.string(forKey: Self.qualityPref).flatMap { TrackLabels.qualities.contains($0) ? $0 : nil } ?? "auto"
            : "auto"
        audioChoice = nil
        audioChoicePart = -1
        audioListPart = -1
        lastAudio = nil
        guard !isClosed else { return }
        timeline = VideoTimeline(files: parts)
        reporter = makeReporter(durationSec: timeline.total)
        startSec = position ?? Self.resume(positionSec: stream.startSec, total: timeline.total)
        time = startSec
        startScreenGuard()
        AudioSessionConfig.activateForVideo()
        nowPlaying.attach(to: self)
        nowPlaying.setArtwork(.init(refs: [stream.poster]), local: deps.local, api: deps.api)
        await load(part: 0, offset: startSec, replace: nil)
    }

    /// Another stream of the same title (another voice-over or source, chosen in the
    /// way's own sheet) in place of this one, from where this one is: the old one's
    /// position is saved and its session let go, the new one opens at that position.
    func switchStream(to new: WayStream) {
        guard !isClosed, let old = stream else { return }
        let position = currentAbsolute()
        if let e = reporter.close(positionSec: position, now: Date()) { report(e) }
        engine.pause()
        let prior = work
        work = Task {
            await prior?.value
            await old.release()
            guard !self.isClosed else { return }
            await self.start(stream: new, at: position)
        }
    }

    /// A reporter at the pace of what plays.
    private func makeReporter(durationSec: Double) -> VaultCore.ProgressReporter {
        var made = VaultCore.ProgressReporter(durationSec: durationSec, interval: stream?.reportEvery ?? VaultCore.ProgressReporter.interval)
        // a look at someone's place goes on across a new session (another part, a restart)
        made.hold = reporter.hold
        return made
    }

    /// The item could not be opened (AppModel's request failed).
    public func showError(_ error: Error) {
        deps.consume(error)
        waiting = false
        heartbeatTask?.cancel()
        self.error = L10n.playFailed
        errorDetail = AppModel.message(for: error)
        // a refused play or stream of a kid: was it the time?
        if deps.isKid, case .forbidden? = error as? APIError {
            work = Task { await self.checkScreenTime() }
        }
    }

    // MARK: screen time

    /// Asks for the kid's screen time now and every `screenPollInterval`.
    private func startScreenGuard() {
        screenTask?.cancel()
        screenWarned = false
        guard deps.isKid else { return }
        screenTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.checkScreenTime()
                let interval = self.screenPollInterval
                try? await Task.sleep(for: interval)
            }
        }
    }

    /// `GET /api/me/screen-time`, applied: no news without the server.
    func checkScreenTime() async {
        guard deps.isKid, !isClosed, !deps.isOffline() else { return }
        let status: ScreenTimeStatus
        do {
            status = try await deps.api.screenTime()
        } catch {
            log.info("screen time: \(String(describing: error), privacy: .public)")
            return
        }
        guard !isClosed else { return }
        applyScreenTime(status)
    }

    /// The toast once when five minutes (or less) are left; the stop (the
    /// video pauses, the panel says why) when the server says it is over.
    func applyScreenTime(_ status: ScreenTimeStatus) {
        guard status.limited else {
            screenOver = nil
            return
        }
        let v = status.video
        guard v.allowed else {
            screenOver = v.message ?? L10n.screenTimeOverFallback
            screenWarning = nil
            if wantsPlay && error == nil { togglePlay() }
            heartbeatTask?.cancel()
            return
        }
        screenOver = nil
        guard let rem = v.remainingSec, rem <= Self.screenWarnSec, !screenWarned else { return }
        screenWarned = true
        screenWarning = max(1, Int((Double(max(rem, 0)) / 60).rounded(.up)))
        let hold = screenToastFor
        Task { [weak self] in
            try? await Task.sleep(for: hold)
            self?.screenWarning = nil
        }
    }

    private func reset() {
        token += 1
        familyTask?.cancel()
        familyPlaces = []
        familyBack = nil
        reporter.hold = nil
        heartbeatTask?.cancel()
        subtitleTask?.cancel()
        trickplayTask?.cancel()
        trickplayTask = nil
        refreshTask?.cancel()
        refreshTask = nil
        trickplay = nil
        response = nil
        sessionId = nil
        segmentsWritten = 0
        readyHandled = false
        readySettled = false
        sawPlaying = false
        pendingSeek = 0
        pendingSeekExact = false
        pendingSeekStarted = false
        seekDuringLoad = nil
        pausedAt = nil
        engineFailures = 0
        error = nil
        errorDetail = nil
        audio = []
        audioIndex = -1
        subtitles = []
        localSubtitles = []
        savedAudio = []
        savedSubs = []
        legibleRows = []
        localAudio = []
        localAudioIndex = -1
        streamSelectsInEngine = false
        subIndex = -1
        burnChoice = nil
        cues = []
        flushOffset()
        offsets = [:]
        subtitleOffsetMs = 0
        chosenSubtitle = nil
        trackPrefs = TrackPrefs()
        qualityInfo = nil
        streamQuality = nil
        instead = nil
        upNextDismissed = false
        skips = SkipTracker()
        part = 0
        wantsPlay = autoplay
        waiting = true
    }

    /// The newest of the server's position and this device's queued one,
    /// compared in server time; the resume rules of the web (not under 10 s,
    /// not past 92 %, whole seconds). A `chosen` place (a Family member's own mark, just put back on the
    /// server) is where it starts, whatever this device queued.
    private func resumePoint(_ item: ItemDetail, remote: ServerProgress?, chosen: Double? = nil) async -> Double {
        if let chosen { return max(0, chosen.rounded(.down)) }
        var best: (positionMs: Int64, durationMs: Int64, at: Date, finished: Bool)?
        if let r = remote, let at = r.updatedAt {
            best = (r.positionMs, r.durationMs, at, r.finished)
        }
        if let q = await deps.progress.queuedNewer(itemId: item.id, userId: deps.userId, than: best?.at, where: { $0.positionMs != nil }) {
            best = (q.positionMs ?? 0, q.durationMs ?? 0, q.at, false)
        }
        guard let best else { return timeline.resumeSec(progress: item.progress) }
        guard !best.finished else { return 0 }
        let total = timeline.total > 0 ? timeline.total : Double(best.durationMs) / 1000
        return Self.resume(positionSec: Double(best.positionMs) / 1000, total: total)
    }

    /// The server's position of the item, asked for while the player gets
    /// ready; nil without the server (a saved copy starts from what this
    /// device knows).
    private func loadProgress(itemId: Int64) -> Task<ServerProgress?, Never> {
        let api = deps.api
        let offline = deps.isOffline()
        let log = log
        return Task {
            guard !offline else { return nil }
            do {
                return try await api.progress(itemId: itemId)
            } catch {
                log.info("progress unavailable: \(String(describing: error), privacy: .public)")
                return nil
            }
        }
    }

    static func resume(positionSec t: Double, total: Double) -> Double {
        guard t >= 10, total <= 0 || t / total < VideoTimeline.finished else { return 0 }
        return t.rounded(.down)
    }

    /// The profile's track prefs for the item, asked for while the player
    /// gets ready; nothing known without the server (a saved copy, an
    /// older server): this device's choices and the files' defaults.
    private func loadTrackPrefs(itemId: Int64) -> Task<TrackPrefs, Never> {
        let api = deps.api
        let offline = deps.isOffline()
        let pending = rememberTask
        let log = log
        return Task {
            guard !offline else { return TrackPrefs() }
            // the choice made in the episode before comes first (the next one plays with it)
            await pending?.value
            do {
                return try await api.trackPrefs(itemId: itemId)
            } catch {
                log.info("track prefs unavailable: \(String(describing: error), privacy: .public)")
                return TrackPrefs()
            }
        }
    }

    /// The audio a part starts with, among its own tracks: the voice that
    /// played in the part before, the series' one, this device's or the
    /// profile's language (TrackPicker).
    private func audioFor(_ f: MediaFile) -> Int? {
        let device = deps.defaults.string(forKey: Self.audioPref).map { wanted in { (lang: String) in TrackLabels.langKey(lang) == wanted } }
        return TrackPicker.audio(f.audio, series: lastAudio ?? trackPrefs.series?.audio, prefs: trackPrefs.prefs, device: device)
    }

    /// The series an episode's tracks are remembered for.
    private func seriesId(of item: ItemDetail) -> Int64? {
        item.kind == "episode" ? item.card.seriesId ?? series?.id : nil
    }

    /// The series' tracks of this start: what was chosen in this player, else what the server says, else
    /// what the app last knew (a failed ask, an older server, offline).
    private func recallTracks(_ item: ItemDetail) {
        let sid = seriesId(of: item)
        if chosen?.titleId != sid ?? item.id { chosen = (sid ?? item.id, SeriesTracks()) }
        var tracks = trackPrefs.series ?? SeriesTracks()
        if let sid { tracks = tracks.over(deps.memory[userId: deps.userId, seriesId: sid]) }
        tracks = (chosen?.tracks ?? SeriesTracks()).over(tracks)
        guard !tracks.isEmpty else { return }
        trackPrefs.series = tracks
        if let sid { deps.memory[userId: deps.userId, seriesId: sid] = tracks }
    }

    /// The part's library file of a saved copy.
    private var savedFile: MediaFile? {
        let id = localVideo.flatMap { $0.fileIds.indices.contains(part) ? $0.fileIds[part] : nil }
        return item?.files.first { $0.id == id } ?? (parts.indices.contains(part) ? parts[part] : nil)
    }

    /// The copy's subtitle options as tracks. The copy keeps their languages only: the titles and «forced»
    /// are the file's own, where its text tracks line up with the options.
    static func savedSubtitles(_ options: [MediaOption], file: MediaFile?) -> [SubTrack] {
        let text = file?.subs.filter { !$0.burnIn } ?? []
        let aligned = text.count == options.count && zip(text, options).allSatisfy {
            TrackPicker.trackLang(lang: $0.lang, title: $0.title) == TrackPicker.trackLang(lang: $1.lang, title: $1.name)
        }
        return options.enumerated().map { i, o in
            SubTrack(index: i, codec: "", lang: o.lang, title: aligned ? text[i].title : o.name, forced: aligned && text[i].forced, url: "")
        }
    }

    /// A saved copy starts with what a stream of it would (TrackPicker), among the tracks it carries.
    private func pickSaved(_ audible: [MediaOption], _ legible: [MediaOption]) async {
        savedAudio = audible.enumerated().map {
            AudioTrack(index: $0, codec: "", lang: $1.lang, title: $1.name, default: $0 == localAudioIndex)
        }
        savedSubs = Self.savedSubtitles(legible, file: savedFile)
        let device = deps.defaults.string(forKey: Self.audioPref).map { wanted in { (lang: String) in TrackLabels.langKey(lang) == wanted } }
        if let want = TrackPicker.audio(savedAudio, series: lastAudio ?? trackPrefs.series?.audio, prefs: trackPrefs.prefs, device: device),
           want != localAudioIndex {
            localAudioIndex = want
            await engine.selectAudible(want)
        }
        let playing = savedAudio.first { $0.index == localAudioIndex }
        if let playing { lastAudio = TrackChoice(playing) }
        subIndex = subtitleAmong(savedSubs, audio: playing)
        if subIndex >= 0 { await engine.selectLegible(subIndex) }
    }

    // MARK: loading

    /// Loads `part` at `offset` (seconds into the part): the saved file, or a
    /// new `/api/play` session (replacing `replace` on the server).
    private func load(part p: Int, offset: Double, replace: String?) async {
        token += 1
        let my = token
        heartbeatTask?.cancel()
        part = p
        readyHandled = false
        readySettled = false
        sawPlaying = false
        loadInFlight = false
        loadAnswered = false
        seekDuringLoad = nil
        waiting = true
        error = nil
        errorDetail = nil
        time = timeline.absolute(part: p, offset: offset)
        if let localVideo {
            guard localVideo.parts.indices.contains(p) else { return }
            // the segments kept with the saved copy (fetched again meanwhile when online)
            updateSkips(part: p, segments: localVideo.segments(part: p))
            pendingSeek = offset
            engine.load(localVideo.parts[p])
            return
        }
        guard parts.indices.contains(p) else { return }
        // the server replaces (or already lost) the old session: stop playing it
        if response != nil { engine.pause() }
        loadInFlight = true
        defer { if my == token { loadInFlight = false } }
        if audioChoicePart != p {
            audioChoice = audioFor(parts[p])
            audioChoicePart = p
        }
        // an audio file beside the video goes by its id too (a new file shifts the positions)
        var audioSrc: String?
        if let choice = audioChoice, choice >= AudioTrack.externalBase {
            let tracks = audioListPart == p && !audio.isEmpty ? audio : parts[p].audio
            audioSrc = tracks.first { $0.index == choice }?.src
        }
        // «Экономия трафика»: 480p and its caps, whatever «Качество» says (an addon's own stream names its qualities itself)
        let saver = dataSaverOn
        let body = PlayRequest(caps: DataSaver.caps(deps.caps, on: saver), audioIndex: audioChoice, audioSrc: audioSrc, startSec: max(0, offset),
                               quality: DataSaver.effectiveQuality(quality, on: saver), replaceSession: replace, burnSubtitle: burnChoice,
                               // an addon's own stream does not go through the play endpoints
                               enhanceDialogue: stream?.choosesQuality == false ? nil : dialogueChoice)
        #if DEBUG
        playRequests.append(body) // read by tests only
        #endif
        let r: PlayResponse
        do {
            if let stream {
                r = try await stream.open(body)
            } else {
                r = try await deps.api.play(fileId: parts[p].id, body)
            }
        } catch {
            guard my == token else { return }
            log.error("play failed: \(error.logDescription, privacy: .public)")
            showError(error)
            return
        }
        guard my == token, !isClosed else {
            if let stale = r.hlsSessionId { stopSession(stale) }
            return
        }
        response = r
        loadAnswered = true
        sessionId = r.hlsSessionId
        streamSelectsInEngine = stream.map { !$0.choosesQuality } == true && r.audio.isEmpty && r.subtitles.isEmpty
        segmentsWritten = 0
        if let d = r.durationMs, d > 0, timeline.parts.indices.contains(p), abs(timeline.parts[p] - d) > 500 {
            var ds = timeline.parts
            ds[p] = d
            timeline = VideoTimeline(parts: ds)
            reporter = makeReporter(durationSec: timeline.total)
        }
        updateSkips(part: p, segments: r.segments)
        if stream == nil { loadTrickplay(fileId: parts[p].id) }
        let audioChanged = audioIndex != r.audioIndex
        audio = r.audio
        audioListPart = p
        audioIndex = r.audioIndex
        if r.audioIndex >= 0 { audioChoice = r.audioIndex }
        if let playing = r.audio.first(where: { $0.index == r.audioIndex }) { lastAudio = TrackChoice(playing) }
        qualityInfo = r.quality
        streamQuality = r.streamQuality
        // the addon's own quality is what a restart asks for again
        if let q = r.streamQuality { quality = q.current }
        if stream == nil { showOffset(of: parts[p].id) }
        if subtitles != r.subtitles {
            subtitles = r.subtitles
            pickSubtitle()
        } else if audioChanged && chosenSubtitle == nil {
            // «Если звук не на моём языке»: another voice may want other subtitles
            pickSubtitle()
        }
        // a far seek meanwhile: this session is not waited for
        if await reloadForSeek(r) { return }
        guard my == token, !isClosed else { return }
        do {
            let keyed = try await deps.mediaKeys.keyed(await absoluteURL(r.url))
            if r.isHLS {
                // AVPlayer gives up on a 503; the server sends one until the first segment exists
                try await PlaylistWaiter.wait(url: keyed, using: deps.playlistSession)
            }
            guard my == token, !isClosed else { return }
            if await reloadForSeek(r) { return }
            guard my == token, !isClosed else { return }
            let target = seekDuringLoad?.offset ?? offset
            // a copied video starts on the keyframe before the position asked for
            pendingSeek = r.isHLS ? max(0, target - r.startSec) : target
            pendingSeekExact = seekDuringLoad?.exact ?? false
            seekDuringLoad = nil
            // a stream played as it is opens at the position (the resume): no seek after it is ready
            pendingSeekStarted = stream != nil && !r.isHLS && pendingSeek > 0.3
            if pendingSeekStarted {
                engine.load(keyed, startAt: pendingSeek)
            } else {
                engine.load(keyed)
            }
            if sessionId != nil { startHeartbeat() }
        } catch {
            guard my == token else { return }
            log.error("stream not ready: \(error.logDescription, privacy: .public)")
            showError(error)
        }
    }

    /// The seek made while `r` was being opened lands outside what `r` plays: one new session for the last such
    /// seek. False when there is nothing to do.
    private func reloadForSeek(_ r: PlayResponse) async -> Bool {
        guard r.isHLS, let first = seekDuringLoad?.offset else { return false }
        let my = token
        let session = HLSSession(startSec: r.startSec)
        // the count of a finished file's session is not known yet
        if r.hlsComplete, session.needsRestart(target: first, segmentsReady: segmentsWritten) { await refreshSegments() }
        guard my == token, !isClosed, let target = seekDuringLoad?.offset,
              session.needsRestart(target: target, segmentsReady: segmentsWritten) else { return false }
        await load(part: part, offset: target, replace: sessionId)
        return true
    }

    /// The pills follow the part's segments; what was skipped by itself
    /// stays decided for the whole file (a new session or another part).
    private func updateSkips(part p: Int, segments: [PlaySegment]) {
        let duration = timeline.parts.indices.contains(p) ? Double(timeline.parts[p]) / 1000 : 0
        skips.setPart(p, segments: segments, durationSec: duration, hasNext: next != nil && p == partCount - 1)
    }

    /// A saved copy played with the server there: its segments and next
    /// episode are fetched again (the server finds them some time after the
    /// download) and the pills follow them at once.
    private func refreshSaved(itemId: Int64) {
        let local = deps.local
        let api = deps.api
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            guard let fresh = await local.refreshSaved(itemId: itemId, api: api) else { return }
            guard let self, !self.isClosed, self.item?.id == itemId, var current = self.localVideo else { return }
            current.fileIds = fresh.fileIds
            current.segments = fresh.segments
            self.localVideo = current
            self.updateSkips(part: self.part, segments: current.segments(part: self.part))
        }
    }

    /// The server-relative URL on the active address (a query is kept as is).
    private func absoluteURL(_ relative: String) async -> URL {
        let pieces = relative.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        let url = await deps.api.url(String(pieces[0]))
        guard pieces.count == 2, var c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        c.percentEncodedQuery = String(pieces[1])
        return c.url ?? url
    }

    /// Re-requests the session at the current position (the old one is gone).
    func reload() async {
        let loc = timeline.locate(currentAbsolute())
        await load(part: loc.part, offset: loc.offset, replace: nil)
    }

    /// A new session here (audio or quality changed, or a far seek).
    private func restartHere() async {
        let loc = timeline.locate(currentAbsolute())
        await load(part: loc.part, offset: loc.offset, replace: sessionId)
    }

    private func stopSession(_ id: String) {
        let api = deps.api
        let log = log
        Task {
            do {
                try await api.stopHLS(id)
            } catch {
                log.info("stop session: \(String(describing: error), privacy: .public)")
            }
        }
    }

    // MARK: heartbeat

    private func startHeartbeat() {
        heartbeatTask?.cancel()
        heartbeatTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let interval = self?.heartbeatInterval else { return }
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled, let self else { return }
                await self.heartbeat()
            }
        }
    }

    /// `PUT /api/hls/{id}`. A 404 (idle end, or the profile started this film
    /// elsewhere) silently reloads at the current position.
    public func heartbeat() async {
        guard let sid = sessionId, !isClosed else { return }
        let my = token
        do {
            let status = try await deps.api.touchHLS(sid)
            if my == token { segmentsWritten = status.segments }
        } catch let e as APIError {
            guard my == token, case .notFound = e else { return } // offline: no news, the next beat asks again
            log.info("session \(sid, privacy: .public) gone: reloading")
            // its own task: the reload cancels the heartbeat loop it runs from
            let t = Task { await self.reload() }
            work = t
            await t.value
        } catch {
            log.info("heartbeat: \(String(describing: error), privacy: .public)")
        }
    }

    // MARK: engine

    private func engineChanged(_ event: PlayerEngineEvent) {
        guard !isClosed else { return }
        switch event {
        case .status:
            switch engine.status {
            case .readyToPlay where !readyHandled:
                readyHandled = true
                let t = token
                work = Task { await self.becameReady(token: t) }
            case .failed:
                engineFailed()
            default:
                break
            }
        case .time:
            tick()
        case .ended:
            work = Task { await self.partEnded() }
        case .external:
            externalRoute = engine.isExternalPlaybackActive ? AudioSessionConfig.externalRouteName() : nil
        }
    }

    private func becameReady(token t: Int) async {
        seeksInFlight += 1
        if response?.isHLS == true {
            if pendingSeek > 0.3 {
                await engine.seek(to: pendingSeek, exact: true)
            } else if engine.currentTime > 1 {
                // AVPlayer opens a growing EVENT playlist at its live edge
                await engine.seek(to: 0, exact: true)
            }
        } else if pendingSeek > 0.3, !(pendingSeekStarted && engine.currentTime >= pendingSeek * 0.5) {
            // (an engine that opened at the position is there already: nothing to seek)
            await engine.seek(to: pendingSeek, exact: pendingSeekExact)
        }
        seeksInFlight -= 1
        pendingSeek = 0
        pendingSeekExact = false
        pendingSeekStarted = false
        guard t == token, !isClosed else { return }
        engineFailures = 0
        if selectsInEngine {
            if streamSelectsInEngine {
                // An addon lists the subtitle files it has; the «CC» AVFoundation adds to an HLS master that
                // says nothing of captions shows nothing, so it is not offered (a saved copy's options are
                // all its own). The stream's own renditions (EXT-X-MEDIA SUBTITLES) stay.
                let options = await engine.legibleMediaOptions()
                legibleRows = options.indices.filter { !options[$0].closedCaptions }
                localSubtitles = legibleRows.map { options[$0].displayName }
            } else {
                localSubtitles = await engine.legibleOptions()
                legibleRows = []
            }
            await engine.selectLegible(nil)
            // a device copy's tracks by their voice-overs' names (the display name is only language and codec)
            let audible = await engine.audibleMediaOptions()
            localAudio = audible.map(\.name)
            localAudioIndex = await engine.selectedAudible() ?? (localAudio.isEmpty ? -1 : 0)
            guard t == token, !isClosed else { return }
            if localVideo != nil {
                let legible = await engine.legibleMediaOptions()
                guard t == token, !isClosed else { return }
                await pickSaved(audible, legible)
                guard t == token, !isClosed else { return }
            }
        }
        readySettled = true
        learnDuration()
        if wantsPlay { engine.play() }
        tick()
    }

    /// A stream that did not say how long it is: the player reads it once
    /// the stream is ready, so the timeline and the position reports have a length.
    private func learnDuration() {
        guard stream != nil, timeline.total <= 0 else { return }
        let seconds = engine.itemDuration
        guard seconds.isFinite, seconds > 0 else { return }
        timeline = VideoTimeline(parts: [Int64((seconds * 1000).rounded())])
        reporter = makeReporter(durationSec: seconds)
    }

    /// The server's segment count now (the heartbeat's answer, out of turn).
    private func refreshSegments() async {
        guard let sid = sessionId else { return }
        let my = token
        if let status = try? await deps.api.touchHLS(sid), my == token { segmentsWritten = status.segments }
    }

    /// Within this of the end, a failed item counts as the end: a complete
    /// playlist may list a last sliver ffmpeg never wrote.
    static let endSlack: Double = 15

    /// AVPlayer failed the item: the end of the film, else one silent reload,
    /// then the error.
    private func engineFailed() {
        guard !loadInFlight else { return } // the old item; the new load replaces it
        if response?.hlsComplete == true, total > 0, currentAbsolute() >= total - Self.endSlack {
            work = Task { await self.partEnded() }
            return
        }
        guard engineFailures < 1, localVideo == nil else {
            showError(APIError.server(status: 0, message: nil))
            return
        }
        engineFailures += 1
        work = Task { await self.reload() }
    }

    private func partEnded() async {
        guard !isClosed else { return }
        if part + 1 < partCount {
            await load(part: part + 1, offset: 0, replace: sessionId)
            return
        }
        wantsPlay = false
        if let e = reporter.finished(now: Date()) { report(e) }
        if upNext != nil && !upNextDismissed {
            await playNext()
        } else {
            close()
        }
    }

    /// The position on the timeline right now.
    func currentAbsolute() -> Double {
        guard readyHandled, engine.status == .readyToPlay else { return time }
        let inFile = (response?.isHLS == true ? response!.startSec : 0) + engine.currentTime
        return timeline.absolute(part: part, offset: inFile)
    }

    /// Reads the engine (about twice a second while playing): the clock,
    /// the reachable range, the waiting state, the 10-second progress beat
    /// and Now Playing.
    public func tick(now: Date = Date()) {
        guard !isClosed else { return }
        if readyHandled, engine.status == .readyToPlay {
            let start = response?.isHLS == true ? response!.startSec : 0
            // only what changed is written: a paused player's views stay as they are
            let at = start + engine.currentTime
            if fileTime != at { fileTime = at }
            let absolute = timeline.absolute(part: part, offset: at)
            if time != absolute { time = absolute }
            var reachable = total
            if response?.isHLS == true {
                let end = response?.hlsComplete == true
                    ? Double(segmentsWritten) * HLSSession(startSec: 0).segmentSec
                    : engine.seekableTimeRanges.last?.upperBound ?? 0
                reachable = min(total, timeline.absolute(part: part, offset: start + max(end, engine.currentTime)))
            }
            if reachableEnd != reachable { reachableEnd = reachable }
        }
        if readyHandled, engine.status == .readyToPlay, error == nil, wantsPlay {
            if engine.rate > 0 {
                sawPlaying = true
            } else if sawPlaying, !nearItemEnd {
                systemPaused(now: now)
            }
        } else if onTransport != nil, readyHandled, engine.status == .readyToPlay, error == nil, !wantsPlay, !switching,
                  engine.rate > 0, screenOver == nil {
            // «Смотреть вместе»: the PiP window's Play (or an AirPlay remote's) started the engine without asking the
            // controller; alone, the player stays as it always was
            systemPlayed()
        }
        let waits = error == nil && (!readyHandled || (wantsPlay && engine.isBuffering))
        if waiting != waits { waiting = waits }
        if instead != nil, !waits, error == nil { instead = nil }
        // real playback only fills the credits' countdown: not a stall, not a pause
        if readyHandled, !switching, seeksInFlight == 0, engine.status == .readyToPlay, error == nil,
           let action = skips.advance(time: fileTime, now: now, playing: engine.rate > 0 && !engine.isBuffering, autoSkip: automaticSkips) {
            perform(action, automatic: true)
        }
        if let size = engine.avPlayer?.currentItem?.presentationSize, size.width > 0, size != videoSize { videoSize = size }
        if let e = reporter.tick(positionSec: time, playing: engine.rate > 0, now: now) { report(e) }
        nowPlaying.update(title: title, subtitle: subtitle, duration: total, elapsed: time, rate: engine.rate)
    }

    /// AVPlayer paused on its own: a call or Siri, AirPods taken out, the
    /// PiP window's or an AirPlay remote's pause. The controller follows, so
    /// the lock screen's Play resumes, the chrome shows Play, the pause is
    /// reported and counts for the idle-session reload.
    private func systemPaused(now: Date) {
        // the audio session was just changed for the voice: the player stopped with it, the viewer did not
        if let until = systemPauseShield {
            if now < until {
                engine.play()
                return
            }
            systemPauseShield = nil
        }
        sawPlaying = false
        wantsPlay = false
        pausedAt = now
        if let e = reporter.pause(positionSec: currentAbsolute(), now: now) { report(e) }
        // the lock screen's, the headset's and the PiP window's pause are the viewer's: everybody pauses
        onTransport?(.pause)
    }

    /// AVPlayer started on its own while the controller was paused: the PiP window's Play, an AirPlay remote's. The
    /// controller follows, as for `systemPaused`, so the chrome shows Pause and, in a session, everybody plays.
    private func systemPlayed() {
        wantsPlay = true
        sawPlaying = true
        pausedAt = nil
        onTransport?(.play)
    }

    /// The player plays on if it was playing: the audio session changed under it (a category change may stop the
    /// engine), and this is not a pause.
    func keepPlaying() {
        guard !isClosed, error == nil, wantsPlay, readyHandled, engine.status == .readyToPlay, engine.rate == 0 else { return }
        engine.play()
    }

    /// For the next `seconds` a stop the player did not ask for is put right (the audio session changes for the
    /// voice), not taken for the viewer's pause.
    func shieldFromSystemPause(for seconds: TimeInterval) {
        systemPauseShield = Date().addingTimeInterval(seconds)
    }

    /// The item stops at its end by itself (`.ended` follows): not a pause.
    private var nearItemEnd: Bool {
        let d = engine.itemDuration
        if d.isFinite, d > 0 { return engine.currentTime >= d - 1 }
        return total > 0 && time >= total - 1
    }

    private func report(_ event: ProgressEvent) {
        if let stream {
            Task { await stream.report(event) }
            return
        }
        guard let id = item?.id else { return }
        let deps = deps
        let offline = deps.isOffline()
        lastReport = Task {
            let sent = await deps.progress.report(event, itemId: id, userId: deps.userId, api: deps.api, offline: offline)
            // the app thought the server was there and it is not: the position waits in the queue, and
            // the app starts probing, so the back-online flush follows without a relaunch
            if sent.unreachable { deps.consume(APIError.offline) }
        }
    }

    /// The latest position on its way to the queue and the server (`closeTask` waits for it: at the end of
    /// a video the player closes at once, and what follows it, «Продолжить», must see that position).
    @ObservationIgnored private var lastReport: Task<Void, Never>?

    // MARK: «Продолжить на TV»

    /// What «Продолжить на TV» hands to the TV `deviceKey` (empty: only whether there is anything): a library
    /// title and the place, or an addon's stream with its play-ref. nil: nothing a TV could play (the core's
    /// input player, an addon's stream before its ref came, nothing loaded).
    public func sendPayload(to deviceKey: String = "") async -> SendBody? {
        let online = await stream?.sendOnline?()
        return Self.sendBody(deviceKey: deviceKey, itemId: item?.id, isStream: stream != nil, online: online,
                             positionSec: currentAbsolute())
    }

    static func sendBody(deviceKey: String, itemId: Int64?, isStream: Bool, online: SendOnline?, positionSec: Double) -> SendBody? {
        let ms = Int64((max(positionSec.isFinite ? positionSec : 0, 0) * 1000).rounded())
        if isStream {
            guard let online else { return nil }
            return SendBody(deviceKey: deviceKey, online: online, positionMs: ms)
        }
        guard let itemId, itemId > 0 else { return nil }
        return SendBody(deviceKey: deviceKey, itemId: itemId, positionMs: ms)
    }

    /// Pauses if it plays (a send to a TV: the TV goes on from here).
    public func pause() {
        if wantsPlay { togglePlay() }
    }

    // MARK: controls

    public func togglePlay() {
        toggle(announce: true)
    }

    /// Starts or pauses as the session says: not told back to it.
    func setPlaying(_ on: Bool) {
        if on != wantsPlay { toggle(announce: false) }
    }

    private func toggle(announce: Bool) {
        guard !isClosed, error == nil else { return }
        // stopped by «Экранное время»: nothing starts it again (the remote
        // commands and the keys come here too)
        guard screenOver == nil || wantsPlay else { return }
        if wantsPlay {
            wantsPlay = false
            sawPlaying = false
            engine.pause()
            pausedAt = Date()
            if let e = reporter.pause(positionSec: currentAbsolute(), now: Date()) { report(e) }
            if announce { onTransport?(.pause) }
        } else {
            wantsPlay = true
            if announce { onTransport?(.play) }
            let pausedFor = pausedAt.map { Date().timeIntervalSince($0) } ?? 0
            pausedAt = nil
            if let r = response, r.isHLS, HLSSession(startSec: r.startSec).needsReloadAfterPause(pausedFor: pausedFor) {
                // the server likely ended the idle session (120 s)
                work = Task { await self.reload() }
            } else if readyHandled {
                engine.play()
            }
        }
        tick()
    }

    /// The session moved to another title (`itemId`): the next episode this player knows, or the item asked for
    /// (the same series). It starts at its start; the session's own place is then followed.
    func follow(itemId: Int64) async {
        guard !isClosed, item?.id != itemId else { return }
        if next?.id == itemId {
            await playNext(following: true)
            return
        }
        guard !switching else { return }
        switching = true
        defer { switching = false }
        if let e = reporter.close(positionSec: currentAbsolute(), now: Date()) { report(e) }
        if let sid = sessionId { stopSession(sid) }
        sessionId = nil
        heartbeatTask?.cancel()
        engine.pause()
        do {
            let detail = try await deps.api.item(id: itemId)
            await start(item: detail, fileIndex: 0, fromStart: true, series: series)
        } catch {
            if let saved = await deps.local.savedItem(id: itemId) {
                await start(item: saved, fileIndex: 0, fromStart: true, series: series)
            } else {
                showError(error)
            }
        }
    }

    /// ±10 s (Mac ←/→).
    public func step(_ direction: Int) {
        let target = currentAbsolute() + Double(direction) * Self.skip
        work = Task { await self.seek(to: target) }
    }

    /// Seeks on the whole timeline. Past what the server has transcoded
    /// (+30 s) or before the session's start, a new session replaces this one.
    /// `exact` lands on the frame (a skip pill: a keyframe before a segment's
    /// end would leave playback inside it), else on a keyframe near it.
    public func seek(to target: Double, exact: Bool = false) async {
        await seek(to: target, exact: exact, announce: true)
    }

    /// `announce` false: a seek of the session's own (following the shared place), not told back to it.
    func seek(to target: Double, exact: Bool = false, announce: Bool) async {
        guard !isClosed, error == nil else { return }
        // any other seek ends the way back from a look at someone's place
        if familyBack != nil, reporter.hold.map({ abs(target - $0.from) > 1 }) ?? true { familyBack = nil }
        // A stream that has no length to read (an endless playlist) has no end to hold the target to: 0 would send
        // every skip to the start.
        let t = total > 0 ? min(max(0, target), max(0, total - 0.5)) : max(0, target)
        let loc = timeline.locate(t)
        time = t
        if announce { onTransport?(.seek(t)) }
        if loadInFlight, loc.part == part {
            // the stream is still being opened: `load` starts it there
            seekDuringLoad = (loc.offset, exact)
            // its playlist may take the server up to 30 s: a place it will not show is asked for now
            if loadAnswered, let r = response { _ = await reloadForSeek(r) }
            return
        }
        guard loc.part == part, response != nil || localVideo != nil else {
            await load(part: loc.part, offset: loc.offset, replace: sessionId)
            return
        }
        if let r = response, r.isHLS {
            let session = HLSSession(startSec: r.startSec)
            if r.hlsComplete, session.needsRestart(target: loc.offset, segmentsReady: segmentsReady()) {
                // the count is up to 20 s old: ask before restarting
                await refreshSegments()
            }
            if session.needsRestart(target: loc.offset, segmentsReady: segmentsReady()) {
                await load(part: loc.part, offset: loc.offset, replace: sessionId)
                return
            }
            guard readyHandled else {
                pendingSeek = loc.offset - r.startSec
                pendingSeekExact = exact
                return
            }
            seeksInFlight += 1
            await engine.seek(to: loc.offset - r.startSec, exact: exact)
            seeksInFlight -= 1
        } else {
            guard readyHandled else {
                pendingSeek = loc.offset
                pendingSeekExact = exact
                return
            }
            seeksInFlight += 1
            await engine.seek(to: loc.offset, exact: exact)
            seeksInFlight -= 1
        }
        tick()
    }

    // MARK: «Семья»

    /// Asks for the other profiles' places in `item` while the player gets ready.
    private func loadFamily(_ item: ItemDetail) {
        guard !deps.isKid, !deps.isOffline(), item.id > 0 else { return }
        let api = deps.api
        let id = item.id
        familyTask = Task { [weak self] in
            let list = try? await api.family(itemId: id)
            guard let self, !Task.isCancelled, let list else { return }
            self.familyPlaces = list.filter { $0.hasPlace(in: id) && $0.positionMs > 0 }
        }
    }

    /// Goes to another profile's place in this video. The position saved
    /// meanwhile stays this profile's own until playback goes on from there
    /// (`FamilyHold`); the menu offers the way back.
    public func jumpToFamily(_ userId: Int64) async {
        guard let m = familyPlaces.first(where: { $0.userId == userId }) else { return }
        let at = Double(m.positionMs) / 1000
        // a second jump keeps the way back to where this profile was before the first
        let mine = familyBack ?? reporter.hold?.pos ?? currentAbsolute()
        reporter.hold = FamilyHold(pos: mine, from: at)
        familyBack = mine
        await seek(to: at)
    }

    /// «Вернуться к …»: back to where this profile was before it looked at someone's place.
    public func returnFromFamily() async {
        guard let back = familyBack else { return }
        reporter.hold = nil
        familyBack = nil
        await seek(to: back)
    }

    /// The menu's rows.
    var familyRows: [TracksModel.FamilyRow] {
        familyPlaces.map { TracksModel.FamilyRow(id: $0.userId, name: FamilyText.name($0), place: L10n.clock(Double($0.positionMs) / 1000)) }
    }

    /// Segments the server has written: the heartbeat's count or what the
    /// playlist already lists, whichever is more.
    private func segmentsReady() -> Int {
        // a complete (VOD) playlist is seekable to the end from the start
        guard response?.hlsComplete != true else { return segmentsWritten }
        let end = engine.seekableTimeRanges.last?.upperBound ?? 0
        let session = HLSSession(startSec: 0)
        return max(segmentsWritten, Int((end / session.segmentSec).rounded(.down)))
    }

    #if DEBUG
    /// Demo mode: the saved clip as if it had two dubs and subtitles. The
    /// names go in once the clip is ready and its own (empty) lists are
    /// read, as for any saved copy; set earlier, that read would replace
    /// them. A clip that never gets ready (10 s) is named anyway.
    func demoTracks() async {
        for _ in 0..<200 where !readySettled && !isClosed { try? await Task.sleep(for: .milliseconds(50)) }
        guard !isClosed else { return }
        localAudio = DemoTrackNames.audio
        localAudioIndex = 0
        localSubtitles = DemoTrackNames.subtitles
    }

    /// Demo screenshots (`-VaultCaption 1`): a two-line cue over the whole
    /// clip, drawn by the app's overlay (the saved clip's own subtitles are
    /// AVPlayer's), so the caption's place can be seen.
    func demoCaption() {
        cues = [Cue(start: 0, end: .greatestFiniteMagnitude, text: "A two-line caption\nover the picture.")]
    }

    /// Demo screenshots (`-VaultPill skip|next`): the pill stays up, to see its place.
    var demoPill: SkipPill?
    #endif

    public func chooseAudio(_ index: Int) async {
        if selectsInEngine {
            guard localAudio.indices.contains(index), index != localAudioIndex else { return }
            localAudioIndex = index
            await engine.selectAudible(index)
            if localVideo != nil, savedAudio.indices.contains(index) {
                let t = savedAudio[index]
                deps.defaults.set(TrackLabels.langKey(t.lang), forKey: Self.audioPref)
                lastAudio = TrackChoice(t)
                remember(.audio(TrackChoice(t)))
            }
            return
        }
        guard index != audioIndex, let t = audio.first(where: { $0.index == index }) else { return }
        deps.defaults.set(TrackLabels.langKey(t.lang), forKey: Self.audioPref)
        remember(.audio(TrackChoice(t)))
        audioChoice = index
        audioChoicePart = part
        await restartHere()
    }

    /// «Усиление диалогов»: a new session here with the same audio track.
    public func chooseDialogue(_ on: Bool) async {
        guard !selectsInEngine, response?.dialogue != nil else { return }
        dialogueChoice = on ? "on" : "off"
        await restartHere()
    }

    public func chooseQuality(_ q: String) async {
        // an addon's stream: one of the qualities it offered, played again from here
        if let offered = streamQuality, stream?.choosesQuality == false {
            guard q != offered.current, offered.options.contains(q) else { return }
            quality = q
            await restartHere()
            return
        }
        guard q != quality, TrackLabels.qualities.contains(q) else { return }
        deps.defaults.set(q, forKey: Self.qualityPref)
        quality = q
        await restartHere()
    }

    /// «Озвучка и источник…»: the way's own choice, over the player (an addon's stream).
    public func chooseSource() {
        guard !isClosed else { return }
        stream?.chooseSource?(self)
    }

    /// −1 turns subtitles off. Image subtitles (`burnIn`) cannot be chosen.
    public func chooseSubtitle(_ index: Int) async {
        if selectsInEngine {
            subIndex = localSubtitles.indices.contains(index) ? index : -1
            await engine.selectLegible(subIndex >= 0 ? (legibleRows.indices.contains(subIndex) ? legibleRows[subIndex] : subIndex) : nil)
            guard localVideo != nil else { return }
            if subIndex < 0 {
                deps.defaults.set("", forKey: Self.subtitlePref)
                chosenSubtitle = .off
                remember(.subtitlesOff)
            } else if savedSubs.indices.contains(subIndex) {
                let s = savedSubs[subIndex]
                deps.defaults.set(TrackLabels.langKey(s.lang), forKey: Self.subtitlePref)
                chosenSubtitle = .track(TrackChoice(s))
                remember(.subtitle(TrackChoice(s)))
            }
            return
        }
        let wasBurnt = burnChoice != nil
        if index < 0 {
            deps.defaults.set("", forKey: Self.subtitlePref)
            chosenSubtitle = .off
            remember(.subtitlesOff)
            burnChoice = nil
            selectSubtitle(-1)
            if wasBurnt { await restartHere() }
            return
        }
        guard let s = subtitles.first(where: { $0.index == index }) else { return }
        if s.burnIn {
            // an image track: a new session with it burnt into the picture
            guard burnChoice != index else { return }
            subtitleTask?.cancel()
            cues = []
            burnChoice = index
            subIndex = index
            await restartHere()
            return
        }
        guard s.url != nil else { return }
        burnChoice = nil
        deps.defaults.set(TrackLabels.langKey(s.lang), forKey: Self.subtitlePref)
        chosenSubtitle = .track(TrackChoice(s))
        remember(.subtitle(TrackChoice(s)))
        selectSubtitle(index)
        if wasBurnt { await restartHere() }
    }

    /// What was chosen in this player, in the series, on this device, else
    /// the profile's defaults (TrackPicker, as the web VideoPlayer).
    private func pickSubtitle() {
        guard burnChoice == nil else { return }
        selectSubtitle(subtitleAmong(subtitles, audio: audio.first { $0.index == audioIndex }))
    }

    private func subtitleAmong(_ subs: [SubTrack], audio playing: AudioTrack?) -> Int {
        let series: TrackChoice?
        let off: Bool
        switch chosenSubtitle {
        case .off?: (series, off) = (nil, true)
        case .track(let c)?: (series, off) = (c, false)
        case nil: (series, off) = (trackPrefs.series?.subtitle, trackPrefs.series?.subtitlesOff ?? false)
        }
        let device: TrackPicker.Device? = deps.defaults.string(forKey: Self.subtitlePref).map { want in
            want.isEmpty ? .off : .lang { TrackLabels.langKey($0) == want }
        }
        return TrackPicker.subtitle(subs, audio: playing, series: series, seriesOff: off, prefs: trackPrefs.prefs, device: device)
    }

    /// A choice in the menu, kept for the series on the server (episodes only).
    private func remember(_ choice: RememberedTrack) {
        guard let item else { return }
        chosen?.tracks.apply(choice)
        guard item.kind == "episode" else { return }
        if let sid = seriesId(of: item) {
            var kept = deps.memory[userId: deps.userId, seriesId: sid] ?? SeriesTracks()
            kept.apply(choice)
            deps.memory[userId: deps.userId, seriesId: sid] = kept
        }
        guard !deps.isOffline() else { return }
        let api = deps.api
        let previous = rememberTask
        let log = log
        rememberTask = Task {
            await previous?.value
            do {
                try await api.rememberTrack(itemId: item.id, choice)
            } catch {
                log.info("remember track: \(String(describing: error), privacy: .public)")
            }
        }
    }

    // MARK: «Субтитры раньше / позже»

    /// The part's file now plays: its offset (set here, else the server's).
    private func showOffset(of fileId: Int64) {
        if let p = offsetSave, p.fileId != fileId { flushOffset() }
        subtitleOffsetMs = offsets[fileId] ?? trackPrefs.offset(fileId: fileId)
    }

    /// Moves the subtitles to `ms` (positive: later) for the part's file; it
    /// shows at once and is saved for the profile after the last press.
    public func setSubtitleOffset(_ ms: Int) {
        guard localVideo == nil, stream == nil, parts.indices.contains(part) else { return }
        let fileId = parts[part].id
        let v = TrackPicker.clampOffset(ms)
        guard v != subtitleOffsetMs else { return }
        subtitleOffsetMs = v
        offsets[fileId] = v
        offsetSave?.task.cancel()
        let delay = offsetSaveDelay
        let t = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.flushOffset()
        }
        offsetSave = (fileId, v, t)
        offsetWork = t
        AccessibilityNotification.Announcement(L10n.subtitleOffsetValue(v)).post()
    }

    /// Sends the offset still waiting (the part changes, the player closes).
    private func flushOffset() {
        guard let p = offsetSave else { return }
        offsetSave = nil
        p.task.cancel()
        guard !deps.isOffline() else { return }
        let api = deps.api
        let log = log
        let t = Task {
            do {
                _ = try await api.setSubtitleOffset(fileId: p.fileId, ms: p.ms)
            } catch {
                log.info("subtitle offset: \(String(describing: error), privacy: .public)")
            }
        }
        offsetWork = t
    }

    private func selectSubtitle(_ index: Int) {
        subtitleTask?.cancel()
        cues = []
        guard index >= 0, let path = subtitles.first(where: { $0.index == index })?.url else {
            subIndex = -1
            return
        }
        subIndex = index
        let api = deps.api
        let log = log
        let t = Task { [weak self] in
            do {
                // a long extraction comes in parts: show the cues so far, ask for more
                while true {
                    let part = try await api.subtitlePart(path: path)
                    let cues = await VideoPlayerController.parseCues(part.text)
                    guard let me = self, !Task.isCancelled, me.subIndex == index else { return }
                    me.cues = cues
                    guard part.partial else { return }
                    try await Task.sleep(for: .seconds(part.retryAfter))
                }
            } catch {
                log.error("subtitles: \(error.logDescription, privacy: .public)")
            }
        }
        subtitleTask = t
        work = t
    }

    /// A film's cues are a thousand regex matches: parsed off the main actor.
    @concurrent
    nonisolated private static func parseCues(_ text: String) async -> [Cue] {
        VTT.parse(text)
    }

    /// The cue lines shown now.
    public var activeCueLines: [String] {
        cues.active(at: fileTime - Double(subtitleOffsetMs) / 1000).map(\.text)
    }

    /// «Повторить».
    public func retry() async {
        error = nil
        errorDetail = nil
        if item == nil && stream == nil {
            await reopen?()
        } else {
            engineFailures = 0
            await reload()
        }
    }

    /// The app went to the background: save the position (PiP keeps playing).
    public func enteredBackground() {
        if let e = reporter.background(positionSec: currentAbsolute(), now: Date()) { report(e) }
    }

    // MARK: skip segments

    /// The pill on screen now (`controlsShown`: the chrome is up).
    public func skipPill(controlsShown: Bool, now: Date = Date()) -> SkipPill? {
        guard error == nil, readyHandled, !switching else { return nil }
        #if DEBUG
        if let demoPill { return demoPill }
        #endif
        return skips.pill(time: fileTime, now: now, controlsShown: controlsShown)
    }

    /// «Вступление пропущено · Вернуть» while it shows.
    public func skipNote(now: Date = Date()) -> SkipNote? {
        error == nil ? skips.note(now: now) : nil
    }

    /// A tap on a skip pill.
    public func activateSkip(_ pill: SkipPill) {
        guard let action = skips.activate(pill) else { return }
        perform(action)
    }

    /// «Смотреть титры»: the up-next card comes back in the last 30 s.
    public func dismissCredits() {
        skips.dismissCredits()
    }

    /// «Вернуть» after an automatic skip.
    public func undoSkip() {
        guard let back = skips.undo() else { return }
        perform(.seek(back))
    }

    /// «Пропускать сам»: one kind on or off, for this player at once and for
    /// the profile on the server (every device), sending only that kind. A
    /// refusal (an older server, no connection) leaves the choice with this
    /// player; the next episode's prefs bring the server's word back.
    public func setAutoSkip(_ kind: PlaySegment.Kind, _ on: Bool) {
        autoSkip.set(kind, on)
        saveAutoSkip(autoSkip)
        guard !deps.isOffline() else {
            // sent with the next player opened online (`adoptAutoSkip`)
            Self.storeAutoSkip(autoSkip, deps.defaults, key: autoSkipPendingKey)
            return
        }
        // a choice made offline and not sent yet (this player opened offline): it follows this change, so the next
        // player opened online sends the choice as it is now, not as it was offline
        if Self.storedAutoSkip(deps.defaults, key: autoSkipPendingKey) != nil {
            Self.storeAutoSkip(autoSkip, deps.defaults, key: autoSkipPendingKey)
        }
        let api = deps.api
        let previous = rememberTask
        let log = log
        rememberTask = Task {
            await previous?.value
            do {
                _ = try await api.setAutoSkip(kind, on)
            } catch {
                log.info("auto skip: \(String(describing: error), privacy: .public)")
            }
        }
    }

    /// What the server says about the profile's «Пропускать сам» (nil: it
    /// says nothing, keep this player's). What this device kept before the
    /// profile did goes to the profile once, when it has chosen nothing
    /// itself (the web does the same); a refused save leaves it for the next
    /// player.
    private func adoptAutoSkip(_ server: AutoSkip?) {
        guard let server else { return }
        if let pending = Self.storedAutoSkip(deps.defaults, key: autoSkipPendingKey) {
            // chosen offline: it goes to the profile now, the kinds that differ
            autoSkip = pending
            saveAutoSkip(pending)
            let kinds = [PlaySegment.Kind.recap, .intro, .credits].filter { server.skips($0) != pending.skips($0) }
            let api = deps.api
            let defaults = deps.defaults
            let key = autoSkipPendingKey
            let previous = rememberTask
            let log = log
            rememberTask = Task {
                await previous?.value
                do {
                    for kind in kinds { _ = try await api.setAutoSkip(kind, pending.skips(kind)) }
                    defaults.removeObject(forKey: key)
                } catch {
                    log.info("auto skip chosen offline: \(String(describing: error), privacy: .public)")
                }
            }
            return
        }
        autoSkip = server
        saveAutoSkip(server)
        let legacy = Self.legacyAutoSkip(deps.defaults)
        guard legacy.any else { return }
        if server.any {
            Self.forgetLegacyAutoSkip(deps.defaults)
            return
        }
        for kind in [PlaySegment.Kind.recap, .intro] where legacy.skips(kind) { autoSkip.set(kind, true) }
        let api = deps.api
        let defaults = deps.defaults
        let previous = rememberTask
        let log = log
        rememberTask = Task {
            await previous?.value
            do {
                for kind in [PlaySegment.Kind.recap, .intro] where legacy.skips(kind) { _ = try await api.setAutoSkip(kind, true) }
                Self.forgetLegacyAutoSkip(defaults)
            } catch {
                log.info("auto skip move: \(String(describing: error), privacy: .public)")
            }
        }
    }

    /// The profile's «Пропускать сам» as last known (the server's, or chosen
    /// here): what a saved copy plays with offline.
    var savedAutoSkip: AutoSkip {
        Self.storedAutoSkip(deps.defaults, key: autoSkipPendingKey) ?? Self.storedAutoSkip(deps.defaults, key: autoSkipSavedKey) ?? autoSkip
    }

    var autoSkipSavedKey: String { "vault.player.autoSkip.\(deps.userId)" }
    /// A choice made offline, not sent yet.
    var autoSkipPendingKey: String { "vault.player.autoSkipPending.\(deps.userId)" }

    private func saveAutoSkip(_ value: AutoSkip) {
        Self.storeAutoSkip(value, deps.defaults, key: autoSkipSavedKey)
    }

    static func storeAutoSkip(_ value: AutoSkip, _ defaults: UserDefaults, key: String) {
        if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) }
    }

    static func storedAutoSkip(_ defaults: UserDefaults, key: String) -> AutoSkip? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(AutoSkip.self, from: $0) }
    }

    static func legacyAutoSkip(_ defaults: UserDefaults) -> AutoSkip {
        AutoSkip(recap: defaults.bool(forKey: legacyAutoSkipRecapPref), intro: defaults.bool(forKey: legacyAutoSkipIntroPref))
    }

    static func forgetLegacyAutoSkip(_ defaults: UserDefaults) {
        defaults.removeObject(forKey: legacyAutoSkipRecapPref)
        defaults.removeObject(forKey: legacyAutoSkipIntroPref)
    }

    /// What skips by itself now. In a «Смотреть вместе» session a recap or an intro does not: a seek that only this
    /// device made is a drift of the whole segment to the session's loop, which would take it back at once, and a
    /// seek that it announced would move everybody, even those who chose not to skip. The pill (a tap) still skips,
    /// and a tap is the viewer's own seek, told to the others.
    private var automaticSkips: AutoSkip {
        guard onTransport != nil else { return autoSkip }
        var quiet = autoSkip
        quiet.set(.recap, false)
        quiet.set(.intro, false)
        return quiet
    }

    /// `automatic`: the player's own (a skip by itself), never told to a session as the viewer's seek.
    private func perform(_ action: SkipAction, automatic: Bool = false) {
        guard !isClosed else { return }
        switch action {
        case let .seek(fileSec):
            let target = timeline.absolute(part: part, offset: fileSec)
            work = Task { await self.seek(to: target, exact: true, announce: !automatic) }
        case .next:
            // the credits count as the end: the episode is watched
            if let e = reporter.finished(now: Date()) { report(e) }
            work = Task { await self.playNext() }
        case .end:
            work = Task { await self.partEnded() }
        }
    }

    /// «Смотреть» on the up-next card, or the end of an episode.
    public func playNext() async {
        await playNext(following: false)
    }

    /// `following`: the session already goes there (somebody started the next episode, or this player's own
    /// ask was answered); else, in a session, the server is asked first and a refusal keeps the player here.
    func playNext(following: Bool) async {
        guard let ep = next, !isClosed, !switching else { return }
        if !following, let nextGate {
            switching = true
            let go = await nextGate(ep.id)
            switching = false
            guard go, !isClosed else {
                // the session cannot go there: the card does not ask again at every tick, and the end stays an end
                if !go { upNextDismissed = true }
                return
            }
        }
        // the old file's pills go at once: while the next one's item is asked
        // for, its clock still reads the credits («Пропустить титры» there
        // would end the player, an automatic skip would run twice)
        switching = true
        skips = SkipTracker()
        defer { switching = false }
        if let e = reporter.close(positionSec: currentAbsolute(), now: Date()) { report(e) }
        if let sid = sessionId { stopSession(sid) }
        sessionId = nil
        heartbeatTask?.cancel()
        engine.pause()
        // without the server the saved page of the next episode (a saved one is the only next offline)
        if deps.isOffline(), let saved = await deps.local.savedItem(id: ep.id) {
            await start(item: saved, fileIndex: 0, fromStart: syncedStart, series: series)
            return
        }
        do {
            let detail = try await deps.api.item(id: ep.id)
            await start(item: detail, fileIndex: 0, fromStart: syncedStart, series: series)
        } catch {
            if let saved = await deps.local.savedItem(id: ep.id) {
                await start(item: saved, fileIndex: 0, fromStart: syncedStart, series: series)
            } else {
                showError(error)
            }
        }
    }

    /// Closes the player: the final position is saved and the HLS session
    /// is stopped in the background.
    public func close() {
        guard !isClosed else { return }
        let position = currentAbsolute()
        isClosed = true
        token += 1
        wantsPlay = false
        heartbeatTask?.cancel()
        screenTask?.cancel()
        subtitleTask?.cancel()
        flushOffset()
        engine.pause()
        let final = reporter.close(positionSec: position, now: Date())
        let sid = sessionId
        sessionId = nil
        let deps = deps
        let itemId = item?.id
        let stream = stream
        let offline = deps.isOffline()
        let log = log
        let reported = lastReport
        closeTask = Task {
            // kept first: the report before it may wait for a server that does not answer, and the app may be gone by then
            if let final, let itemId { await deps.progress.record(final, itemId: itemId, userId: deps.userId) }
            await reported?.value
            if final != nil, itemId != nil {
                if !offline, await deps.progress.flush(deps.api, userId: deps.userId).unreachable { deps.consume(APIError.offline) }
            } else if let final, let stream {
                await stream.report(final)
            }
            await stream?.release()
            if let sid {
                do {
                    try await deps.api.stopHLS(sid)
                } catch {
                    log.info("stop session: \(String(describing: error), privacy: .public)")
                }
            }
        }
        engine.unload()
        pip.stop()
        nowPlaying.clear()
        AudioSessionConfig.deactivate()
        onClose?()
        onClose = nil
        reopen = nil
    }

    /// Waits for the background steps started so far (tests).
    func settle() async {
        while let t = work {
            work = nil
            await t.value
        }
    }

    #if DEBUG
    /// Waits for the offset's wait and write (tests).
    func settleOffset() async {
        while let t = offsetWork {
            offsetWork = nil
            await t.value
        }
    }
    #endif

    // MARK: what the chrome shows

    /// The up-next card: the series' next episode.
    public var upNext: UpNextInfo? {
        guard let next else { return nil }
        return UpNextInfo(code: EpisodeText.code(next), title: EpisodeText.title(next))
    }

    public var showsUpNext: Bool {
        guard upNext != nil, !upNextDismissed, error == nil, !switching, total > 0 else { return false }
        // the card waits while «Следующая серия» shows at the credits; after
        // «Смотреть титры» or in a scene after them it is back
        guard !skips.offersNext(at: fileTime) else { return false }
        let left = total - time
        return left > 0 && left <= Self.upNextWindow
    }

    /// Asks once per start for the file's scrub previews (a single-part
    /// library file; a seek's new session does not ask again).
    private func loadTrickplay(fileId: Int64) {
        guard partCount == 1, !isLocal, trickplayTask == nil else { return }
        let api = deps.api
        trickplayTask = Task { [weak self] in
            let ix = try? await api.trickplay(fileId: fileId)
            guard let self, !Task.isCancelled, let ix else { return }
            self.trickplay = TrickplayPreview(fileId: fileId, index: ix)
        }
    }

    var chrome: PlayerChromeState { chromeState(clock: true) }

    /// The timeline's two moving values.
    var clock: PlayerClock { PlayerClock(time: time, reachableEnd: max(reachableEnd, time)) }

    /// `clock: false` leaves the time out (zero) and does not read it: the player's page is not built again on every
    /// tick; its timeline reads `clock` itself.
    func chromeState(clock: Bool) -> PlayerChromeState {
        #if os(macOS)
        let mac = true
        #else
        let mac = false
        #endif
        return PlayerChromeState(title: title, subtitle: subtitle, time: clock ? time : 0, total: total,
                                 reachableEnd: clock ? self.clock.reachableEnd : 0,
                                 playing: wantsPlay, waiting: waiting && error == nil,
                                 partLabel: partCount > 1 ? L10n.partLabel(part + 1, of: partCount) : nil,
                                 qualityLabel: qualityLabel,
                                 canPictureInPicture: pip.isPossible, showsFullScreen: mac, isFullScreen: false,
                                 tracks: tracks.withAutoSkip(hasSkipSegments ? autoSkip : nil),
                                 isEpisode: item?.kind == "episode", hasNextEpisode: upNext != nil, showsVolume: !mac,
                                 trickplay: trickplay)
    }

    /// «Авто · 720p» (the core's qualities), an addon's stream's own name for the one it plays; nil: none to choose.
    var qualityLabel: String? {
        if isLocal { return nil }
        if stream?.choosesQuality == false {
            return streamQuality.map { $0.current.isEmpty ? ($0.options.first ?? "") : $0.current }
        }
        return TrackLabels.qualityPill(DataSaver.effectiveQuality(quality, on: dataSaverOn), info: qualityInfo)
    }

    /// «Экономия трафика» is on and applies here: not to a stream an addon serves as it is (its qualities are its own).
    var dataSaverOn: Bool {
        DataSaver.isOn(deps.defaults) && (stream?.choosesQuality ?? true)
    }

    var tracks: TracksModel {
        var model = selectsInEngine
            ? TracksModel(localSubtitles: localSubtitles, subIndex: subIndex, localAudio: localAudio, audioIndex: localAudioIndex)
            : TracksModel(audio: audio, audioIndex: audioIndex, subtitles: subtitles, subIndex: subIndex, quality: quality, qualityInfo: qualityInfo,
                         dataSaver: dataSaverOn, dialogue: response?.dialogue)
                .withSubtitleOffset(subIndex >= 0 && burnChoice == nil ? subtitleOffsetMs : nil)
        // an addon's stream: its own qualities, and its way's choice of voice-over and source
        if stream?.choosesQuality == false {
            model = model.withStreamQuality(streamQuality)
        }
        return model.withSourceChoice(stream?.chooseSource != nil)
            .withFamily(familyRows, back: familyBack.map { L10n.clock($0) })
    }

    /// The subtitles chosen in this player.
    private enum SubtitleChoice {
        case off
        case track(TrackChoice)
    }

    // MARK: titles

    /// The system's picture: a movie's poster; an episode's series poster, else its own picture. Without the
    /// server the saved cover goes first.
    static func artwork(_ item: ItemDetail, series: ItemDetail?, offline: Bool) -> NowPlayingArtwork.Source {
        .init(refs: [series?.card.poster, item.card.poster], saved: "\(item.kind):\(item.id)", localFirst: offline)
    }

    /// A movie: the title and the year. An episode: the series and
    /// «С1, Э2 · Title» (web Player.tsx); the player shows the second over the first.
    static func titles(_ item: ItemDetail, series: ItemDetail?) -> (String, String?) {
        guard item.kind == "episode" else { return (item.title, item.year.map(String.init)) }
        let fromSubtitle = item.subtitle.components(separatedBy: " · ").first ?? ""
        let title = series?.title ?? (fromSubtitle.isEmpty ? item.title : fromSubtitle)
        if let ep = series?.seasons.flatMap(\.episodes).first(where: { $0.id == item.id }) {
            return (title, EpisodeText.code(ep) + " · " + EpisodeText.title(ep))
        }
        // «Series · Сезон 1, серия 2» without the series: the series is the big line already
        let rest = item.subtitle.components(separatedBy: " · ").dropFirst().joined(separator: " · ")
        if !rest.isEmpty { return (title, rest) }
        return (title, item.subtitle.isEmpty || item.subtitle == title ? nil : item.subtitle)
    }

    /// The episode right after `id` in the series' order: seasons in order,
    /// each by episode number, specials last. The series' own «next» (where the
    /// profile is up to, maybe seasons ahead) is not consulted: «Следующая
    /// серия» goes on from the episode playing. One rule for the online and
    /// the saved copy (`SavedPlayback.next`, what `savedNextEpisode` hands out).
    static func nextEpisode(after id: Int64, in series: ItemDetail?) -> Episode? {
        guard let series else { return nil }
        return SavedPlayback.next(after: id, in: series)
    }
}
