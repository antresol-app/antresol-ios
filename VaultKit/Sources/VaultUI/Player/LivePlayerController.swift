import AVFoundation
import Foundation
import Observation
import os
#if canImport(UIKit)
import UIKit
#endif
import VaultCore

/// What the live player needs from the app (AppModel builds it).
public struct LivePlayerDependencies {
    public var api: APIClient
    public var mediaKeys: MediaKeyProvider
    /// Fetches the keyed playlist while the channel starts (no cookies, no Bearer).
    public var playlistSession: URLSession
    /// A 401 or the remote-passwordless 403 reaches the app (`AppModel.consume`).
    public var consume: @MainActor (Error) -> Void
    /// The viewer's voice / subtitles per external channel, on this device.
    public var trackMemory: ExternalTrackMemory
    /// Where the film player keeps «Качество» (`VideoPlayerController.qualityPref`), shared with it.
    public var defaults: UserDefaults

    public init(api: APIClient, mediaKeys: MediaKeyProvider, playlistSession: URLSession,
                consume: @escaping @MainActor (Error) -> Void, trackMemory: ExternalTrackMemory = ExternalTrackMemory(),
                defaults: UserDefaults = .standard) {
        self.api = api
        self.mediaKeys = mediaKeys
        self.playlistSession = playlistSession
        self.consume = consume
        self.trackMemory = trackMemory
        self.defaults = defaults
    }
}

/// An external stream's audio and subtitle entries, as read from its
/// media selection groups.
public struct StreamTrackList: Equatable, Sendable {
    public var audio: [ChannelTrack]
    public var subtitles: [ChannelTrack]
}

/// The tag `stream.unsupported` names this platform by.
enum LivePlatform {
    static var tag: String {
        #if os(macOS)
        "macos"
        #else
        UIDevice.current.userInterfaceIdiom == .pad ? "ipados" : "ios"
        #endif
    }
}

/// A channel live, full screen (web LivePlayer): the live HLS from the live
/// edge, the programme on air and the next one from the guide (read again
/// when the programme ends, `guideWait`), and channel up / down through the list it was opened from, wrapping.
///
/// TV is TV: it never reports progress or touches «Продолжить просмотр»,
/// watched flags, resume or any history. Its only writes are the channel's
/// star and the profile's last channel (on every tune-in). Voice and subtitles
/// follow the profile's defaults per programme; the viewer's pick sticks for
/// the session and is never sent. The first request starts the channel's
/// encoder: «Канал запускается…» while the server answers 503, then the
/// picture; any other answer shows the server's words with «Повторить».
///
/// A zap keeps the old picture: the old player pauses on its last frame while a
/// second one (`incoming`) starts the new channel under it, and the view swaps
/// them once the new layer has a frame (`firstFrame(of:)`): no black between.
///
/// An external channel (an admin's M3U / Xtream source) plays the provider's
/// URL directly with the User-Agent / Referer its playlist asked for; only
/// Antresol's own redirect form (`/api/channels/live/ext/…`) gets the media
/// key. A source that fails or is silent past `externalStartTimeout` gives way
/// to the next fallback; when none plays the player says «Канал сейчас не
/// открывается» once («Повторить» is the viewer's). Its voices and subtitles
/// are the stream's own, the pick kept per channel on this device
/// (`ExternalTrackMemory`).
@MainActor @Observable
public final class LivePlayerController: CommandTarget {
    public enum Phase: Equatable, Sendable {
        /// The stream is being asked for or is buffering its first picture.
        case starting
        case playing
        /// The server's message (nil: none came).
        case failed(String?)
    }

    /// The player on screen.
    public private(set) var engine: PlayerEngine
    /// The next channel's player, starting under the held picture of `engine`.
    public private(set) var incoming: PlayerEngine?
    public let pip = PictureInPicture()
    @ObservationIgnored let deps: LivePlayerDependencies
    /// A second player for a zap (nil: the one player switches, the picture blinks).
    @ObservationIgnored private let makeEngine: (@MainActor () -> PlayerEngine)?
    @ObservationIgnored let nowPlaying = LiveNowPlaying()
    /// The player left the screen (AppModel drops it and the command target).
    @ObservationIgnored public var onClose: (@MainActor () -> Void)?
    /// A channel came on screen (AppModel tints it in «ТВ»).
    @ObservationIgnored public var onChannel: (@MainActor (Int64) -> Void)?
    /// A real player's layer reports its first frame; a scripted one (tests,
    /// no layer) counts as shown once it plays. This long after it plays the
    /// swap happens anyway (a layer that never said so).
    @ObservationIgnored public var firstFrameFallback: TimeInterval = 1.5
    /// Start playing once loaded (off for demo screenshots).
    @ObservationIgnored public var autoplay = true
    /// How soon the guide is asked again when no programme is on air (or the
    /// answer failed); otherwise at the end of the programme on air.
    @ObservationIgnored public var guideInterval: Duration = .seconds(30)
    /// How often the channel list is read again while a channel plays.
    @ObservationIgnored public var channelListInterval: Duration = .seconds(300)
    @ObservationIgnored private var channelsFetchedAt: ContinuousClock.Instant?
    /// How long a channel may take to start before it counts as failed.
    @ObservationIgnored public var startTimeout: TimeInterval = 60

    /// The list the player was opened from, by number (channel up / down walks it).
    public private(set) var channels: [Channel]
    /// Which list that is: a refresh of the channels keeps to it.
    public let filter: ChannelFilter
    public private(set) var channel: Channel
    /// The guide of `channel` from the programme on air; empty until it loads.
    public private(set) var programs: [ChannelProgram] = []
    public private(set) var phase: Phase = .starting
    /// Playing, or asked to play.
    public private(set) var wantsPlay = true
    public private(set) var isClosed = false
    /// The profile's audio and subtitle defaults (`GET /api/me/playback-prefs`; none until read).
    public private(set) var prefs: PlaybackPrefs = .none
    /// The viewer's voice / subtitles for this session (never sent to the server).
    public private(set) var trackChoice = LiveTrackChoice()
    /// The renditions of each engine's master playlist (read while the
    /// channel starts), by engine: which AVFoundation option is which NAME.
    @ObservationIgnored private var renditions: [ObjectIdentifier: LiveRenditions] = [:]
    /// What the stream plays now (names of the HLS renditions), as last applied.
    @ObservationIgnored private var appliedTracks: String?
    @ObservationIgnored private var applyTask: Task<Void, Never>?
    /// An external channel: the sources this platform plays, in order, and
    /// the one being tried (0: the primary).
    public private(set) var externalSources: [StreamSource] = []
    public private(set) var externalAttempt = 0
    /// How long an external source may take to start before the next one is tried.
    @ObservationIgnored public var externalStartTimeout: TimeInterval = 20
    /// The tags of this platform for `stream.unsupported`.
    @ObservationIgnored public var platformTags: Set<String> = ChannelStream.platformTags(LivePlatform.tag)
    /// The external stream's own entries (nil until the stream is ready).
    public private(set) var streamTracks: StreamTrackList?
    /// The viewer's voice / subtitles on the external channel on screen (kept per channel).
    public private(set) var externalChoice = LiveTrackChoice()
    @ObservationIgnored private var externalPlayingSince: Date?
    /// «Качество» of our own channels: the film player's choice and its saved preference.
    public private(set) var quality = "auto"
    /// What the server applies for `quality` here (`GET /api/channels/live/quality`).
    public private(set) var qualityInfo: QualityInfo?
    /// An external stream's picture sizes (its master's variants), per engine.
    private(set) var variants: [ObjectIdentifier: StreamVariants] = [:]
    /// The height each external channel is capped at this session; none is «Авто».
    public private(set) var externalCaps: [Int64: Int] = [:]
    #if DEBUG
    /// Demo mode: the stream every channel plays (a local file or a fixture HLS).
    @ObservationIgnored public var demoStream: URL?
    #endif
    /// How many streams were handed to the engine (tests read it).
    @ObservationIgnored public private(set) var loads = 0

    @ObservationIgnored private var token = 0
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var guideTask: Task<Void, Never>?
    @ObservationIgnored private var probeTask: Task<Void, Never>?
    @ObservationIgnored private var incomingPlayingSince: Date?
    @ObservationIgnored private let log = Logger(subsystem: AppIdentifiers.logSubsystem, category: "live")

    public init(dependencies: LivePlayerDependencies, engine: PlayerEngine, channel: Channel, channels: [Channel],
                filter: ChannelFilter = .all, makeEngine: (@MainActor () -> PlayerEngine)? = nil) {
        self.deps = dependencies
        self.engine = engine
        self.makeEngine = makeEngine
        self.channel = channel
        self.filter = filter
        // the list as it was shown (the server's order); the channel on screen always in it
        self.channels = channels.contains { $0.id == channel.id } ? channels : channels + [channel]
        self.externalChoice = dependencies.trackMemory.choice(for: channel.id)
        self.quality = dependencies.defaults.string(forKey: VideoPlayerController.qualityPref)
            .flatMap { TrackLabels.qualities.contains($0) ? $0 : nil } ?? "auto"
        engine.onChange = { [weak self] event in self?.engineChanged(event) }
        // PiP stays on the picture on screen, not on the next channel starting under it
        pip.follow(engine.avPlayer)
    }

    /// Opens the stream and the guide.
    public func start() {
        AudioSessionConfig.activateForVideo()
        nowPlaying.attach(to: self)
        watchLiveLag()
        load()
        #if DEBUG
        // demo mode: the channels as the demo set them (its guide is not captured)
        if demoStream == nil { watchGuide() }
        #else
        watchGuide()
        #endif
        tunedIn(channel.id)
        loadPrefs()
        loadQualityInfo()
        publishNowPlaying()
    }

    // MARK: on screen

    /// The programme on air at `now` and the next: from the guide once it
    /// is here, else from the channel list's now / next.
    public func onAir(at now: Date) -> (now: ChannelProgram?, next: ChannelProgram?) {
        if !programs.isEmpty {
            return ChannelGuide(channel: channel, programs: programs).onAir(at: now)
        }
        return channel.onAir(at: now)
    }

    /// Channel up / down is offered (more than one channel).
    public var canZap: Bool { channels.count > 1 }

    /// The channel strip: the list channel up / down walks.
    public var stripChannels: [Channel] { channels }

    // MARK: audio and subtitles

    /// The programme on air's voices (nil: not known yet).
    /// An external channel's are the stream's own (nil until it is ready).
    public func audioTracks(at now: Date = Date()) -> [ChannelTrack]? {
        channel.external ? streamTracks?.audio : onAir(at: now).now?.audio
    }
    public func subtitleTracks(at now: Date = Date()) -> [ChannelTrack]? {
        channel.external ? streamTracks?.subtitles : onAir(at: now).now?.subtitles
    }

    /// The choice in force: the session's for own channels, the channel's kept one for an external.
    private var choice: LiveTrackChoice { channel.external ? externalChoice : trackChoice }

    /// The voice playing: the viewer's slot, else the profile's language.
    public func selectedAudio(at now: Date = Date()) -> ChannelTrack? {
        choice.audio(in: audioTracks(at: now) ?? [], prefs: prefs)
    }

    /// The subtitles showing (nil: off).
    public func selectedSubtitle(at now: Date = Date()) -> ChannelTrack? {
        let tracks = subtitleTracks(at: now) ?? []
        return choice.subtitles(in: tracks, audio: selectedAudio(at: now), prefs: prefs)
    }

    /// The viewer picks a voice: it sticks across programmes and channels
    /// by its name (by its language where a channel has no such name); on
    /// an external channel it is kept for that channel on this device.
    public func chooseAudio(_ track: ChannelTrack) {
        if channel.external {
            externalChoice.audio = .init(track)
            deps.trackMemory.save(externalChoice, for: channel.id)
        } else {
            trackChoice.audio = .init(track)
        }
        applyTracks(force: true)
    }

    /// The viewer picks subtitles (nil: off); they stick as the voice does.
    public func chooseSubtitle(_ track: ChannelTrack?) {
        if channel.external {
            externalChoice.subtitles = .some(track.map(LiveTrackChoice.Pick.init))
            deps.trackMemory.save(externalChoice, for: channel.id)
        } else {
            trackChoice.subtitles = .some(track.map(LiveTrackChoice.Pick.init))
        }
        applyTracks(force: true)
    }

    // MARK: quality

    /// The «Качество» rows: our channels the film player's (its labels, «Авто»
    /// with what applies here); an external channel its stream's own sizes
    /// when it has several. Empty: no section.
    var qualityRows: [TracksModel.QualityRow] {
        if channel.external {
            guard let v = variants[ObjectIdentifier(engine)], v.offersChoice else { return [] }
            let cap = v.size(forCap: externalCap)
            // «Экономия трафика»: «Авто» and the taller sizes are not offered (when the stream has a size to keep to)
            let saver = dataSaverOn && v.sizes.contains { $0.height <= DataSaver.maxHeight }
            return [TracksModel.QualityRow(id: "auto", title: L10n.qualityAuto, detail: L10n.qualityPicking, checked: cap == nil, disabled: saver)]
                + v.sizes.map {
                    TracksModel.QualityRow(id: String($0.height), title: $0.label, detail: saver && $0 == cap ? L10n.dataSaverUpTo : nil,
                                           checked: $0 == cap, disabled: saver && $0.height > DataSaver.maxHeight)
                }
        }
        return TracksModel(audio: [], audioIndex: -1, subtitles: [], subIndex: -1, quality: quality, qualityInfo: qualityInfo,
                           dataSaver: dataSaverOn).qualities
    }

    /// «Экономия трафика» is on: our channels play at 480p, an external one is capped at 480 lines.
    var dataSaverOn: Bool { DataSaver.isOn(deps.defaults) }

    /// The quality our channel's stream is asked for (`q`): «Экономия трафика» sets 480p whatever the pick says.
    private var streamQuality: String { DataSaver.effectiveQuality(quality, on: dataSaverOn) }

    /// The height an external channel is capped at: the viewer's pick of this session, never above «Экономия трафика»'s 480 (none is «Авто»).
    private var externalCap: Int? {
        let picked = externalCaps[channel.id]
        return dataSaverOn ? min(picked ?? DataSaver.maxHeight, DataSaver.maxHeight) : picked
    }

    /// The pick named in the menu («Авто · 720p» away from home), nil without a section.
    public var qualityLabel: String? {
        if channel.external { return qualityRows.first(where: \.checked)?.title }
        return TrackLabels.qualityPill(streamQuality, info: qualityInfo)
    }

    /// A «Качество» row: our channel saves the film player's preference and
    /// starts the stream again with the new `q` (at the live edge); an
    /// external one caps the picture at the picked height ("auto": no cap).
    public func chooseQuality(_ id: String) {
        guard !isClosed else { return }
        if channel.external {
            externalCaps[channel.id] = Int(id)
            applyCap(engine)
            if let incoming { applyCap(incoming) }
            return
        }
        guard id != quality, TrackLabels.qualities.contains(id) else { return }
        deps.defaults.set(id, forKey: VideoPlayerController.qualityPref)
        quality = id
        qualityInfo = nil
        loadQualityInfo()
        wantsPlay = true
        pausedAt = nil
        isBehindLive = false
        appliedTracks = nil
        dropIncoming()
        load()
    }

    private func loadQualityInfo() {
        let api = deps.api, q = quality, sent = streamQuality
        Task { [weak self] in
            guard let info = try? await api.liveQuality(sent), let self, self.quality == q else { return }
            self.qualityInfo = info
        }
    }

    /// Caps an external item at the picked size (none: the stream's own choice).
    private func applyCap(_ target: PlayerEngine) {
        guard channel.external, let item = target.avPlayer?.currentItem else { return }
        let size = variants[ObjectIdentifier(target)]?.size(forCap: externalCap)
        item.preferredMaximumResolution = size.map { CGSize(width: $0.width, height: $0.height) } ?? .zero
    }

    // MARK: favourites

    /// Stars or unstars the channel on screen (PUT / DELETE …/favorite).
    public func toggleFavorite() {
        let id = channel.id, on = !channel.favorite, api = deps.api
        setFavorite(id, on)
        Task { [weak self] in
            do {
                try await api.setChannelFavorite(id: id, on)
            } catch {
                guard let self else { return }
                self.setFavorite(id, !on)
                self.deps.consume(error)
            }
        }
    }

    private func setFavorite(_ id: Int64, _ on: Bool) {
        if channel.id == id { channel.favorite = on }
        if let i = channels.firstIndex(where: { $0.id == id }) { channels[i].favorite = on }
    }

    /// The old picture holds (paused, dimmed) while the next channel starts.
    public var isHolding: Bool { incoming != nil }

    // MARK: commands

    /// Channel up (+1: the next number) or down (−1), wrapping round.
    public func zap(_ step: Int) {
        guard !isClosed, let next = Channels.neighbour(of: channel.id, step: step, in: channels) else { return }
        switchTo(next)
    }

    /// A channel of the mini-guide (the one on screen does nothing).
    public func choose(_ next: Channel) {
        guard !isClosed, next.id != channel.id else { return }
        switchTo(next)
    }

    private func switchTo(_ next: Channel) {
        channel = next
        programs = []
        wantsPlay = true
        pausedAt = nil
        isBehindLive = false
        appliedTracks = nil
        streamTracks = nil
        externalChoice = deps.trackMemory.choice(for: next.id)
        onChannel?(next.id)
        tunedIn(next.id)
        // a picture to hold, a second player to start the channel under it;
        // in Picture in Picture the window shows `engine`'s layer: it switches in place
        if phase == .playing || isHolding, !pip.isActive, let make = makeEngine {
            let fresh = make()
            if fresh !== engine {
                engine.pause()
                dropIncoming()
                fresh.onChange = { [weak self, weak fresh] event in
                    guard let self, let fresh else { return }
                    self.incomingChanged(event, fresh)
                }
                incoming = fresh
                load(into: fresh)
                watchGuide()
                publishNowPlaying()
                return
            }
        }
        dropIncoming()
        load()
        #if DEBUG
        // demo mode: the channels as the demo set them (its guide is not captured)
        if demoStream == nil { watchGuide() }
        #else
        watchGuide()
        #endif
        publishNowPlaying()
    }

    /// Pause is allowed on live (every platform). Playing again goes on
    /// from where it stopped while the stream still holds that moment: an
    /// own channel keeps about `ownLiveWindow` seconds, an external stream
    /// its seekable range; a longer pause comes back at the live edge.
    public func togglePlay() {
        guard !isClosed, phase != .starting else { return }
        if case .failed = phase { return }
        wantsPlay.toggle()
        if wantsPlay {
            resumeFromPause()
        } else {
            pausedAt = Date()
            engine.pause()
        }
        updateLiveLag()
        publishNowPlaying()
    }

    /// How much of the past an own channel's live playlist keeps.
    public static let ownLiveWindow: TimeInterval = 60
    /// Further behind the live edge than this, «В эфир» shows instead of «ПРЯМОЙ ЭФИР».
    public static let behindLiveThreshold: TimeInterval = 10

    /// The picture is more than `behindLiveThreshold` behind the live edge (a pause).
    public private(set) var isBehindLive = false
    @ObservationIgnored private var pausedAt: Date?
    @ObservationIgnored private var lagTask: Task<Void, Never>?

    /// The live edge: the end of the seekable range of a live stream (nil
    /// for a stream with a duration — a provider's VOD loop has no edge).
    private var liveEdge: ClosedRange<Double>? {
        guard engine.itemDuration.isNaN || engine.itemDuration.isInfinite,
              let r = engine.seekableTimeRanges.last, r.upperBound > r.lowerBound else { return nil }
        return r
    }

    /// Seconds the picture is behind the live edge (nil: no edge known).
    public var liveLag: Double? { liveEdge.map { max(0, $0.upperBound - engine.currentTime) } }

    private func resumeFromPause() {
        let paused = pausedAt.map { Date().timeIntervalSince($0) } ?? 0
        pausedAt = nil
        guard let range = liveEdge else { engine.play(); return }
        let window = channel.external ? range.upperBound - range.lowerBound
            : min(Self.ownLiveWindow, range.upperBound - range.lowerBound)
        log.info("live resume: paused \(Int(paused)) s, at \(Int(self.engine.currentTime)) in \(Int(range.lowerBound))…\(Int(range.upperBound)), window \(Int(window)) s")
        if paused > window || engine.currentTime < range.lowerBound + 1 {
            goLive()
        } else {
            engine.play()
        }
    }

    /// «В эфир»: the picture jumps to the live edge and plays.
    public func goLive() {
        guard !isClosed, let range = liveEdge else { return }
        wantsPlay = true
        pausedAt = nil
        let target = engine
        Task { [weak self] in
            await target.seek(to: range.upperBound, exact: false)
            target.play()
            self?.updateLiveLag()
        }
        isBehindLive = false
        publishNowPlaying()
    }

    /// Reads how far behind the edge the picture is (every second while it plays or pauses).
    private func updateLiveLag() {
        let behind = phase == .playing && (liveLag ?? 0) > Self.behindLiveThreshold
        if behind != isBehindLive { isBehindLive = behind }
    }

    private func watchLiveLag() {
        lagTask?.cancel()
        lagTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                self?.updateLiveLag()
            }
        }
    }

    /// ←/→ seek a recording; live has nothing to seek.
    public func step(_ direction: Int) {}

    public func retry() {
        wantsPlay = true
        pausedAt = nil
        dropIncoming()
        load()
        #if DEBUG
        // demo mode: the channels as the demo set them (its guide is not captured)
        if demoStream == nil { watchGuide() }
        #else
        watchGuide()
        #endif
    }

    public func close() {
        guard !isClosed else { return }
        isClosed = true
        token += 1
        loadTask?.cancel()
        guideTask?.cancel()
        probeTask?.cancel()
        applyTask?.cancel()
        lagTask?.cancel()
        engine.onChange = nil
        engine.unload()
        dropIncoming()
        renditions = [:]
        variants = [:]
        pip.stop()
        nowPlaying.clear()
        AudioSessionConfig.deactivate()
        onClose?()
    }

    // MARK: the stream

    private func load() {
        engine.unload()
        load(into: engine)
    }

    /// Asks for the channel's stream (waiting out its start) and hands it to `target`.
    private func load(into target: PlayerEngine) {
        token += 1
        let t = token
        loadTask?.cancel()
        probeTask?.cancel()
        phase = .starting
        if channel.external {
            startExternal(into: target)
            return
        }
        #if DEBUG
        if let demo = demoStream {
            // demo mode: a stream the demo names (AVPlayer cannot use the demo URL protocol)
            loadTask = Task { [weak self, weak target] in
                let master = await Self.fetchMaster(demo, headers: [:], session: .shared)
                guard let self, let target, t == self.token, !self.isClosed else { return }
                if let master { self.renditions[ObjectIdentifier(target)] = LiveRenditions(master: master) }
                self.loads += 1
                target.load(demo)
                if self.autoplay && self.wantsPlay { target.play() }
            }
            return
        }
        #endif
        let id = channel.id, deps = deps, timeout = startTimeout, q = streamQuality
        loadTask = Task { [weak self, weak target] in
            do {
                let url = try await deps.mediaKeys.keyed(await deps.api.liveURL(channelId: id, quality: q))
                let master = try await LiveWaiter.wait(url: url, using: deps.playlistSession, timeout: timeout)
                guard let self, let target, t == self.token, !self.isClosed else { return }
                self.renditions[ObjectIdentifier(target)] = LiveRenditions(master: master)
                self.loads += 1
                target.load(url)
                if self.autoplay && self.wantsPlay { target.play() }
            } catch is CancellationError {
            } catch {
                guard let self, t == self.token, !Task.isCancelled else { return }
                self.fail(error)
            }
        }
    }

    // MARK: an external channel

    /// The sources this platform plays, from the primary: the first is tried.
    private func startExternal(into target: PlayerEngine) {
        externalSources = channel.stream?.playable(on: platformTags) ?? []
        externalAttempt = 0
        guard !externalSources.isEmpty else {
            // nothing this platform can play: said at once, nothing is tried
            failExternal(channel.stream == nil ? L10n.tvExtFailed : L10n.tvExtUnsupported)
            return
        }
        tryExternal(into: target)
    }

    /// Hands source `externalAttempt` to `target` (the provider's URL as
    /// given with its headers; Antresol's redirect keyed) and watches that it
    /// starts; reads its master's renditions for the stream's own names.
    private func tryExternal(into target: PlayerEngine) {
        token += 1
        let t = token
        loadTask?.cancel()
        probeTask?.cancel()
        phase = .starting
        externalPlayingSince = nil
        renditions[ObjectIdentifier(target)] = nil
        variants[ObjectIdentifier(target)] = nil
        let source = externalSources[externalAttempt], deps = deps
        let n = externalAttempt + 1, of = externalSources.count, log = log
        loadTask = Task { [weak self, weak target] in
            var url = await deps.api.externalStreamURL(source)
            if let u = url, source.isServerPath { url = try? await deps.mediaKeys.keyed(u) }
            guard let self, let target, t == self.token, !self.isClosed else { return }
            guard let url else {
                log.error("live: external source \(n) of \(of) has no playable URL")
                self.externalFailed()
                return
            }
            // never the URL: a provider's may carry credentials
            log.info("live: external source \(n) of \(of), headers \(source.headers.keys.sorted(), privacy: .public)")
            self.loads += 1
            target.load(url, headers: source.headers)
            if self.autoplay && self.wantsPlay {
                target.play()
                self.watchExternalStart(t)
            }
            if let master = await Self.fetchMaster(url, headers: source.headers, session: deps.playlistSession),
               t == self.token, !self.isClosed {
                self.renditions[ObjectIdentifier(target)] = LiveRenditions(master: master)
                self.variants[ObjectIdentifier(target)] = StreamVariants(master: master)
                self.applyCap(target)
                self.applyTracks()
            }
        }
    }

    /// A source that has not started this long after it was handed over failed.
    private func watchExternalStart(_ t: Int) {
        probeTask?.cancel()
        let timeout = externalStartTimeout
        probeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(timeout))
            guard let self, !Task.isCancelled, t == self.token, !self.isClosed, self.phase == .starting else { return }
            self.log.error("live: external source \(self.externalAttempt + 1) did not start in \(Int(timeout)) s")
            self.externalFailed()
        }
    }

    /// The stream's master playlist (best effort, with the source's headers),
    /// nil when it is not one or does not answer quickly.
    nonisolated static func fetchMaster(_ url: URL, headers: [String: String], session: URLSession) async -> Data? {
        var req = URLRequest(url: url)
        req.timeoutInterval = 8
        req.httpShouldHandleCookies = false
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        guard let (data, response) = try? await session.data(for: req),
              let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              data.count < 2_000_000, data.starts(with: Data("#EXTM3U".utf8)) else { return nil }
        return data
    }

    /// The source on screen failed (an error, no start in time, an end
    /// right away): the next fallback, else the message — once.
    private func externalFailed() {
        guard !isClosed, channel.external else { return }
        if externalAttempt + 1 < externalSources.count {
            externalAttempt += 1
            let target = incoming ?? engine
            target.unload()
            tryExternal(into: target)
        } else {
            failExternal(L10n.tvExtFailed)
        }
    }

    private func failExternal(_ message: String) {
        token += 1
        loadTask?.cancel()
        probeTask?.cancel()
        phase = .failed(message)
        dropIncoming()
        engine.unload()
        publishNowPlaying()
    }

    private func fail(_ error: Error) {
        deps.consume(error)
        log.error("live: \(error.logDescription, privacy: .public)")
        phase = .failed(Self.message(error))
        dropIncoming()
        engine.unload()
        publishNowPlaying()
    }

    // MARK: the held picture

    /// The new channel's layer drew its first frame: it takes the screen,
    /// the held player lets go.
    public func firstFrame(of shown: PlayerEngine) {
        guard !isClosed, let next = incoming, next === shown else { return }
        let old = engine
        old.onChange = nil
        old.unload()
        if old !== next {
            renditions[ObjectIdentifier(old)] = nil
            variants[ObjectIdentifier(old)] = nil
        }
        incoming = nil
        incomingPlayingSince = nil
        engine = next
        next.onChange = { [weak self] event in self?.engineChanged(event) }
        pip.follow(next.avPlayer)
        appliedTracks = nil
        engineChanged(.time)
        publishNowPlaying()
    }

    private func incomingChanged(_ event: PlayerEngineEvent, _ next: PlayerEngine) {
        guard !isClosed, incoming === next else { return }
        switch event {
        case .status:
            if next.status == .failed {
                // the held picture is the old channel: it goes, the new one is asked why
                firstFrame(of: next)
                streamFailed()
            }
        case .time:
            guard next.rate > 0, !next.isBuffering, next.status == .readyToPlay else { return }
            if next.avPlayer == nil { firstFrame(of: next); return }
            let since = incomingPlayingSince ?? Date()
            incomingPlayingSince = since
            if Date().timeIntervalSince(since) >= firstFrameFallback { firstFrame(of: next) }
        case .ended, .external:
            break
        }
    }

    private func dropIncoming() {
        guard let old = incoming else { return }
        renditions[ObjectIdentifier(old)] = nil
        variants[ObjectIdentifier(old)] = nil
        old.onChange = nil
        old.unload()
        incoming = nil
        incomingPlayingSince = nil
    }

    // MARK: Now Playing

    /// The lock screen and Control Center: the programme and the channel, live.
    func publishNowPlaying(at now: Date = Date()) {
        guard !isClosed else { return }
        let air = onAir(at: now)
        let playing = phase == .playing && wantsPlay
        nowPlaying.update(LiveNowPlaying.Info(
            title: air.now?.fullTitle ?? L10n.channelLabel(number: channel.number, name: channel.name),
            channel: L10n.channelLabel(number: channel.number, name: channel.name),
            playing: playing))
        nowPlaying.setArtwork(.init(refs: [air.now?.poster, air.now?.backdrop]), api: deps.api)
    }

    /// The server's words for a failure, or the app's own for none.
    static func message(_ error: Error) -> String? {
        if case APIError.offline = error { return L10n.offline }
        return (error as? APIError)?.message
    }

    private func engineChanged(_ event: PlayerEngineEvent) {
        guard !isClosed, !(isHolding && event == .status && engine.status == .failed) else { return }
        switch event {
        case .status:
            if engine.status == .failed { streamFailed() }
        case .time:
            if phase == .starting, engine.rate > 0, !engine.isBuffering, engine.status == .readyToPlay {
                phase = .playing
                probeTask?.cancel()
                if channel.external { externalPlayingSince = Date() }
            }
            if engine.status == .readyToPlay { applyTracks() }
            publishNowPlaying()
        case .ended:
            // a live playlist does not end; one that did is asked for again
            // (not the held picture: the next channel is on its way)
            if isHolding { break }
            if channel.external, Date().timeIntervalSince(externalPlayingSince ?? .distantFuture) < 10 {
                // a source that ends as soon as it starts is a broken one, not a programme over
                externalFailed()
            } else {
                load()
            }
        case .external:
            break
        }
    }

    /// AVPlayer gave up mid-stream: ask the server why (its own words), or
    /// say the channel cannot be shown.
    private func streamFailed() {
        if channel.external {
            externalFailed()
            return
        }
        token += 1
        let t = token
        phase = .failed(nil)
        let id = channel.id, deps = deps, q = streamQuality
        probeTask?.cancel()
        probeTask = Task { [weak self] in
            do {
                let url = try await deps.mediaKeys.keyed(await deps.api.liveURL(channelId: id, quality: q))
                try await LiveWaiter.wait(url: url, using: deps.playlistSession, timeout: 5)
            } catch {
                guard let self, t == self.token, !Task.isCancelled else { return }
                self.phase = .failed(Self.message(error))
            }
        }
    }

    // MARK: the last channel, the defaults, the renditions

    /// A TV's «last channel» (not media progress): the server writes only that row.
    private func tunedIn(_ id: Int64) {
        let api = deps.api
        Task { try? await api.setLastChannel(id: id) }
    }

    private func loadPrefs() {
        let api = deps.api
        Task { [weak self] in
            guard let p = try? await api.playbackPrefs() else { return }
            self?.prefs = p
            self?.applyTracks(force: true)
        }
    }

    /// Selects the voice and the subtitles of the programme on air in the
    /// stream: the HLS renditions whose NAME is the chosen entries' `name`.
    /// Runs when the stream is ready, at each programme boundary, after a
    /// zap and on the viewer's pick; a stream without renditions (an older
    /// server) has no options and nothing changes.
    private func applyTracks(force: Bool = false) {
        guard !isClosed, engine.status == .readyToPlay else { return }
        if channel.external {
            applyStreamTracks(force: force)
            return
        }
        let audio = selectedAudio(), subtitle = selectedSubtitle()
        let key = "\(ObjectIdentifier(engine).hashValue)|\(onAir(at: Date()).now?.id ?? "")|\(audio?.name ?? "-")|\(subtitle?.name ?? "-")"
        guard force || key != appliedTracks else { return }
        appliedTracks = key
        let target = engine
        let master = renditions[ObjectIdentifier(target)] ?? LiveRenditions()
        applyTask?.cancel()
        let log = log
        applyTask = Task { [weak target] in
            guard let target else { return }
            let audible = await target.audibleMediaOptions()
            if let audio, let i = Self.option(for: audio, in: audible, renditions: master.audio) { await target.selectAudible(i) }
            let legible = await target.legibleMediaOptions()
            if let subtitle, let i = Self.option(for: subtitle, in: legible, renditions: master.subtitles) {
                await target.selectLegible(i)
            } else if !legible.isEmpty {
                await target.selectLegible(nil)
            }
            // what really plays: the selected option and the master rendition it is
            let selected = await target.selectedAudible()
            let playing = selected.flatMap { i -> String? in
                guard audible.indices.contains(i) else { return nil }
                let rendition = Self.renditionName(ofOption: i, in: audible, renditions: master.audio)
                return "\(rendition ?? "?") [option \(i) «\(audible[i].displayName)» \(audible[i].lang)]"
            }
            log.info("""
                live tracks: audio \(audio?.name ?? "-", privacy: .public) → \(playing ?? "-", privacy: .public) \
                of \(audible.count) options / \(master.audio.map(\.name), privacy: .public), \
                subtitles \(subtitle?.name ?? "off", privacy: .public) of \(legible.count) options / \(master.subtitles.map(\.name), privacy: .public)
                """)
        }
    }

    /// An external stream: reads its audible / legible options (named by its
    /// master where it could be read), then selects the channel's kept pick,
    /// else the profile's languages.
    private func applyStreamTracks(force: Bool) {
        let target = engine
        let master = renditions[ObjectIdentifier(target)] ?? LiveRenditions()
        let pick = externalChoice
        let key = "x\(ObjectIdentifier(target).hashValue)|\(channel.id)|\(master.audio.count)/\(master.subtitles.count)|\(String(describing: pick))|\(prefs.audioLangs)"
        guard force || key != appliedTracks else { return }
        appliedTracks = key
        applyTask?.cancel()
        let log = log
        applyTask = Task { [weak self, weak target] in
            guard let target else { return }
            let audible = await target.audibleMediaOptions()
            let legible = await target.legibleMediaOptions()
            guard let self, !Task.isCancelled, target === self.engine, self.channel.external else { return }
            let list = StreamTrackList(
                audio: ExternalTracks.entries(options: audible.map { ($0.name, $0.lang) }, renditions: master.audio),
                subtitles: ExternalTracks.entries(options: legible.map { ($0.menuName, $0.lang) }, renditions: master.subtitles))
            if self.streamTracks != list { self.streamTracks = list }
            let audio = self.selectedAudio(), subtitle = self.selectedSubtitle()
            if let audio, let i = ExternalTracks.index(of: audio), audible.count > 1 { await target.selectAudible(i) }
            if let subtitle, let i = ExternalTracks.index(of: subtitle) {
                await target.selectLegible(i)
            } else if !legible.isEmpty {
                await target.selectLegible(nil)
            }
            log.info("""
                live tracks (external): audio \(audio?.name ?? "-", privacy: .public) of \(list.audio.map(\.name), privacy: .public), \
                subtitles \(subtitle?.name ?? "off", privacy: .public) of \(list.subtitles.map(\.name), privacy: .public)
                """)
        }
    }

    /// The option of an entry (LiveRenditions): aligned with the master's
    /// rendition of that NAME (by title, else the master's order checked
    /// by language, else the order within the language), else an option
    /// titled so, else the first option of the entry's language.
    static func option(for track: ChannelTrack, in options: [MediaOption], renditions: [HLSRendition]) -> Int? {
        LiveRenditions.option(named: track.name, lang: track.lang, options: options.map { ($0.name, $0.lang) }, renditions: renditions)
    }

    /// The master NAME of option `index` (nil: the options cannot be told apart).
    static func renditionName(ofOption index: Int, in options: [MediaOption], renditions: [HLSRendition]) -> String? {
        LiveRenditions.name(ofOption: index, options: options.map { ($0.name, $0.lang) }, renditions: renditions)
            ?? (options.indices.contains(index) ? options[index].name : nil)
    }

    // MARK: the guide

    /// Loads the channel's guide now and again when the programme on air ends
    /// (`guideWait`), and the channel list now and every `channelListInterval`
    /// (a channel added or gone moves channel up / down). A zap asks the new
    /// channel's guide, not the list again.
    private func watchGuide() {
        guideTask?.cancel()
        let id = channel.id, api = deps.api, every = guideInterval
        guideTask = Task { [weak self] in
            while !Task.isCancelled {
                var wait = every
                if let guide = try? await api.channelGuide(id: id), guide.channel.id == id {
                    guard let self, !Task.isCancelled, self.channel.id == id else { return }
                    self.programs = guide.programs
                    self.channel = guide.channel
                    self.publishNowPlaying()
                    wait = Self.guideWait(guide.programs, now: Date(), fallback: every)
                }
                if let self, self.channelListIsDue, let list = try? await api.channels(), !list.channels.isEmpty {
                    guard !Task.isCancelled else { return }
                    self.channelsFetchedAt = .now
                    // the same list (a favourite starred elsewhere joins it), the channel on screen always in it
                    let sorted = Channels.filtered(list.channels, self.filter, exclusive: Channels.exclusiveIDs(list.categories))
                    self.channels = sorted.contains { $0.id == self.channel.id } ? sorted : sorted + [self.channel]
                }
                try? await Task.sleep(for: wait)
            }
        }
    }

    private var channelListIsDue: Bool {
        guard let fetched = channelsFetchedAt else { return true }
        // a little early is on time: the loop wakes a request's length before the mark
        return ContinuousClock.now - fetched >= channelListInterval * 0.9
    }

    /// How long until the guide changes: the programme on air ends (a second
    /// later), but not later than 5 minutes (a guide that was rescheduled
    /// shows) nor sooner than 5 seconds; `fallback` when none is on air.
    static func guideWait(_ programs: [ChannelProgram], now: Date, fallback: Duration) -> Duration {
        guard let end = programs.filter({ $0.start <= now && $0.end > now }).map(\.end).min() else { return fallback }
        return .seconds(min(max(end.timeIntervalSince(now) + 1, 5), 300))
    }
}
