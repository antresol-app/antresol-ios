import AVFoundation
import os
import VaultCore

/// What changed in the audio engine; the player reads the new values itself.
public enum AudioEngineEvent: Sendable, Equatable {
    /// The current item's status (ready or failed).
    case status
    /// The clock moved or the rate changed.
    case time
    /// The current item ended and the pre-enqueued next one took over (gapless).
    case advanced
    /// The current item ended with nothing enqueued after it.
    case ended
}

/// A thin wrapper over `AVQueuePlayer`, so tests can script the clock and
/// the ends of items. Times are seconds of the current item.
@MainActor
public protocol AudioEngine: AnyObject {
    var currentTime: Double { get }
    /// The item's own length; `.nan` while unknown (a transcode).
    var itemDuration: Double { get }
    var status: PlayerEngineStatus { get }
    /// The rate it plays at now (0 while paused).
    var rate: Float { get }
    /// What `play()` uses, also when the lock screen resumes playback.
    var defaultRate: Float { get set }
    var volume: Float { get set }
    /// Audiobooks: the spectral pitch algorithm (speech stays natural at 2×).
    var spectral: Bool { get set }
    var isBuffering: Bool { get }
    /// Items enqueued after the current one.
    var upcomingCount: Int { get }
    var onChange: (@MainActor (AudioEngineEvent) -> Void)? { get set }
    /// The player the Mac's AirPlay picker routes (nil for fakes).
    var avPlayer: AVPlayer? { get }

    /// Drops everything and makes `url` the current item, starting
    /// `startAt` seconds in (a direct file seeks there once ready).
    func replace(with url: URL, startAt: Double)
    /// Adds `url` after the last item (gapless: it starts when the current one ends).
    func enqueue(_ url: URL)
    /// Removes the items after the current one.
    func removeUpcoming()
    func play()
    func pause()
    func seek(to seconds: Double) async
    func unload()
    /// «Выравнивание громкости»: the item of `url` (loaded now or later)
    /// plays at `gain` (0…1) through its own audio mix, so a gapless change
    /// never carries one track's level into the next.
    func setGain(_ gain: Float, for url: URL)
}

public extension AudioEngine {
    func setGain(_ gain: Float, for url: URL) {}
}

/// The real engine: an `AVQueuePlayer` with at most one item waiting.
@MainActor
public final class AVQueueAudioEngine: AudioEngine {
    public let player = AVQueuePlayer()
    public var avPlayer: AVPlayer? { player }
    public var onChange: (@MainActor (AudioEngineEvent) -> Void)?
    public var spectral = false {
        didSet { for item in player.items() { item.audioTimePitchAlgorithm = algorithm } }
    }

    /// The items in queue order (the current one first), as handed over.
    private var queued: [AVPlayerItem] = []
    /// A start position waiting for the current item to become ready.
    private var pendingStart: Double?
    private var timeToken: Any?
    /// The observers of the items' ends, one per item in the queue (`forget`).
    private var endTokens: [ObjectIdentifier: NSObjectProtocol] = [:]
    private var statusObservation: NSKeyValueObservation?
    private var rateObservation: NSKeyValueObservation?
    /// The gain asked for each URL (`setGain`); 1 when not asked.
    private var gains: [URL: Float] = [:]
    /// The items whose audio mix carries their gain (or need none).
    private var mixReady: Set<ObjectIdentifier> = []
    /// `volume` as set (the sleep fade); the player's own may be lower (`syncVolume`).
    private var baseVolume: Float = 1
    private var externalObservation: NSKeyValueObservation?
    private var wasExternal = false

    public init() {
        player.actionAtItemEnd = .advance
        player.allowsExternalPlayback = true
        timeToken = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.onChange?(.time) }
        }
        rateObservation = player.observe(\.timeControlStatus) { @Sendable [weak self] _, _ in
            Task { @MainActor in self?.onChange?(.time) }
        }
        externalObservation = player.observe(\.isExternalPlaybackActive) { @Sendable [weak self] _, _ in
            Task { @MainActor in self?.externalChanged() }
        }
    }

    isolated deinit {
        if let timeToken { player.removeTimeObserver(timeToken) }
        for t in endTokens.values { NotificationCenter.default.removeObserver(t) }
    }

    private var algorithm: AVAudioTimePitchAlgorithm { spectral ? .spectral : .timeDomain }

    public var currentTime: Double {
        let t = player.currentTime()
        return t.isNumeric ? t.seconds : 0
    }

    public var itemDuration: Double {
        guard let d = player.currentItem?.duration, d.isNumeric else { return .nan }
        return d.seconds
    }

    public var status: PlayerEngineStatus {
        switch player.currentItem?.status {
        case .readyToPlay?: .readyToPlay
        case .failed?: .failed
        default: .unknown
        }
    }

    public var rate: Float { player.rate }
    public var defaultRate: Float {
        get { player.defaultRate }
        set {
            player.defaultRate = newValue
            if player.rate > 0 { player.rate = newValue }
        }
    }
    public var volume: Float {
        get { baseVolume }
        set {
            baseVolume = newValue
            syncVolume()
        }
    }
    public var isBuffering: Bool { player.timeControlStatus == .waitingToPlayAtSpecifiedRate }
    public var upcomingCount: Int { max(0, queued.count - 1) }

    public func replace(with url: URL, startAt: Double) {
        player.removeAllItems()
        forget(queued)
        let item = makeItem(url)
        pendingStart = startAt > 0 ? startAt : nil
        player.insert(item, after: nil)
        queued = [item]
        let id = ObjectIdentifier(item)
        mixReady = mixReady.contains(id) ? [id] : [] // the old items are gone
        syncVolume()
        observeCurrent()
    }

    public func enqueue(_ url: URL) {
        let item = makeItem(url)
        guard player.canInsert(item, after: queued.last) else { return forget([item]) }
        player.insert(item, after: queued.last)
        queued.append(item)
    }

    public func removeUpcoming() {
        let upcoming = Array(queued.dropFirst())
        for item in upcoming { player.remove(item) }
        queued = Array(queued.prefix(1))
        forget(upcoming)
    }

    public func play() { player.play() }
    public func pause() { player.pause() }

    public func seek(to seconds: Double) async {
        guard status == .readyToPlay else {
            pendingStart = seconds
            return
        }
        let time = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
        await player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    public func setGain(_ gain: Float, for url: URL) {
        let g = min(max(gain, 0), 1)
        gains[url] = g
        if gains.count > 64 { gains = gains.filter { k, _ in queued.contains { Self.url(of: $0) == k } || k == url } }
        for item in queued where Self.url(of: item) == url { applyGain(g, to: item) }
        syncVolume()
    }

    private static func url(of item: AVPlayerItem) -> URL? { (item.asset as? AVURLAsset)?.url }

    /// The gain asked for an item (1: none).
    private func gain(of item: AVPlayerItem) -> Float { Self.url(of: item).flatMap { gains[$0] } ?? 1 }

    /// The item's audio mix at `gain`: the volume of each of its audio
    /// tracks, mixed here (the sound AirPlay gets from the audio session
    /// carries it). The tracks load first; until then — and under external
    /// playback, where the receiver decodes and an audio mix is not
    /// applied — `syncVolume` scales the player's volume instead. A newer
    /// gain asked meanwhile wins.
    private func applyGain(_ gain: Float, to item: AVPlayerItem) {
        let id = ObjectIdentifier(item)
        mixReady.remove(id)
        guard gain < 0.999 else {
            item.audioMix = nil
            mixReady.insert(id)
            return
        }
        guard let url = Self.url(of: item), !player.isExternalPlaybackActive else {
            item.audioMix = nil
            return
        }
        Task { @MainActor [weak self, weak item] in
            guard let item, let tracks = try? await item.asset.loadTracks(withMediaType: .audio), !tracks.isEmpty,
                  let self, self.gains[url] == gain, !self.player.isExternalPlaybackActive
            else { return }
            let mix = AVMutableAudioMix()
            mix.inputParameters = tracks.map { t in
                let p = AVMutableAudioMixInputParameters(track: t)
                p.setVolume(gain, at: .zero)
                return p
            }
            item.audioMix = mix
            self.mixReady.insert(ObjectIdentifier(item))
            self.syncVolume()
        }
    }

    /// The player's volume: `volume` (the sleep fade) times the current
    /// item's gain while its mix is not in place (not loaded yet, or
    /// external playback), so an item never sounds at the file's level
    /// before its mix; `volume` alone once the mix carries the gain.
    private func syncVolume() {
        var v = baseVolume
        if let current = queued.first {
            let g = gain(of: current)
            if g < 0.999, player.isExternalPlaybackActive || !mixReady.contains(ObjectIdentifier(current)) { v *= g }
        }
        if player.volume != v { player.volume = v }
    }

    /// External playback began or ended: the mixes come off (the volume
    /// scales the current item) or go back on.
    private func externalChanged() {
        let external = player.isExternalPlaybackActive
        guard external != wasExternal else { return } // KVO also fires without a change
        wasExternal = external
        for item in queued {
            if external {
                item.audioMix = nil
                mixReady.remove(ObjectIdentifier(item))
            } else {
                applyGain(gain(of: item), to: item)
            }
        }
        syncVolume()
    }

    #if DEBUG
    /// The level the player applies right now (tests).
    var appliedVolume: Float { player.volume }
    /// Whether the current item's mix carries its gain (tests).
    var currentMixReady: Bool { queued.first.map { mixReady.contains(ObjectIdentifier($0)) && $0.audioMix != nil } ?? false }
    /// How many items' ends are observed (tests).
    var watchedItems: Int { endTokens.count }
    #endif

    public func unload() {
        player.pause()
        player.removeAllItems()
        forget(queued)
        queued = []
        pendingStart = nil
        statusObservation = nil
        mixReady = []
        syncVolume()
    }

    private func makeItem(_ url: URL) -> AVPlayerItem {
        let item = AVPlayerItem(url: url)
        item.audioTimePitchAlgorithm = algorithm
        if let g = gains[url] { applyGain(g, to: item) }
        let token = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak self] note in
            let ended = note.object as? AVPlayerItem
            MainActor.assumeIsolated { self?.itemEnded(ended) }
        }
        endTokens[ObjectIdentifier(item)] = token
        return item
    }

    /// Items that left the queue: their ends are not observed any more.
    private func forget(_ items: [AVPlayerItem]) {
        for item in items {
            let id = ObjectIdentifier(item)
            mixReady.remove(id)
            if let token = endTokens.removeValue(forKey: id) { NotificationCenter.default.removeObserver(token) }
        }
    }

    /// Exactly one event per item end: `.advanced` when a pre-enqueued item
    /// takes over, `.ended` when the queue ran out.
    private func itemEnded(_ item: AVPlayerItem?) {
        guard let item, queued.first === item else { return }
        queued.removeFirst()
        forget([item])
        if queued.isEmpty {
            statusObservation = nil
            onChange?(.ended)
        } else {
            syncVolume() // the next item's level, mixed or not yet
            observeCurrent()
            onChange?(.advanced)
        }
    }

    private func observeCurrent() {
        guard let item = queued.first else { return }
        statusObservation = item.observe(\.status) { @Sendable [weak self] item, _ in
            if item.status == .failed {
                let ns = item.error as NSError?
                let under = (ns?.userInfo[NSUnderlyingErrorKey] as? NSError).map { "\($0.domain)#\($0.code)" } ?? "-"
                let message = ns.map { "\($0.domain)#\($0.code) underlying \(under): \($0.localizedDescription)" } ?? "unknown"
                Logger(subsystem: AppIdentifiers.logSubsystem, category: "audio").error("item failed: \(message, privacy: .public)")
            }
            Task { @MainActor in self?.statusChanged() }
        }
    }

    private func statusChanged() {
        if status == .readyToPlay, let start = pendingStart {
            pendingStart = nil
            let time = CMTime(seconds: start, preferredTimescale: 600)
            player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero) { @Sendable [weak self] _ in
                Task { @MainActor in self?.onChange?(.time) }
            }
        }
        onChange?(.status)
    }
}
