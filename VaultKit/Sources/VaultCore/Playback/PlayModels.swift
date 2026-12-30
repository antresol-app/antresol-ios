import Foundation

// Shapes of the playback API (internal/api/play_handlers.go,
// playback_quality.go, library_handlers.go, device_handlers.go).

/// `POST /api/play/{fileId}`.
public struct PlayRequest: Codable, Sendable, Hashable {
    public var caps: ClientCaps
    /// The ffprobe stream index of the wanted audio; nil = the file's default.
    public var audioIndex: Int?
    /// The id (`AudioTrack.src`) of the audio file beside the video that `audioIndex` names.
    public var audioSrc: String?
    public var startSec: Double
    /// auto | original | 1080 | 720 | 480
    public var quality: String
    /// The HLS session this one replaces (seek, track or quality change).
    public var replaceSession: String?
    /// An image subtitle (PGS, VobSub) to burn into the picture: the server transcodes with it.
    public var burnSubtitle: Int?
    /// «Усиление диалогов»: auto (the profile's stored choice) | on | off (the server keeps it for
    /// the profile); nil where no switch applies.
    public var enhanceDialogue: String?

    public init(caps: ClientCaps, audioIndex: Int? = nil, audioSrc: String? = nil, startSec: Double, quality: String = "auto",
                replaceSession: String? = nil, burnSubtitle: Int? = nil, enhanceDialogue: String? = nil) {
        self.enhanceDialogue = enhanceDialogue
        self.burnSubtitle = burnSubtitle
        self.caps = caps
        self.audioIndex = audioIndex
        self.audioSrc = audioSrc
        self.startSec = startSec
        self.quality = quality
        self.replaceSession = replaceSession
    }
}

/// How the server serves a file.
public enum PlayMode: String, Codable, Sendable, Hashable {
    /// The original file, with Range (`/api/stream/{id}`).
    case direct
    /// HLS with the video copied.
    case remux
    /// HLS with the video re-encoded.
    case transcode
}

/// The quality menu state: what was asked, what applies, home or away.
public struct QualityInfo: Codable, Sendable, Hashable {
    public var selected: String
    public var applied: String
    public var remote: Bool

    public init(selected: String, applied: String, remote: Bool) {
        self.selected = selected
        self.applied = applied
        self.remote = remote
    }
}

/// The qualities of a stream an addon serves (`x/app` run → `play.quality`):
/// the names it offers, as it names them, and the one that plays. Another
/// quality plays by running the way again (`WayRunCall.quality`).
public struct StreamQuality: Sendable, Hashable {
    public var options: [String]
    public var current: String

    public init(options: [String], current: String) {
        self.options = options
        self.current = current
    }
}

/// «Усиление диалогов» of the track that plays (`dialogue` of a play answer).
public struct PlayDialogue: Codable, Sendable, Hashable {
    public var on: Bool
    /// ready | preparing (the track plays as it is meanwhile) | off; a value of a newer server is kept.
    public var state: String

    public init(on: Bool, state: String) {
        self.on = on
        self.state = state
    }

    /// Switched on and not heard yet.
    public var isPreparing: Bool { on && state == "preparing" }
}

/// The answer of `POST /api/play/{fileId}`.
public struct PlayResponse: Codable, Sendable, Hashable {
    public var mode: PlayMode
    /// Why the file is not played direct (the server's Russian text); nil when direct.
    public var reason: String?
    /// `/api/stream/{id}` or `/api/hls/{session}/index.m3u8`, relative to the server.
    public var url: String
    public var subtitles: [SubTrack]
    public var audio: [AudioTrack]
    public var audioIndex: Int
    /// For HLS the stream's t = 0 is this position (snapped to a keyframe
    /// for a copied video): absolute = startSec + player time.
    public var startSec: Double
    public var durationMs: Int64?
    public var quality: QualityInfo?
    /// The keyed playlist lists the whole film from the start (a transcode:
    /// VOD with ENDLIST). Its seekable range then says nothing about what the
    /// server has written: the heartbeat's segment count does.
    public var hlsComplete: Bool
    /// The image subtitle the server burnt into this session's picture.
    public var burnedSubtitle: Int?
    /// The recap, intro and credits on the file's timeline (`SkipTracker`);
    /// empty when none are known (or the server predates them).
    public var segments: [PlaySegment]
    /// The qualities an addon's stream offers (not a field of the server's own answer).
    public var streamQuality: StreamQuality?
    /// The «Усиление диалогов» switch; nil: none to show (or an older server).
    public var dialogue: PlayDialogue?

    public init(mode: PlayMode, reason: String? = nil, url: String, subtitles: [SubTrack] = [], audio: [AudioTrack] = [],
                audioIndex: Int = -1, startSec: Double = 0, durationMs: Int64? = nil, quality: QualityInfo? = nil,
                hlsComplete: Bool = false, segments: [PlaySegment] = [], streamQuality: StreamQuality? = nil,
                dialogue: PlayDialogue? = nil) {
        self.dialogue = dialogue
        self.segments = segments
        self.streamQuality = streamQuality
        self.mode = mode
        self.reason = reason
        self.url = url
        self.subtitles = subtitles
        self.audio = audio
        self.audioIndex = audioIndex
        self.startSec = startSec
        self.durationMs = durationMs
        self.quality = quality
        self.hlsComplete = hlsComplete
    }

    /// A library HLS session (`/api/hls`): remux or transcode.
    public var isHLS: Bool { mode == .remux || mode == .transcode }

    enum CodingKeys: String, CodingKey {
        case mode, reason, url, subtitles, audio, audioIndex, startSec, durationMs, quality, hlsComplete, burnedSubtitle, segments, dialogue
    }

    /// The HLS session id in `/api/hls/{session}/index.m3u8`.
    public var hlsSessionId: String? {
        guard isHLS else { return nil }
        let parts = url.split(separator: "/")
        guard parts.count >= 3, parts[0] == "api", parts[1] == "hls" else { return nil }
        return String(parts[2])
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mode = try c.decode(PlayMode.self, forKey: .mode)
        reason = try c.text(.reason)
        url = try c.decode(String.self, forKey: .url)
        audio = try c.list(.audio)
        audioIndex = try c.decodeIfPresent(Int.self, forKey: .audioIndex) ?? -1
        startSec = try c.decodeIfPresent(Double.self, forKey: .startSec) ?? 0
        durationMs = try c.decodeIfPresent(Int64.self, forKey: .durationMs)
        hlsComplete = try c.decodeIfPresent(Bool.self, forKey: .hlsComplete) ?? false
        burnedSubtitle = try c.decodeIfPresent(Int.self, forKey: .burnedSubtitle)
        subtitles = try c.list(.subtitles)
        quality = try c.decodeIfPresent(QualityInfo.self, forKey: .quality)
        segments = try c.list(.segments)
        // a switch this app cannot read is no switch, never a failed play
        dialogue = try? c.decodeIfPresent(PlayDialogue.self, forKey: .dialogue)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(mode, forKey: .mode)
        try c.encodeIfPresent(reason, forKey: .reason)
        try c.encode(url, forKey: .url)
        try c.encode(audio, forKey: .audio)
        try c.encode(audioIndex, forKey: .audioIndex)
        try c.encode(startSec, forKey: .startSec)
        try c.encodeIfPresent(durationMs, forKey: .durationMs)
        try c.encode(hlsComplete, forKey: .hlsComplete)
        try c.encodeIfPresent(burnedSubtitle, forKey: .burnedSubtitle)
        try c.encode(subtitles, forKey: .subtitles)
        try c.encodeIfPresent(quality, forKey: .quality)
        try c.encode(segments, forKey: .segments)
        try c.encodeIfPresent(dialogue, forKey: .dialogue)
    }
}

/// `PUT /api/hls/{session}` (the heartbeat).
public struct HLSStatus: Codable, Sendable, Hashable {
    /// Segments written so far.
    public var segments: Int
    /// ffmpeg has not finished.
    public var running: Bool
    /// ffmpeg waits because it is far ahead of the player.
    public var paused: Bool

    public init(segments: Int, running: Bool, paused: Bool) {
        self.segments = segments
        self.running = running
        self.paused = paused
    }
}

/// `GET /api/progress/{itemId}`. No row → zeros and `updatedAt` nil; marked
/// unwatched → zeros and `updatedAt` = the mark (a tombstone).
public struct ServerProgress: Codable, Sendable, Hashable {
    public var positionMs: Int64
    public var durationMs: Int64
    public var finished: Bool
    /// Books and comics; nil when the server sent "".
    public var locator: String?
    public var fraction: Double
    /// Server time of the last accepted write.
    public var updatedAt: Date?
    /// A Family member's own mark to go back to (`POST /api/progress/{id}/own`); nil for anyone else.
    public var own: OwnMark?
    /// The Family whose watching the place comes from (nil: the profile's own, or a name not known).
    public var viaFamily: FamilyRef?

    public init(positionMs: Int64 = 0, durationMs: Int64 = 0, finished: Bool = false, locator: String? = nil,
                fraction: Double = 0, updatedAt: Date? = nil, own: OwnMark? = nil, viaFamily: FamilyRef? = nil) {
        self.positionMs = positionMs
        self.durationMs = durationMs
        self.finished = finished
        self.locator = locator
        self.fraction = fraction
        self.updatedAt = updatedAt
        self.own = own
        self.viaFamily = viaFamily
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        positionMs = try c.decodeIfPresent(Int64.self, forKey: .positionMs) ?? 0
        durationMs = try c.decodeIfPresent(Int64.self, forKey: .durationMs) ?? 0
        finished = try c.decodeIfPresent(Bool.self, forKey: .finished) ?? false
        locator = try c.text(.locator)
        fraction = try c.decodeIfPresent(Double.self, forKey: .fraction) ?? 0
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt)
        // a place a Family wrote: a mark this app cannot read is no mark
        own = try? c.decodeIfPresent(OwnMark.self, forKey: .own)
        viaFamily = try? c.decodeIfPresent(FamilyRef.self, forKey: .viaFamily)
    }
}

/// `PUT /api/progress/{itemId}`: a timeline position (video, audiobook) or
/// a reading locator (book, comic), always with the source time of the
/// write in server time, so the server's only-newer-wins rule can order it.
public enum ProgressBody: Encodable, Sendable, Hashable {
    /// `played` (server time): what the player measured as played; nil
    /// leaves the field out.
    case position(positionMs: Int64, durationMs: Int64, updatedAt: Date, played: [PlayedSpan]? = nil)
    case locator(String, fraction: Double, updatedAt: Date)

    private enum CodingKeys: String, CodingKey { case positionMs, durationMs, locator, fraction, updatedAt, played }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .position(pos, dur, at, played):
            try c.encode(pos, forKey: .positionMs)
            try c.encode(dur, forKey: .durationMs)
            try c.encode(at, forKey: .updatedAt)
            try c.encodeIfPresent(played, forKey: .played)
        case let .locator(locator, fraction, at):
            try c.encode(locator, forKey: .locator)
            try c.encode(fraction, forKey: .fraction)
            try c.encode(at, forKey: .updatedAt)
        }
    }
}

/// `POST /api/auth/media-key`: a 12-hour key for AVPlayer and AirPlay URLs.
public struct MediaKey: Codable, Sendable, Hashable {
    public var key: String
    /// Server time.
    public var expiresAt: Date
}

/// `GET /api/me/screen-time`: a kid profile's «Экранное время» today (the
/// server counts and enforces it; the player only warns and stops gently).
public struct ScreenTimeStatus: Codable, Sendable, Equatable {
    public struct Category: Codable, Sendable, Equatable {
        public var allowed: Bool
        /// How long playback may go on now (nil: nothing ends it today).
        public var remainingSec: Int64?
        /// "limit" | "hours" when not allowed.
        public var reason: String?
        /// What the kid reads, in the interface language.
        public var message: String?
    }

    /// Some rule applies to the profile.
    public var limited: Bool
    public var video: Category
}
