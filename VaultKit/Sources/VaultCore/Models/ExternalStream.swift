import Foundation

// «ТВ» external channels (an admin's M3U / Xtream source): the app plays the
// provider's stream itself; the server touches the video only to convert an audio
// the device cannot decode (`remuxAudio`, `audioCodec`), through its relay.

/// One way to play an external channel: the provider's URL with the
/// headers its playlist asked for (`#EXTVLCOPT:http-user-agent` /
/// `http-referrer`), or Antresol's redirect (`/api/channels/live/ext/{id}/{n}`)
/// when the source hides provider addresses.
public struct StreamSource: Decodable, Sendable, Hashable {
    public var url: String
    public var userAgent: String?
    public var referrer: String?
    /// The platforms that cannot play it as given ("web", or an app's
    /// platform tag: `ChannelStream.platformTags`).
    public var unsupported: [String]
    /// The server's relay of this stream (a path on the server): it fetches the stream
    /// with the source's own headers and, when `remuxAudio`, converts its audio to AAC.
    public var relay: String?
    /// The stream's audio is one this device cannot decode (MP2, AC-3, DTS ...), so the
    /// provider's URL plays without a sound; the relay plays it with the audio converted.
    /// Absent on a server that does not say (then the provider's URL is played as before).
    public var remuxAudio: Bool
    /// With `remuxAudio`, the first audio codec the server converts (ffprobe's name: «mp2»,
    /// «ac3», «eac3», «dts» ...). Absent on an older server, or when it named none.
    public var audioCodec: String?

    /// The audio codecs this device plays as they are (ffprobe's names). AC-3 and E-AC-3
    /// are among them, though the server converts them for the platforms that cannot.
    static let decodableAudio: Set<String> = ["aac", "mp3", "ac3", "eac3"]

    public init(url: String, userAgent: String? = nil, referrer: String? = nil, unsupported: [String] = [],
                relay: String? = nil, remuxAudio: Bool = false, audioCodec: String? = nil) {
        self.url = url
        self.userAgent = userAgent
        self.referrer = referrer
        self.unsupported = unsupported
        self.relay = relay
        self.remuxAudio = remuxAudio
        self.audioCodec = audioCodec
    }

    enum CodingKeys: String, CodingKey { case url, userAgent, referrer, unsupported, relay, remuxAudio, audioCodec }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        url = try c.decode(String.self, forKey: .url)
        userAgent = try c.text(.userAgent)
        referrer = try c.text(.referrer)
        unsupported = try c.list(.unsupported)
        relay = try c.text(.relay)
        remuxAudio = try c.decodeIfPresent(Bool.self, forKey: .remuxAudio) ?? false
        audioCodec = try c.text(.audioCodec)
    }

    /// What the player opens for this source: the server's relay when the server says the
    /// audio is one this device cannot decode and gives a relay (a server path, which the
    /// player then opens with the media key; the relay sends the source's headers itself,
    /// so none go from here), else the source as it is. A server that does not say
    /// (`remuxAudio` absent) or has no relay changes nothing, and neither does a codec this
    /// device decodes itself (`decodableAudio`); a flag with no codec named is the server's word.
    public var playing: StreamSource {
        guard remuxAudio, let relay, relay.hasPrefix("/"), !relay.hasPrefix("//"),
              !Self.decodableAudio.contains(audioCodec?.lowercased() ?? "") else { return self }
        return StreamSource(url: relay, unsupported: unsupported, remuxAudio: true)
    }

    /// Antresol's own redirect (a path on the server): it needs the app's
    /// media key (`mk`) like every other media URL. A provider URL never gets it.
    public var isServerPath: Bool { url.hasPrefix("/") }

    /// The HTTP headers AVPlayer sends for it (AVURLAsset options).
    public var headers: [String: String] {
        var h: [String: String] = [:]
        if let userAgent { h["User-Agent"] = userAgent }
        if let referrer { h["Referer"] = referrer }
        return h
    }

    /// Not playable on a platform with these tags.
    public func isUnsupported(on tags: Set<String>) -> Bool {
        unsupported.contains { tags.contains($0.lowercased()) }
    }
}

/// `channel.stream`: the primary source and its fallbacks in order (the
/// same channel in sources further down the admin's list).
public struct ChannelStream: Decodable, Sendable, Hashable {
    public var primary: StreamSource
    public var fallbacks: [StreamSource]

    public init(primary: StreamSource, fallbacks: [StreamSource] = []) {
        self.primary = primary
        self.fallbacks = fallbacks
    }

    enum CodingKeys: String, CodingKey { case fallbacks }

    public init(from decoder: Decoder) throws {
        primary = try StreamSource(from: decoder)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        fallbacks = try c.list(.fallbacks)
    }

    /// Every source in the order the player tries them.
    public var sources: [StreamSource] { [primary] + fallbacks }

    /// The sources this platform can play, in order (the player tries them
    /// one after the other; none: the channel does not play here), each as the
    /// player opens it (`StreamSource.playing`: the relay where the audio needs it).
    public func playable(on tags: Set<String>) -> [StreamSource] {
        sources.filter { !$0.isUnsupported(on: tags) }.map(\.playing)
    }

    /// The tags `unsupported` may name for an Apple app: its platform and «apple».
    public static func platformTags(_ platform: String) -> Set<String> { [platform, "apple"] }
}

/// The voice and the subtitles the viewer picked on an external channel,
/// kept on this device per channel (never sent to the server): by the
/// stream's own names with their language, so a provider that reorders
/// its renditions still lands on the same one. Default (nothing kept): the
/// profile's languages.
public struct ExternalTrackMemory: Sendable {
    private let defaults: UserDefaults
    private let prefix: String

    public init(defaults: UserDefaults = .standard, prefix: String = "tv.external.tracks.") {
        self.defaults = defaults
        self.prefix = prefix
    }

    struct Stored: Codable, Equatable {
        struct Pick: Codable, Equatable { var name: String; var lang: String }
        var audio: Pick?
        var subtitles: Pick?
        /// The viewer turned subtitles off.
        var subtitlesOff: Bool?
    }

    public func choice(for channel: Int64) -> LiveTrackChoice {
        guard let data = defaults.data(forKey: prefix + String(channel)),
              let s = try? JSONDecoder().decode(Stored.self, from: data) else { return LiveTrackChoice() }
        var c = LiveTrackChoice()
        c.audio = s.audio.map { .init(name: $0.name, lang: $0.lang) }
        if s.subtitlesOff == true {
            c.subtitles = .some(nil)
        } else if let p = s.subtitles {
            c.subtitles = .some(.init(name: p.name, lang: p.lang))
        }
        return c
    }

    public func save(_ choice: LiveTrackChoice, for channel: Int64) {
        var s = Stored()
        s.audio = choice.audio.map { .init(name: $0.name, lang: $0.lang) }
        switch choice.subtitles {
        case .none: break
        case .some(.none): s.subtitlesOff = true
        case .some(.some(let p)): s.subtitles = .init(name: p.name, lang: p.lang)
        }
        guard let data = try? JSONEncoder().encode(s) else { return }
        defaults.set(data, forKey: prefix + String(channel))
    }
}

/// The audio and subtitle options of an external stream as the menu lists
/// them: the stream's own names (the master's `EXT-X-MEDIA` NAME where the
/// player can tell it, else what AVFoundation calls the option), each
/// entry's `slot` the option's index (`o<i>`) in its group.
public enum ExternalTracks {
    /// The entries of one group. `options`: (title or display name,
    /// language) in group order; `renditions`: the master's of that kind
    /// (empty when the stream is not an HLS master or could not be read).
    public static func entries(options: [(name: String, lang: String)], renditions: [HLSRendition]) -> [ChannelTrack] {
        var seen: [String: Int] = [:]
        return options.enumerated().map { i, o in
            let base = LiveRenditions.name(ofOption: i, options: options, renditions: renditions) ?? o.name
            let named = base.isEmpty ? (o.lang.isEmpty ? "\(i + 1)" : o.lang) : base
            // two options of one name (a stereo and a 5.1 «English»): «English», «English 2»
            let n = (seen[named] ?? 0) + 1
            seen[named] = n
            let name = n == 1 ? named : "\(named) \(n)"
            return ChannelTrack(slot: "o\(i)", name: name, label: name, lang: o.lang)
        }
    }

    /// The option index an entry of `entries` stands for.
    public static func index(of track: ChannelTrack) -> Int? {
        guard track.slot.hasPrefix("o") else { return nil }
        return Int(track.slot.dropFirst())
    }
}
