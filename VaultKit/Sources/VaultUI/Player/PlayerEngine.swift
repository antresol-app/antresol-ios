import AVFoundation
import VideoToolbox
import os
import VaultCore

public enum PlayerEngineStatus: Sendable, Equatable {
    case unknown
    case readyToPlay
    case failed
}

/// What changed in the engine; the controller reads the new values itself.
public enum PlayerEngineEvent: Sendable, Equatable {
    /// The item's status (ready or failed).
    case status
    /// The clock moved or the rate changed (about twice a second while playing).
    case time
    /// The item played to its end.
    case ended
    /// AirPlay video started or stopped.
    case external
}

/// A thin wrapper over `AVPlayer`, so tests can script the time, the status
/// and the seekable range. Times are seconds of the current item.
@MainActor
public protocol PlayerEngine: AnyObject {
    var currentTime: Double { get }
    /// The item's own duration; `.nan` while indefinite (an EVENT playlist).
    /// The player never shows it: durations come from the server.
    var itemDuration: Double { get }
    var status: PlayerEngineStatus { get }
    var seekableTimeRanges: [ClosedRange<Double>] { get }
    var rate: Float { get }
    /// Waiting for data while asked to play.
    var isBuffering: Bool { get }
    var isExternalPlaybackActive: Bool { get }
    /// The real player for the layer, PiP and the route picker (nil in tests).
    var avPlayer: AVPlayer? { get }
    var onChange: (@MainActor (PlayerEngineEvent) -> Void)? { get set }

    /// No error-log observer: on iOS each read of `errorLog()` copies the
    /// whole log over XPC from the media server, and doing that on every new
    /// entry starved the main thread of library HLS (an endless spinner).
    func load(_ url: URL)
    /// An external channel's stream with the HTTP headers its playlist
    /// asks for (User-Agent, Referer); empty: as `load(_:)`.
    func load(_ url: URL, headers: [String: String])
    /// A stream opened at `seconds`: the item is told where to begin before
    /// it is ready, so AVFoundation opens it there; a seek once it is ready
    /// is a second round trip to the server, and the first frames come from 0 first.
    func load(_ url: URL, startAt seconds: Double)
    func play()
    func pause()
    func seek(to seconds: Double, exact: Bool) async
    func unload()
    /// The display names of the item's subtitle options (a saved copy's
    /// `mov_text` tracks).
    func legibleOptions() async -> [String]
    /// nil turns subtitles off.
    func selectLegible(_ index: Int?) async
    /// The display names of a saved copy's audio tracks (its audible group).
    func audibleOptions() async -> [String]
    /// The option the item plays now (nil without a group).
    func selectedAudible() async -> Int?
    func selectAudible(_ index: Int) async
    /// The audible / legible options with their NAME (title metadata) and
    /// language. Requirements, not just extension methods: called through
    /// `PlayerEngine`, an extension-only method is statically dispatched and
    /// the real engine's titles and languages never reached the live player
    /// (round 4 matched on AVFoundation's display names alone).
    func audibleMediaOptions() async -> [MediaOption]
    func legibleMediaOptions() async -> [MediaOption]
}

/// A stream's audio or subtitle option as the master playlist names it:
/// `name` is the rendition's NAME when the asset carries it (its title
/// metadata), else the display name AVFoundation makes from the language
/// («Английский» for NAME="English"); `lang` its language tag.
public struct MediaOption: Equatable, Sendable {
    public var name: String
    public var displayName: String
    public var lang: String
    /// CEA-608/708 captions carried in the video (`CLOSED-CAPTIONS`), not a subtitle rendition.
    public var closedCaptions: Bool

    public init(name: String, displayName: String = "", lang: String = "", closedCaptions: Bool = false) {
        self.name = name
        self.displayName = displayName.isEmpty ? name : displayName
        self.lang = lang
        self.closedCaptions = closedCaptions
    }

    /// The name a menu shows for an external stream's option: captions marked «(CC)».
    public var menuName: String { closedCaptions ? "\(name) (CC)" : name }
}

extension PlayerEngine {
    public func load(_ url: URL, headers: [String: String]) { load(url) }
    public func load(_ url: URL, startAt seconds: Double) { load(url) }
    /// The audible / legible options with their NAME and language (default: the display names alone).
    public func audibleMediaOptions() async -> [MediaOption] { await audibleOptions().map { MediaOption(name: $0) } }
    public func legibleMediaOptions() async -> [MediaOption] { await legibleOptions().map { MediaOption(name: $0) } }
    public func audibleOptions() async -> [String] { [] }
    public func selectedAudible() async -> Int? { nil }
    public func selectAudible(_ index: Int) async {}
}

/// The real engine: one `AVPlayer` that plays one item at a time.
@MainActor
public final class AVPlayerEngine: PlayerEngine {
    public let player = AVPlayer()
    public var onChange: (@MainActor (PlayerEngineEvent) -> Void)?

    private var timeToken: Any?
    private var endToken: NSObjectProtocol?
    private var statusObservation: NSKeyValueObservation?
    private var externalObservation: NSKeyValueObservation?
    private var rateObservation: NSKeyValueObservation?
    private let log = Logger(subsystem: AppIdentifiers.logSubsystem, category: "player")

    public init() {
        player.allowsExternalPlayback = true
        #if os(iOS)
        player.usesExternalPlaybackWhileExternalScreenIsActive = true
        #endif
        timeToken = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.onChange?(.time) }
        }
        externalObservation = player.observe(\.isExternalPlaybackActive) { @Sendable [weak self] _, _ in
            Task { @MainActor in self?.onChange?(.external) }
        }
        rateObservation = player.observe(\.timeControlStatus) { @Sendable [weak self] _, _ in
            Task { @MainActor in self?.onChange?(.time) }
        }
    }

    isolated deinit {
        if let timeToken { player.removeTimeObserver(timeToken) }
        if let endToken { NotificationCenter.default.removeObserver(endToken) }
    }

    public var avPlayer: AVPlayer? { player }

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

    public var seekableTimeRanges: [ClosedRange<Double>] {
        (player.currentItem?.seekableTimeRanges ?? []).compactMap { value in
            let r = value.timeRangeValue
            guard r.start.isNumeric, r.end.isNumeric, r.end >= r.start else { return nil }
            return r.start.seconds...r.end.seconds
        }
    }

    public var rate: Float { player.rate }
    public var isBuffering: Bool { player.timeControlStatus == .waitingToPlayAtSpecifiedRate }
    public var isExternalPlaybackActive: Bool { player.isExternalPlaybackActive }

    public func load(_ url: URL) { load(url, headers: [:]) }

    /// The options AVURLAsset takes for an external stream's headers: the
    /// User-Agent by its public key, every header (Referer too) by
    /// "AVURLAssetHTTPHeaderFieldsKey" — honoured by AVFoundation on iOS,
    /// iPadOS, tvOS and macOS for the playlist, its variants and segments.
    nonisolated static func assetOptions(headers: [String: String]) -> [String: Any] {
        guard !headers.isEmpty else { return [:] }
        var options: [String: Any] = ["AVURLAssetHTTPHeaderFieldsKey": headers]
        if let ua = headers["User-Agent"] { options[AVURLAssetHTTPUserAgentKey] = ua }
        return options
    }

    public func load(_ url: URL, headers: [String: String]) {
        let item = headers.isEmpty ? AVPlayerItem(url: url)
            : AVPlayerItem(asset: AVURLAsset(url: url, options: Self.assetOptions(headers: headers)))
        statusObservation = item.observe(\.status) { @Sendable [weak self] item, _ in
            if item.status == .failed {
                // not the whole error: it carries the URL, and the URL the media key
                let message = item.error?.logDescription ?? "unknown"
                Logger(subsystem: AppIdentifiers.logSubsystem, category: "player").error("item failed: \(message, privacy: .public)")
            }
            Task { @MainActor in self?.onChange?(.status) }
        }
        if let endToken { NotificationCenter.default.removeObserver(endToken) }
        endToken = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.onChange?(.ended) }
        }
        player.replaceCurrentItem(with: item)
    }

    public func load(_ url: URL, startAt seconds: Double) {
        load(url)
        guard seconds > 0, let item = player.currentItem else { return }
        // AVFoundation holds a seek on an item that is not ready yet and runs it as the
        // first thing once it is: the stream opens at the position (to the nearest
        // keyframe, as a fast seek would land), not at 0 and then again
        let at = CMTime(seconds: seconds, preferredTimescale: 600)
        item.seek(to: at, toleranceBefore: .positiveInfinity, toleranceAfter: .positiveInfinity, completionHandler: nil)
    }

    public func play() { player.play() }
    public func pause() { player.pause() }

    public func seek(to seconds: Double, exact: Bool) async {
        let time = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
        let tolerance: CMTime = exact ? .zero : .positiveInfinity
        await player.seek(to: time, toleranceBefore: tolerance, toleranceAfter: tolerance)
    }

    public func unload() {
        player.pause()
        statusObservation = nil
        if let endToken { NotificationCenter.default.removeObserver(endToken) }
        endToken = nil
        player.replaceCurrentItem(with: nil)
    }

    public func legibleOptions() async -> [String] {
        guard let group = await legibleGroup() else { return [] }
        return group.options.map(\.displayName)
    }

    public func selectLegible(_ index: Int?) async {
        guard let item = player.currentItem, let group = await legibleGroup() else { return }
        let option = index.flatMap { group.options.indices.contains($0) ? group.options[$0] : nil }
        item.select(option, in: group)
    }

    public func audibleOptions() async -> [String] {
        guard let group = await group(.audible) else { return [] }
        return group.options.map(\.displayName)
    }

    public func selectedAudible() async -> Int? {
        guard let item = player.currentItem, let group = await group(.audible),
              let option = item.currentMediaSelection.selectedMediaOption(in: group) else { return nil }
        return group.options.firstIndex(of: option)
    }

    public func selectAudible(_ index: Int) async {
        guard let item = player.currentItem, let group = await group(.audible), group.options.indices.contains(index) else { return }
        item.select(group.options[index], in: group)
    }

    public func audibleMediaOptions() async -> [MediaOption] {
        guard let group = await group(.audible) else { return [] }
        return await Self.describe(group.options)
    }

    public func legibleMediaOptions() async -> [MediaOption] {
        guard let group = await legibleGroup() else { return [] }
        return await Self.describe(group.options)
    }

    /// The NAME of each option: its title metadata (HLS EXT-X-MEDIA NAME), else a device copy's track
    /// name (`CopyTrackNames`), else its display name.
    static func describe(_ options: [AVMediaSelectionOption]) async -> [MediaOption] {
        var out: [MediaOption] = []
        for o in options {
            let titles = AVMetadataItem.metadataItems(from: o.commonMetadata, filteredByIdentifier: .commonIdentifierTitle)
            var title = try? await titles.first?.load(.stringValue)
            if title?.isEmpty ?? true { title = await CopyTrackNames.name(of: o) }
            out.append(MediaOption(name: title ?? o.displayName, displayName: o.displayName, lang: o.extendedLanguageTag ?? o.locale?.identifier ?? "",
                                   closedCaptions: o.mediaType == .closedCaption))
        }
        return out
    }

    private func legibleGroup() async -> AVMediaSelectionGroup? { await group(.legible) }

    private func group(_ characteristic: AVMediaCharacteristic) async -> AVMediaSelectionGroup? {
        guard let asset = player.currentItem?.asset else { return nil }
        do {
            return try await asset.loadMediaSelectionGroup(for: characteristic)
        } catch {
            log.error("media options: \(error.logDescription, privacy: .public)")
            return nil
        }
    }
}

/// A device copy's track names. In the server's MP4 copy a track's title is
/// in the track's user data (`udta/name`): AVFoundation's display name of the
/// option is only its language and codec, and the name comes as the ISO user
/// data item `uiso/name`, raw bytes (UTF-8, sometimes with a trailing NUL).
enum CopyTrackNames {
    static let identifier = AVMetadataIdentifier(rawValue: "uiso/name")

    /// The option's `uiso/name`, nil when it has none.
    static func name(of option: AVMediaSelectionOption) async -> String? {
        let items = option.metadata(forFormat: AVMetadataFormat.isoUserData.rawValue).filter { $0.identifier == identifier }
        for item in items {
            if let data = try? await item.load(.dataValue), let s = decode(data) { return s }
            if let s = try? await item.load(.stringValue), !s.isEmpty { return s }
        }
        return nil
    }

    /// The raw bytes of a `name` item as text: UTF-8 without the NULs and spaces around it.
    static func decode(_ data: Data) -> String? {
        guard let s = String(data: data, encoding: .utf8) else { return nil }
        let t = s.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{0}")))
        return t.isEmpty ? nil : t
    }
}

/// What this device decodes in hardware (for `PlayCaps.apple(av1:)`).
enum VideoCaps {
    static var hardwareAV1: Bool { VTIsHardwareDecodeSupported(kCMVideoCodecType_AV1) }

    /// What the server is told when a title's offers are asked: the codecs playback is asked with, the tallest
    /// picture the «Качество» setting and «Экономия трафика» allow (nil: any), whether the screen takes HDR now,
    /// the Dolby Vision profiles that show right, and that HEVC plays only in fMP4 (every stream here plays in
    /// Apple's `AVPlayer`).
    static func offers(quality: String?, dataSaver: Bool) -> OfferCaps {
        let chosen = quality.flatMap(Int.init)
        let height = dataSaver ? min(chosen ?? DataSaver.maxHeight, DataSaver.maxHeight) : chosen
        let hdr = AVPlayer.eligibleForHDRPlayback
        return OfferCaps(videoCodecs: PlayCaps.apple(av1: hardwareAV1).videoCodecs, maxHeight: height, hdr: hdr,
                         dvProfiles: dolbyVisionProfiles(hdr: hdr), hevcTS: false)
    }

    /// Profile 5 (no HDR10 base) and 8, where the chip decodes Dolby Vision and the screen takes HDR.
    private static func dolbyVisionProfiles(hdr: Bool) -> [Int] {
        guard hdr, VTIsHardwareDecodeSupported(kCMVideoCodecType_DolbyVisionHEVC) else { return [] }
        return [5, 8].filter { AVURLAsset.isPlayableExtendedMIMEType("video/mp4; codecs=\"dvh1.0\($0).06\"") }
    }
}
