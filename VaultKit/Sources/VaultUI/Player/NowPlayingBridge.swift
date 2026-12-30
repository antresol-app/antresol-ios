import Foundation
import MediaPlayer
import os
import VaultCore
#if canImport(UIKit)
import UIKit
public typealias PlatformImage = UIImage
#elseif canImport(AppKit)
import AppKit
public typealias PlatformImage = NSImage
#endif

/// What the system controls ask the audio player to do.
public enum RemoteCommand: Sendable, Equatable {
    case play, pause, togglePlayPause
    case nextTrack, previousTrack
    case skipForward(Double), skipBackward(Double)
    case changePosition(Double)
    case changeRate(Double)
    /// The car's shuffle and repeat buttons.
    case setShuffle(Bool)
    case setRepeat(RepeatMode)
}

/// The audio player as the system controls see it.
@MainActor
protocol RemoteCommandTarget: AnyObject {
    func perform(_ command: RemoteCommand)
}

/// What the lock screen, Control Center and the Mac's Now Playing show.
public struct NowPlayingInfo: Equatable {
    public var title: String
    /// Music: the artist; a book: the chapter.
    public var artist: String?
    /// Music: the album; a book: the author.
    public var album: String?
    public var duration: Double
    public var elapsed: Double
    /// 0 while paused.
    public var rate: Double
    /// The speed a play resumes at.
    public var defaultRate: Double
}

/// The lock screen and remote commands of the audio player (web
/// mediaSession.ts). One owner at a time: the video player takes the
/// commands over (`detach`) and the audio player claims them back when it
/// closes (`attach`).
///
/// - Music: play, pause, play/pause, next and previous track, scrubbing.
/// - Books: −15 / +30 s, the speed (`SpeedSteps.all`), next and previous
///   track move between chapters, scrubbing.
@MainActor
public final class NowPlayingBridge {
    public enum Mode: Sendable, Equatable { case music, book }

    /// Where the artwork comes from.
    public enum CoverSource: Sendable, Equatable {
        /// A cover saved with a download.
        case local(URL)
        /// The server's image (or a foreign one through the credential-less session).
        case remote(URL)
        case none
    }

    public static let skipBack: Double = 15
    public static let skipForward: Double = 30

    /// The shared command center as read back right after this bridge set
    /// it (in the same main-actor turn, so no other player is in between).
    public struct Commands: Equatable, Sendable {
        public var enabled: Set<String> = []
        public var skipBackward: [Double] = []
        public var skipForward: [Double] = []
        public var rates: [Double] = []
    }

    weak var target: RemoteCommandTarget?
    public private(set) var mode: Mode?
    private var targets: [(MPRemoteCommand, Any)] = []
    public private(set) var last: NowPlayingInfo?
    public private(set) var commands = Commands()
    /// A CarPlay screen is connected: a book's buttons skip seconds (−15 / +30,
    /// as Apple Podcasts), not tracks, and songs tell it their shuffle and repeat.
    public var carConnected = false {
        didSet { if carConnected != oldValue { applyCar() } }
    }
    private var shuffled = false
    private var repeatMode = RepeatMode.off
    private var artwork: MPMediaItemArtwork?
    private var artworkKey: String?
    private var artworkTask: Task<Void, Never>?

    public init() {}

    public var isAttached: Bool { mode != nil }

    /// Registers the commands of `mode` (replacing an earlier registration).
    func attach(mode: Mode, to target: RemoteCommandTarget) {
        if self.mode == mode, !targets.isEmpty, self.target === target { return }
        removeTargets()
        self.mode = mode
        self.target = target
        let center = MPRemoteCommandCenter.shared()
        let book = mode == .book
        add(center.playCommand, .play)
        add(center.pauseCommand, .pause)
        add(center.togglePlayPauseCommand, .togglePlayPause)
        add(center.nextTrackCommand, .nextTrack)
        add(center.previousTrackCommand, .previousTrack)
        addPosition(center.changePlaybackPositionCommand)
        if book {
            center.skipBackwardCommand.preferredIntervals = [NSNumber(value: Self.skipBack)]
            center.skipForwardCommand.preferredIntervals = [NSNumber(value: Self.skipForward)]
            addSkip(center.skipBackwardCommand, forward: false)
            addSkip(center.skipForwardCommand, forward: true)
            center.changePlaybackRateCommand.supportedPlaybackRates = SpeedSteps.all.map { NSNumber(value: $0) }
            addRate(center.changePlaybackRateCommand)
        } else {
            // music has no skips and no speed
            for c in [center.skipBackwardCommand, center.skipForwardCommand, center.changePlaybackRateCommand] as [MPRemoteCommand] {
                c.isEnabled = false
            }
        }
        addModes(center)
        last = nil
        applyCar()
    }

    /// Shuffle and repeat as the player has them.
    func setModes(shuffled: Bool, repeatMode: RepeatMode) {
        self.shuffled = shuffled
        self.repeatMode = repeatMode
        guard isAttached else { return }
        let center = MPRemoteCommandCenter.shared()
        center.changeShuffleModeCommand.currentShuffleType = shuffled ? .items : .off
        center.changeRepeatModeCommand.currentRepeatType = switch repeatMode {
        case .off: .off
        case .all: .all
        case .one: .one
        }
    }

    private func applyCar() {
        guard isAttached else { return }
        let center = MPRemoteCommandCenter.shared()
        let tracks = !(carConnected && mode == .book)
        center.nextTrackCommand.isEnabled = tracks
        center.previousTrackCommand.isEnabled = tracks
        let modes = carConnected && mode == .music
        center.changeShuffleModeCommand.isEnabled = modes
        center.changeRepeatModeCommand.isEnabled = modes
        setModes(shuffled: shuffled, repeatMode: repeatMode)
        commands = Self.readBack(center)
    }

    private func addModes(_ center: MPRemoteCommandCenter) {
        let shuffle = center.changeShuffleModeCommand
        targets.append((shuffle, shuffle.addTarget { [weak self] event in
            guard let e = event as? MPChangeShuffleModeCommandEvent else { return .commandFailed }
            let on = e.shuffleType != .off
            MainActor.assumeIsolated { self?.handle(.setShuffle(on)) }
            return .success
        }))
        let repeating = center.changeRepeatModeCommand
        targets.append((repeating, repeating.addTarget { [weak self] event in
            guard let e = event as? MPChangeRepeatModeCommandEvent else { return .commandFailed }
            let mode: RepeatMode = switch e.repeatType {
            case .one: .one
            case .all: .all
            default: .off
            }
            MainActor.assumeIsolated { self?.handle(.setRepeat(mode)) }
            return .success
        }))
    }

    /// What the center holds: the enabled commands, the skip intervals and
    /// the speeds of the enabled ones.
    private static func readBack(_ center: MPRemoteCommandCenter) -> Commands {
        let named: [(String, MPRemoteCommand)] = [
            ("play", center.playCommand), ("pause", center.pauseCommand), ("togglePlayPause", center.togglePlayPauseCommand),
            ("nextTrack", center.nextTrackCommand), ("previousTrack", center.previousTrackCommand),
            ("changePlaybackPosition", center.changePlaybackPositionCommand), ("skipBackward", center.skipBackwardCommand),
            ("skipForward", center.skipForwardCommand), ("changePlaybackRate", center.changePlaybackRateCommand),
        ]
        var c = Commands(enabled: Set(named.filter { $0.1.isEnabled }.map(\.0)))
        if center.skipBackwardCommand.isEnabled { c.skipBackward = center.skipBackwardCommand.preferredIntervals.map(\.doubleValue) }
        if center.skipForwardCommand.isEnabled { c.skipForward = center.skipForwardCommand.preferredIntervals.map(\.doubleValue) }
        if center.changePlaybackRateCommand.isEnabled { c.rates = center.changePlaybackRateCommand.supportedPlaybackRates.map(\.doubleValue) }
        return c
    }

    /// Hands the commands and the info back (the video player takes over, or nothing plays).
    func detach() {
        removeTargets()
        mode = nil
        target = nil
        last = nil
        commands = Commands()
        artworkTask?.cancel()
        artworkTask = nil
        artwork = nil
        artworkKey = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        #if os(macOS)
        MPNowPlayingInfoCenter.default().playbackState = .stopped
        #endif
    }

    /// A command from the system (the handlers call it; tests too).
    public func handle(_ command: RemoteCommand) {
        target?.perform(command)
    }

    /// Publishes the info. The player calls it when something the system
    /// shows changed (play, pause, seek, rate, track or chapter), not on
    /// every tick: the system runs the clock from `elapsed` and `rate`.
    func update(_ info: NowPlayingInfo) {
        guard isAttached else { return }
        last = info
        publish(info)
    }

    private func publish(_ info: NowPlayingInfo) {
        var d: [String: Any] = [
            MPMediaItemPropertyTitle: info.title,
            MPMediaItemPropertyPlaybackDuration: max(0, info.duration),
            MPNowPlayingInfoPropertyElapsedPlaybackTime: max(0, info.elapsed),
            MPNowPlayingInfoPropertyPlaybackRate: info.rate,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: info.defaultRate,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
        if let a = info.artist { d[MPMediaItemPropertyArtist] = a }
        if let a = info.album { d[MPMediaItemPropertyAlbumTitle] = a }
        if let artwork { d[MPMediaItemPropertyArtwork] = artwork }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = d
        // an iPhone tells it from the audio session; the simulator's car screen has no pause button without it
        #if os(macOS) || targetEnvironment(simulator)
        MPNowPlayingInfoCenter.default().playbackState = info.rate > 0 ? .playing : .paused
        #endif
    }

    /// Loads the artwork for `key` once (a downloaded cover first, else the
    /// server's image) and republishes the info with it.
    func setArtwork(key: String, ref: String?, local: LocalMedia, api: APIClient?) {
        guard key != artworkKey else { return }
        artworkKey = key
        artwork = nil
        artworkTask?.cancel()
        artworkTask = Task { [weak self] in
            let source = await Self.coverSource(key: key, ref: ref, local: local, api: api)
            guard let image = await Self.loadCover(source, api: api), !Task.isCancelled else { return }
            guard let self, self.artworkKey == key else { return }
            self.artwork = Self.artwork(image)
            if let last = self.last { self.publish(last) }
        }
    }

    /// `LocalMedia.localCover(key:)` when the item is saved, else the image reference.
    public static func coverSource(key: String, ref: String?, local: LocalMedia, api: APIClient?,
                                   pixels: Int = artworkPixels) async -> CoverSource {
        if let file = await local.localCover(key: key) { return .local(file) }
        // the step for the size it is drawn at, not the cover's original
        guard let api, let url = imageURL(server: await api.resolver.ready(), ref: ref, width: pixels) else { return .none }
        return .remote(url)
    }

    /// The longest side of the system's artwork, in pixels (the lock screen
    /// and Control Centre draw it far smaller than a cover's original).
    public static let artworkPixels = 1024

    /// The cover read and decoded off the main actor, no larger than `pixels` a side.
    public static func loadCover(_ source: CoverSource, api: APIClient?, pixels: Int = artworkPixels) async -> PlatformImage? {
        let data: Data?
        switch source {
        case .local(let file):
            data = await ArtworkPipeline.read(file)
        case .remote(let url):
            guard let api else { return nil }
            data = try? await api.data(from: url).0
        case .none:
            return nil
        }
        let frame = ArtworkPipeline.PixelSize(width: pixels, height: pixels)
        guard let data, let cg = await ArtworkPipeline.decode(data, frame: frame, fill: false)?.image else { return nil }
        #if canImport(UIKit)
        return UIImage(cgImage: cg)
        #else
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        #endif
    }

    /// The system calls the handler on its own queue: built off the main
    /// actor, with a `@Sendable` closure that only reads the image.
    public nonisolated static func artwork(_ image: PlatformImage) -> MPMediaItemArtwork {
        return MPMediaItemArtwork(boundsSize: image.size) { @Sendable _ in image }
    }

    // MARK: targets

    private func add(_ command: MPRemoteCommand, _ action: RemoteCommand) {
        command.isEnabled = true
        let token = command.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.handle(action) }
            return .success
        }
        targets.append((command, token))
    }

    private func addSkip(_ command: MPSkipIntervalCommand, forward: Bool) {
        command.isEnabled = true
        let fallback = forward ? Self.skipForward : Self.skipBack
        let token = command.addTarget { [weak self] event in
            let interval = (event as? MPSkipIntervalCommandEvent)?.interval ?? fallback
            MainActor.assumeIsolated { self?.handle(forward ? .skipForward(interval) : .skipBackward(interval)) }
            return .success
        }
        targets.append((command, token))
    }

    private func addPosition(_ command: MPChangePlaybackPositionCommand) {
        command.isEnabled = true
        let token = command.addTarget { [weak self] event in
            guard let e = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let position = e.positionTime
            MainActor.assumeIsolated { self?.handle(.changePosition(position)) }
            return .success
        }
        targets.append((command, token))
    }

    private func addRate(_ command: MPChangePlaybackRateCommand) {
        command.isEnabled = true
        let token = command.addTarget { [weak self] event in
            guard let e = event as? MPChangePlaybackRateCommandEvent else { return .commandFailed }
            let rate = Double(e.playbackRate)
            MainActor.assumeIsolated { self?.handle(.changeRate(rate)) }
            return .success
        }
        targets.append((command, token))
    }

    /// Removes the handlers and greys the buttons out (until the next owner enables its own).
    private func removeTargets() {
        for (command, token) in targets {
            command.removeTarget(token)
            command.isEnabled = false
        }
        targets = []
    }
}
