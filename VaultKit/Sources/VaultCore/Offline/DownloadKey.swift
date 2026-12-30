import Foundation

/// What a download is: an item of one kind. Its text form `"<kind>:<id>"`
/// is the `LocalMedia.localCover(key:)` key and the JSON form.
public struct DownloadKey: Hashable, Sendable, CustomStringConvertible, Codable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        /// `track`: a single song, saved apart from any album (`track:<id>`).
        case movie, episode, album, track, book, audiobook, comic
    }

    public var kind: Kind
    public var id: Int64

    public init(kind: Kind, id: Int64) {
        self.kind = kind
        self.id = id
    }

    /// Parses `"album:12"`; nil for anything else.
    public init?(_ text: String) {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, let kind = Kind(rawValue: String(parts[0])), let id = Int64(parts[1]) else { return nil }
        self.init(kind: kind, id: id)
    }

    public var description: String { "\(kind.rawValue):\(id)" }

    /// The entry's directory under the account's offline directory.
    var directoryName: String { "\(kind.rawValue)-\(id)" }

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        let text = try c.decode(String.self)
        guard let key = DownloadKey(text) else {
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "not a download key: \(text)")
        }
        self = key
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(description)
    }
}

/// «На это устройство»: what to save, with what the list shows meanwhile.
public struct DownloadRequest: Codable, Hashable, Sendable {
    public var key: DownloadKey
    public var title: String
    public var subtitle: String
    /// The image reference (as in a Card).
    public var poster: String?
    /// Video only: auto | original | 1080 | 720 | 480.
    public var quality: String?
    /// An episode: its series and season («На этом устройстве» groups by them).
    public var group: EpisodeGroup?
    /// Video: the voice-overs picked by hand for this save («Спрашивать
    /// каждый раз»), matched in each file by language and name; nil: the
    /// title's own choice, else the setting's rule.
    public var audio: [AudioPick]?

    public init(key: DownloadKey, title: String, subtitle: String, poster: String? = nil, quality: String? = nil,
                group: EpisodeGroup? = nil, audio: [AudioPick]? = nil) {
        self.key = key
        self.title = title
        self.subtitle = subtitle
        self.poster = poster
        self.quality = quality
        self.group = group
        self.audio = audio
    }

    /// An episode of a series' season (a season save, a smart download).
    public static func episode(_ ep: Episode, seriesId: Int64, seriesTitle: String, quality: String,
                               audio: [AudioPick]? = nil) -> DownloadRequest {
        DownloadRequest(key: DownloadKey(kind: .episode, id: ep.id), title: ep.card.title, subtitle: ep.card.subtitle,
                        poster: ep.card.poster.isEmpty ? nil : ep.card.poster, quality: quality,
                        group: EpisodeGroup(seriesId: seriesId, seriesTitle: seriesTitle, season: ep.seasonNo, episode: ep.episodeNo),
                        audio: audio)
    }
}

/// The series and season an episode download belongs to.
public struct EpisodeGroup: Codable, Hashable, Sendable {
    public var seriesId: Int64
    public var seriesTitle: String
    /// The season number (0: specials).
    public var season: Int
    public var episode: Int

    public init(seriesId: Int64, seriesTitle: String, season: Int, episode: Int) {
        self.seriesId = seriesId
        self.seriesTitle = seriesTitle
        self.season = season
        self.episode = episode
    }
}
