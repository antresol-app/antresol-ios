import Foundation

/// `GET /api/device-copies/options`: what a device copy of a file at a
/// quality would carry (core `internal/api/device_copy_options.go`).
public struct CopyOptions: Codable, Sendable, Hashable {
    public struct Video: Codable, Sendable, Hashable {
        /// Copied as it is (else re-encoded at `height`).
        public var copy: Bool
        public var height: Int
        /// Estimated bytes in the copy.
        public var bytes: Int64

        public init(copy: Bool = false, height: Int = 0, bytes: Int64 = 0) {
            self.copy = copy
            self.height = height
            self.bytes = bytes
        }
    }

    public var durationMs: Int64
    public var quality: QualityInfo?
    public var video: Video
    public var audio: [CopyAudioOption]

    public init(durationMs: Int64 = 0, quality: QualityInfo? = nil, video: Video = Video(), audio: [CopyAudioOption]) {
        self.durationMs = durationMs
        self.quality = quality
        self.video = video
        self.audio = audio
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        durationMs = try c.decodeIfPresent(Int64.self, forKey: .durationMs) ?? 0
        quality = try c.decodeIfPresent(QualityInfo.self, forKey: .quality)
        video = try c.decodeIfPresent(Video.self, forKey: .video) ?? Video()
        audio = try c.decodeIfPresent([CopyAudioOption].self, forKey: .audio) ?? []
    }

    /// The copy's estimated size with `tracks` (the video and each track).
    public func bytes(with tracks: [CopyAudioOption]) -> Int64 {
        tracks.reduce(video.bytes) { $0 + $1.bytes }
    }
}

/// An audio track a device copy may carry. `index` (and `src` for a track
/// from a file beside the video, 2000+) names it in the request; `lang` (ISO
/// 639-2) and `title` are what the copy's track is tagged with.
public struct CopyAudioOption: Codable, Sendable, Hashable, Identifiable {
    public var index: Int
    public var src: String?
    public var external: Bool
    /// "cleaned": a voice-over without the original speech under it.
    public var kind: String?
    public var codec: String
    public var channels: Int
    public var lang: String
    public var title: String
    public var studio: String?
    /// Carried as it is (else AAC stereo).
    public var copy: Bool
    /// Estimated bytes in the copy.
    public var bytes: Int64
    /// The track a copy without `audio` carries (the profile's usual one).
    public var preferred: Bool
    /// In the title's original language.
    public var original: Bool

    public var id: String { src.map { "src:" + $0 } ?? "index:\(index)" }

    public init(index: Int, src: String? = nil, external: Bool = false, kind: String? = nil, codec: String = "", channels: Int = 2,
                lang: String = "und", title: String = "", studio: String? = nil, copy: Bool = true, bytes: Int64 = 0,
                preferred: Bool = false, original: Bool = false) {
        self.index = index
        self.src = src
        self.external = external
        self.kind = kind
        self.codec = codec
        self.channels = channels
        self.lang = lang
        self.title = title
        self.studio = studio
        self.copy = copy
        self.bytes = bytes
        self.preferred = preferred
        self.original = original
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        index = try c.decodeIfPresent(Int.self, forKey: .index) ?? 0
        src = try c.decodeIfPresent(String.self, forKey: .src).flatMap { $0.isEmpty ? nil : $0 }
        external = try c.decodeIfPresent(Bool.self, forKey: .external) ?? false
        kind = try c.decodeIfPresent(String.self, forKey: .kind)
        codec = try c.decodeIfPresent(String.self, forKey: .codec) ?? ""
        channels = try c.decodeIfPresent(Int.self, forKey: .channels) ?? 0
        lang = try c.decodeIfPresent(String.self, forKey: .lang) ?? "und"
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        studio = try c.decodeIfPresent(String.self, forKey: .studio)
        copy = try c.decodeIfPresent(Bool.self, forKey: .copy) ?? false
        bytes = try c.decodeIfPresent(Int64.self, forKey: .bytes) ?? 0
        preferred = try c.decodeIfPresent(Bool.self, forKey: .preferred) ?? false
        original = try c.decodeIfPresent(Bool.self, forKey: .original) ?? false
    }

    /// How the request names it: `{"src": …}` for a file beside the video, else `{"index": …}`.
    public var ref: CopyAudioRef { src.map { CopyAudioRef(src: $0) } ?? CopyAudioRef(index: index) }

    /// What a choice remembers of it, to find the same voice-over in another file.
    public var pick: AudioPick { AudioPick(lang: lang, title: title) }

    public var isCleaned: Bool { kind == "cleaned" }
}

/// One track of `POST /api/device-copies`' `audio`: the file's own track by
/// index, or a track from a file beside the video by its `src`.
public struct CopyAudioRef: Codable, Sendable, Hashable {
    public var index: Int?
    public var src: String?

    public init(index: Int) {
        self.index = index
        src = nil
    }

    public init(src: String) {
        index = nil
        self.src = src
    }
}

/// A voice-over as a choice remembers it: its language and its name. Track
/// indexes differ from file to file (each episode of a series is a file of
/// its own); the language and the name are what stays the same.
public struct AudioPick: Codable, Sendable, Hashable {
    public var lang: String
    public var title: String

    public init(lang: String, title: String) {
        self.lang = lang
        self.title = title
    }

    func matches(_ o: CopyAudioOption) -> Bool {
        Self.norm(o.lang) == Self.norm(lang) && Self.norm(o.title) == Self.norm(title)
    }

    private static func norm(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

/// A track a saved copy carries, in its order (the first plays by default):
/// the offline player's audio menu names the copy's tracks by it when the
/// file's own names are missing.
public struct SavedAudioTrack: Codable, Sendable, Hashable {
    public var lang: String
    public var title: String
    public var channels: Int

    public init(lang: String, title: String, channels: Int) {
        self.lang = lang
        self.title = title
        self.channels = channels
    }

    public init(_ o: CopyAudioOption) {
        self.init(lang: o.lang, title: o.title, channels: o.channels)
    }
}

/// The audio tracks of one source file's copy, as the save asked for them
/// (kept so a copy the server dropped is asked for again with the same tracks).
public struct FileAudio: Codable, Sendable, Hashable {
    public var fileId: Int64
    public var audio: [CopyAudioRef]

    public init(fileId: Int64, audio: [CopyAudioRef]) {
        self.fileId = fileId
        self.audio = audio
    }
}

/// Which voice-overs go into a downloaded video (Settings → «Загрузки» →
/// «Озвучки», a device setting): «Обычная + оригинал» (the default), «Все
/// озвучки», or «Спрашивать каждый раз» (a sheet before each download; a
/// download nobody is asked about — the next episodes fetched by themselves —
/// takes the default's tracks).
public enum DownloadAudioMode: String, Codable, Sendable, CaseIterable {
    case usual, all, ask
}

/// The rules of which tracks a copy carries, and where the choices live.
public enum DownloadAudio {
    /// `UserDefaults` key of the mode.
    public static let modeKey = "vault.downloads.audioMode"
    /// `UserDefaults` key of the per-title choices («Для этого сериала»): scope → picks.
    public static let titlesKey = "vault.downloads.audioTitles"

    public static func mode(_ defaults: UserDefaults) -> DownloadAudioMode {
        defaults.string(forKey: modeKey).flatMap(DownloadAudioMode.init(rawValue:)) ?? .usual
    }

    public static func setMode(_ mode: DownloadAudioMode, _ defaults: UserDefaults) {
        defaults.set(mode.rawValue, forKey: modeKey)
    }

    /// The scope a per-title choice is kept under: a series (its episodes share it), else the movie.
    public static func scope(of key: DownloadKey, group: EpisodeGroup?) -> String {
        if let group { return "series-\(group.seriesId)" }
        return "\(key.kind.rawValue)-\(key.id)"
    }

    public static func seriesScope(_ seriesId: Int64) -> String { "series-\(seriesId)" }

    /// The title's own choice; nil: none («Как в настройках»).
    public static func titleChoice(_ scope: String, _ defaults: UserDefaults) -> [AudioPick]? {
        guard let data = defaults.data(forKey: titlesKey),
              let all = try? JSONDecoder().decode([String: [AudioPick]].self, from: data) else { return nil }
        return all[scope]
    }

    /// Sets (nil: clears) the title's own choice.
    public static func setTitleChoice(_ picks: [AudioPick]?, for scope: String, _ defaults: UserDefaults) {
        var all = (defaults.data(forKey: titlesKey)).flatMap { try? JSONDecoder().decode([String: [AudioPick]].self, from: $0) } ?? [:]
        all[scope] = picks
        defaults.set(try? JSONEncoder().encode(all), forKey: titlesKey)
    }

    /// The tracks of the mode, in the order the copy carries them (the first
    /// plays by default): «Обычная + оригинал» is the profile's usual track
    /// (`preferred`) and the ones in the original language, the usual one
    /// first (nothing original: the usual one alone); «Все озвучки» every
    /// track, the usual one first. Asking falls back to the usual pair.
    public static func tracks(for mode: DownloadAudioMode, in options: [CopyAudioOption]) -> [CopyAudioOption] {
        let usual = options.filter(\.preferred)
        switch mode {
        case .all:
            return usual + options.filter { !$0.preferred }
        case .usual, .ask:
            let original = options.filter { $0.original && !$0.preferred }
            if usual.isEmpty {
                // no usual track named: the original ones, else the first (what the server would carry)
                return original.isEmpty ? Array(options.prefix(1)) : original
            }
            return usual + original
        }
    }

    /// The tracks of a choice made by hand: the file's tracks that match it
    /// (language and name), the usual one first, then in the file's order.
    /// None of them in this file (another episode's voices): the mode's.
    public static func tracks(for picks: [AudioPick]?, mode: DownloadAudioMode, in options: [CopyAudioOption]) -> [CopyAudioOption] {
        if let picks, !picks.isEmpty {
            let matched = options.filter { o in picks.contains { $0.matches(o) } }
            if !matched.isEmpty { return matched.filter(\.preferred) + matched.filter { !$0.preferred } }
        }
        return tracks(for: mode, in: options)
    }

    /// The order of a checklist's ticks: the usual track first, then the file's order.
    public static func ordered(_ selected: Set<String>, in options: [CopyAudioOption]) -> [CopyAudioOption] {
        let picked = options.filter { selected.contains($0.id) }
        return picked.filter(\.preferred) + picked.filter { !$0.preferred }
    }
}
