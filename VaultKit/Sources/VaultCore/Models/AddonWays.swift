import Foundation

// The apps' protocol for what the server's addons offer (`x/app`). The app
// never knows an addon by name: it asks the server which addons the profile
// has (`GET /api/addons/web`), asks each one what it offers for apps, and
// shows what comes back, in the words that come back. An id is an opaque
// string that is passed back as it came.

/// A list whose broken elements are dropped one by one, so one entry in a
/// format this app does not know never hides the others.
struct Lossy<T: Decodable>: Decodable {
    var values: [T]

    init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        var out: [T] = []
        while !c.isAtEnd {
            if let v = try? c.decode(T.self) { out.append(v) } else { _ = try? c.decode(Skip.self) }
        }
        values = out
    }

    private struct Skip: Decodable {}
}

/// One thing an addon lets a profile do with a title.
public struct AddonWay: Decodable, Sendable, Hashable, Identifiable {
    /// «watch»: a way to watch (beside «Смотреть»); «keep»: an action that
    /// puts something on the server (a round button with a progress ring).
    public enum Role: String, Sendable, Hashable {
        case watch, keep
    }

    /// Where a way applies: any title, only one that is not in the library
    /// (`outside`), or only one that is (`inside`).
    public enum Scope: String, Sendable, Hashable {
        case any, outside, inside
    }

    /// The icon the server names; the app draws its own. Anything else is `play`.
    public enum Icon: String, Sendable, Hashable {
        case play, download, globe, list
    }

    /// Opaque: the app only passes it back.
    public var id: String
    /// The button's words, already in the profile's language.
    public var label: String
    public var icon: Icon
    public var role: Role
    /// `movie`, `series`.
    public var kinds: [String]
    public var scope: Scope
    /// May be called for one episode (`season` and `episode` set).
    public var episodes: Bool
    /// A few words under the label where ways are listed to choose from («запускается сразу»), in
    /// the profile's language; nil when the addon gives none.
    public var hint: String?

    public init(id: String, label: String, icon: Icon = .play, role: Role = .watch, kinds: [String] = ["movie", "series"],
                scope: Scope = .any, episodes: Bool = false, hint: String? = nil) {
        self.id = id
        self.label = label
        self.icon = icon
        self.role = role
        self.kinds = kinds
        self.scope = scope
        self.episodes = episodes
        self.hint = hint
    }

    private enum CodingKeys: String, CodingKey { case id, label, icon, role, kinds, scope, episodes, hint }

    /// A way without an id or words, or with a role or scope this app does
    /// not know, does not decode (the list drops it).
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let id = try c.decode(String.self, forKey: .id)
        let label = try c.decode(String.self, forKey: .label).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty, !label.isEmpty,
              let role = Role(rawValue: try c.decode(String.self, forKey: .role)) else {
            throw DecodingError.dataCorruptedError(forKey: .id, in: c, debugDescription: "not a way this app knows")
        }
        // a scope that is not named is any; one that is named and unknown is not shown
        let scopeName = try c.decodeIfPresent(String.self, forKey: .scope) ?? Scope.any.rawValue
        guard let scope = Scope(rawValue: scopeName) else {
            throw DecodingError.dataCorruptedError(forKey: .scope, in: c, debugDescription: "unknown scope")
        }
        self.id = id
        self.label = label
        self.role = role
        self.scope = scope
        icon = (try? c.decodeIfPresent(String.self, forKey: .icon)).flatMap { Icon(rawValue: $0) } ?? .play
        kinds = (try? c.decodeIfPresent([String].self, forKey: .kinds)) ?? []
        episodes = (try? c.decodeIfPresent(Bool.self, forKey: .episodes)) ?? false
        hint = try? c.text(.hint)
    }

    /// Whether the way is offered for a title of `kind`, in the library or
    /// not, and for one episode of it or the whole title.
    public func applies(kind: String, inLibrary: Bool, episode: Bool) -> Bool {
        guard kinds.contains(kind) else { return false }
        switch scope {
        case .any: break
        case .outside: if inLibrary { return false }
        case .inside: if !inLibrary { return false }
        }
        return !episode || episodes
    }
}

/// `GET x/app`: what an addon offers apps.
public struct AppInfo: Decodable, Sendable, Hashable {
    /// The protocol version this app speaks.
    public static let version = 1

    public struct Search: Decodable, Sendable, Hashable {
        /// The heading of the addon's results in search.
        public var label: String

        public init(label: String) { self.label = label }
    }

    public var v: Int
    /// In the order they are shown.
    public var ways: [AddonWay]
    /// nil: the addon does not search.
    public var search: Search?

    public init(v: Int = AppInfo.version, ways: [AddonWay] = [], search: Search? = nil) {
        self.v = v
        self.ways = ways
        self.search = search
    }

    private enum CodingKeys: String, CodingKey { case v, ways, search }

    /// Another version of the protocol is an addon this app does not talk to.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        v = try c.decodeIfPresent(Int.self, forKey: .v) ?? Self.version
        guard v == Self.version else {
            throw DecodingError.dataCorruptedError(forKey: .v, in: c, debugDescription: "protocol version \(v)")
        }
        ways = (try? c.decodeIfPresent(Lossy<AddonWay>.self, forKey: .ways))?.values ?? []
        let search = try? c.decodeIfPresent(Search.self, forKey: .search)
        self.search = search.flatMap { $0.label.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
    }
}

/// An addon of the profile that speaks the apps' protocol.
public struct AddonApp: Sendable, Hashable, Identifiable {
    /// The addon's id as `GET /api/addons/web` listed it.
    public var id: String
    public var info: AppInfo

    public init(id: String, info: AppInfo) {
        self.id = id
        self.info = info
    }
}

/// A title the apps' protocol talks about: a movie or a series by its TMDB
/// id, or one episode of a series.
public struct WayTarget: Sendable, Hashable, Codable {
    public var kind: String
    public var tmdbId: Int64
    public var season: Int?
    public var episode: Int?

    public init(kind: String, tmdbId: Int64, season: Int? = nil, episode: Int? = nil) {
        self.kind = kind
        self.tmdbId = tmdbId
        self.season = season
        self.episode = episode
    }

    /// One episode asked for.
    public var isEpisode: Bool { season != nil && episode != nil }
}

/// `GET x/app/search`: a title an addon found.
public struct WayTitle: Decodable, Sendable, Hashable, Identifiable {
    public var kind: String
    public var tmdbId: Int64
    public var title: String
    public var year: Int?
    /// An absolute URL or a path on the server.
    public var poster: String?
    public var overview: String?
    public var inLibrary: Bool
    public var libraryItemId: Int64?

    public var id: String { "\(kind):\(tmdbId)" }

    public init(kind: String, tmdbId: Int64, title: String, year: Int? = nil, poster: String? = nil, overview: String? = nil,
                inLibrary: Bool = false, libraryItemId: Int64? = nil) {
        self.kind = kind
        self.tmdbId = tmdbId
        self.title = title
        self.year = year
        self.poster = poster
        self.overview = overview
        self.inLibrary = inLibrary
        self.libraryItemId = libraryItemId
    }

    private enum CodingKeys: String, CodingKey { case kind, tmdbId, title, year, poster, overview, inLibrary, libraryItemId }

    /// A movie or a series with an id and a name; anything else is dropped by the list.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(String.self, forKey: .kind)
        tmdbId = try c.decode(Int64.self, forKey: .tmdbId)
        title = try c.decode(String.self, forKey: .title).trimmingCharacters(in: .whitespacesAndNewlines)
        guard ["movie", "series"].contains(kind), tmdbId > 0, !title.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .kind, in: c, debugDescription: "not a title")
        }
        year = (try? c.decodeIfPresent(Int.self, forKey: .year)).flatMap { $0 > 0 ? $0 : nil }
        poster = try? c.text(.poster)
        overview = try? c.text(.overview)
        let id = try? c.decodeIfPresent(Int64.self, forKey: .libraryItemId)
        libraryItemId = id.flatMap { $0 > 0 ? $0 : nil }
        inLibrary = ((try? c.decodeIfPresent(Bool.self, forKey: .inLibrary)) ?? false) && libraryItemId != nil
    }
}

/// The answer of `GET x/app/search`: titles and cards (an addon may send
/// either, both or none).
public struct WaySearchResult: Decodable, Sendable, Hashable {
    public var titles: [WayTitle]
    /// One per `ref`: of two with the same one the first is kept.
    public var cards: [SearchCard]

    public init(titles: [WayTitle] = [], cards: [SearchCard] = []) {
        self.titles = titles
        self.cards = cards
    }

    private enum CodingKeys: String, CodingKey { case titles, cards }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        titles = (try? c.decodeIfPresent(Lossy<WayTitle>.self, forKey: .titles))?.values ?? []
        let all = (try? c.decodeIfPresent(Lossy<SearchCard>.self, forKey: .cards))?.values ?? []
        var refs = Set<String>()
        cards = all.filter { refs.insert($0.ref).inserted }
    }
}

// MARK: the step-by-step choice

/// One row of a step.
public struct WayRow: Decodable, Sendable, Hashable, Identifiable {
    /// Opaque: sent back with the next step or the run.
    public var ref: String
    public var label: String
    public var detail: String?
    public var badges: [String]
    /// The user's last choice.
    public var current: Bool
    /// true: choosing it runs the way; false: it opens the next step.
    public var final: Bool

    public var id: String { ref }

    public init(ref: String, label: String, detail: String? = nil, badges: [String] = [], current: Bool = false, final: Bool = true) {
        self.ref = ref
        self.label = label
        self.detail = detail
        self.badges = badges
        self.current = current
        self.final = final
    }

    private enum CodingKeys: String, CodingKey { case ref, label, detail, badges, current, final }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ref = try c.decode(String.self, forKey: .ref)
        label = try c.decode(String.self, forKey: .label)
        detail = try? c.text(.detail)
        badges = ((try? c.decodeIfPresent([String].self, forKey: .badges)) ?? []).filter { !$0.isEmpty }
        current = (try? c.decodeIfPresent(Bool.self, forKey: .current)) ?? false
        final = (try? c.decodeIfPresent(Bool.self, forKey: .final)) ?? true
    }
}

/// `POST x/app/step`: a list to choose from.
public struct WayStep: Decodable, Sendable, Hashable {
    /// The sheet's title.
    public var title: String?
    public var rows: [WayRow]
    /// The words over the list.
    public var note: String?
    /// The words when there are no rows.
    public var empty: String?

    public init(title: String? = nil, rows: [WayRow] = [], note: String? = nil, empty: String? = nil) {
        self.title = title
        self.rows = rows
        self.note = note
        self.empty = empty
    }

    private enum CodingKeys: String, CodingKey { case title, rows, note, empty }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = try? c.text(.title)
        rows = (try? c.decodeIfPresent(Lossy<WayRow>.self, forKey: .rows))?.values ?? []
        note = try? c.text(.note)
        empty = try? c.text(.empty)
    }
}

// MARK: running a way

/// `POST x/app/step` and `POST x/app/run`: what is asked for. `ref` comes
/// from the row chosen in the step before.
public struct WayCall: Sendable, Hashable, Encodable {
    public var way: String
    public var target: WayTarget
    public var ref: String?

    public init(way: String, target: WayTarget, ref: String? = nil) {
        self.way = way
        self.target = target
        self.ref = ref
    }

    /// Every key of a call's body: a step uses the first six, a run all.
    enum Keys: String, CodingKey { case way, kind, tmdbId, season, episode, ref, startSec, maxHeight, quick, refresh, quality }

    func encode(into c: inout KeyedEncodingContainer<Keys>) throws {
        try c.encode(way, forKey: .way)
        try c.encode(target.kind, forKey: .kind)
        try c.encode(target.tmdbId, forKey: .tmdbId)
        try c.encodeIfPresent(target.season, forKey: .season)
        try c.encodeIfPresent(target.episode, forKey: .episode)
        try c.encodeIfPresent(ref, forKey: .ref)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try encode(into: &c)
    }
}

/// `POST x/app/run`.
public struct WayRunCall: Sendable, Hashable, Encodable {
    public var call: WayCall
    public var startSec: Double?
    public var maxHeight: Int?
    /// «Сразу»: the addon takes the remembered or best choice, or answers `pick`.
    public var quick: Bool
    /// The link of the stream went stale: make a new one.
    public var refresh: Bool
    /// One of the qualities a `play` answer offered (`WayPlay.quality`): plays the `ref` in it.
    public var quality: String?

    public init(call: WayCall, startSec: Double? = nil, maxHeight: Int? = nil, quick: Bool = false, refresh: Bool = false,
                quality: String? = nil) {
        self.call = call
        self.startSec = startSec
        self.maxHeight = maxHeight
        self.quick = quick
        self.refresh = refresh
        self.quality = quality
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: WayCall.Keys.self)
        try call.encode(into: &c)
        try c.encodeIfPresent(startSec, forKey: .startSec)
        try c.encodeIfPresent(maxHeight, forKey: .maxHeight)
        if quick { try c.encode(true, forKey: .quick) }
        if refresh { try c.encode(true, forKey: .refresh) }
        try c.encodeIfPresent(quality, forKey: .quality)
    }
}

/// The answer of `POST x/app/run`: exactly one of these.
public enum WayRunResult: Decodable, Sendable, Hashable {
    /// Play it through the core's input player (`/api/play/input/{id}`).
    case input(String)
    /// Play it straight from this answer.
    case play(WayPlay)
    /// Done: show the words, ask `state` again.
    case done(String)
    /// The addon needs the user to choose: open the step sheet.
    case pick

    private enum CodingKeys: String, CodingKey { case input, play, done, pick }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let id = try? c.decodeIfPresent(String.self, forKey: .input), !id.isEmpty {
            self = .input(id)
        } else if c.contains(.play), (try? c.decodeNil(forKey: .play)) == false {
            self = .play(try c.decode(WayPlay.self, forKey: .play))
        } else if let text = try? c.decodeIfPresent(String.self, forKey: .done) {
            self = .done(text)
        } else if (try? c.decodeIfPresent(Bool.self, forKey: .pick)) == true {
            self = .pick
        } else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "no input, play, done or pick"))
        }
    }
}

/// The `play` answer of a run: a stream the addon serves itself, in the
/// shape of `/api/play` (`PlayResponse`) with the addon's session and how
/// often to report progress.
public struct WayPlay: Decodable, Sendable, Hashable {
    public struct Report: Decodable, Sendable, Hashable {
        public var path: String
        /// Seconds between two reports while playing.
        public var every: Double

        public init(path: String, every: Double) {
            self.path = path
            self.every = every
        }
    }

    /// `hls` or `mp4`: both play natively, seeking within the stream.
    public var kind: String
    /// A path on the server (or an absolute URL): the app adds `mk`.
    public var url: String
    /// Where to start, seconds.
    public var startSec: Double
    public var durationMs: Int64
    public var audio: [AudioTrack]
    public var audioIndex: Int
    public var subtitles: [SubTrack]
    public var session: String?
    public var progress: Report?
    /// The qualities the addon offers for this stream, and the one that plays.
    public var quality: StreamQuality?
    /// The ref that plays this very stream again (a stale link, another `quality`);
    /// nil: the addon does not offer it, and the stream cannot be re-run in another quality.
    public var ref: String?

    public init(kind: String = "mp4", url: String, startSec: Double = 0, durationMs: Int64 = 0, audio: [AudioTrack] = [],
                audioIndex: Int = -1, subtitles: [SubTrack] = [], session: String? = nil, progress: Report? = nil,
                quality: StreamQuality? = nil, ref: String? = nil) {
        self.kind = kind
        self.url = url
        self.startSec = startSec
        self.durationMs = durationMs
        self.audio = audio
        self.audioIndex = audioIndex
        self.subtitles = subtitles
        self.session = session
        self.progress = progress
        self.quality = quality
        self.ref = ref
    }

    private enum CodingKeys: String, CodingKey { case kind, url, startSec, durationMs, audio, audioIndex, subtitles, session, progress, quality, ref }

    /// `quality` as the answer words it.
    private struct Quality: Decodable {
        var options: [String]
        var current: String
    }

    /// A subtitle as the addon lists it (`label` is the words, `external` is
    /// always meant: it is a file of its own).
    private struct Sub: Decodable {
        var index: Int
        var lang: String
        var label: String
        var url: String?
        var codec: String

        private enum CodingKeys: String, CodingKey { case index, lang, label, title, url, codec }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            index = try c.decode(Int.self, forKey: .index)
            lang = (try? c.decodeIfPresent(String.self, forKey: .lang)) ?? ""
            let label = (try? c.decodeIfPresent(String.self, forKey: .label)) ?? ""
            let title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
            self.label = label.isEmpty ? title : label
            url = try? c.text(.url)
            codec = (try? c.decodeIfPresent(String.self, forKey: .codec)) ?? "webvtt"
        }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        url = try c.decode(String.self, forKey: .url)
        kind = ((try? c.decodeIfPresent(String.self, forKey: .kind)) ?? "mp4").lowercased()
        startSec = max(0, (try? c.decodeIfPresent(Double.self, forKey: .startSec)) ?? 0)
        durationMs = max(0, (try? c.decodeIfPresent(Int64.self, forKey: .durationMs)) ?? 0)
        audio = (try? c.decodeIfPresent(Lossy<AudioTrack>.self, forKey: .audio))?.values ?? []
        audioIndex = (try? c.decodeIfPresent(Int.self, forKey: .audioIndex)) ?? -1
        let subs = (try? c.decodeIfPresent(Lossy<Sub>.self, forKey: .subtitles))?.values ?? []
        subtitles = subs.map { SubTrack(index: $0.index, codec: $0.codec, lang: $0.lang, title: $0.label, external: true, url: $0.url) }
        session = try? c.text(.session)
        progress = try? c.decodeIfPresent(Report.self, forKey: .progress)
        let q = try? c.decodeIfPresent(Quality.self, forKey: .quality)
        quality = q.map { StreamQuality(options: $0.options.filter { !$0.isEmpty }, current: $0.current) }
        ref = try? c.text(.ref)
    }

    /// The stream as the player's own answer: it seeks within the stream
    /// itself (`direct`), starting at the beginning. Its qualities are a choice
    /// only when there are two or more and the addon gave the ref to play one
    /// of them with (an addon that did not could not play another).
    public func playResponse() -> PlayResponse {
        let choice = ref != nil ? quality.flatMap { $0.options.count >= 2 ? $0 : nil } : nil
        return PlayResponse(mode: .direct, url: url, subtitles: subtitles, audio: audio, audioIndex: audioIndex, startSec: 0,
                            durationMs: durationMs > 0 ? durationMs : nil, streamQuality: choice)
    }
}

// MARK: progress and state

/// `PUT x/app/progress`.
public struct WayProgress: Sendable, Hashable, Encodable {
    public var session: String?
    public var way: String
    public var target: WayTarget
    public var positionMs: Int64
    public var durationMs: Int64
    public var finished: Bool
    /// The viewer picked this voice.
    public var byHand: Bool
    /// The voices there were to choose from; empty when not known.
    public var voices: [String]

    public init(session: String?, way: String, target: WayTarget, positionMs: Int64, durationMs: Int64, finished: Bool = false,
                byHand: Bool = false, voices: [String] = []) {
        self.session = session
        self.way = way
        self.target = target
        self.positionMs = positionMs
        self.durationMs = durationMs
        self.finished = finished
        self.byHand = byHand
        self.voices = voices
    }

    private enum CodingKeys: String, CodingKey {
        case session, way, kind, tmdbId, season, episode, positionMs, durationMs, finished, byHand, voices
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(session, forKey: .session)
        try c.encode(way, forKey: .way)
        try c.encode(target.kind, forKey: .kind)
        try c.encode(target.tmdbId, forKey: .tmdbId)
        try c.encodeIfPresent(target.season, forKey: .season)
        try c.encodeIfPresent(target.episode, forKey: .episode)
        try c.encode(positionMs, forKey: .positionMs)
        try c.encode(durationMs, forKey: .durationMs)
        if finished { try c.encode(true, forKey: .finished) }
        if byHand { try c.encode(true, forKey: .byHand) }
        if !voices.isEmpty { try c.encode(voices, forKey: .voices) }
    }
}

/// Where one way stands for a title (`GET x/app/state`): a transfer under way.
public struct WayState: Decodable, Sendable, Hashable {
    public var active: Bool
    /// 0…1 when the addon knows.
    public var fraction: Double?
    /// «Скачано 40%»: the addon's words.
    public var text: String?
    /// May be cancelled (`POST x/app/cancel`).
    public var cancel: Bool
    /// The library's item the transfer ended in (a search card opens it).
    public var libraryItemId: Int64?

    public static let idle = WayState(active: false)

    public init(active: Bool, fraction: Double? = nil, text: String? = nil, cancel: Bool = false, libraryItemId: Int64? = nil) {
        self.active = active
        self.fraction = fraction
        self.text = text
        self.cancel = cancel
        self.libraryItemId = libraryItemId
    }

    private enum CodingKeys: String, CodingKey { case active, fraction, text, cancel, libraryItemId }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        active = (try? c.decodeIfPresent(Bool.self, forKey: .active)) ?? false
        fraction = (try? c.decodeIfPresent(Double.self, forKey: .fraction)).flatMap { $0.isFinite ? min(max($0, 0), 1) : nil }
        text = try? c.text(.text)
        cancel = (try? c.decodeIfPresent(Bool.self, forKey: .cancel)) ?? false
        libraryItemId = (try? c.decodeIfPresent(Int64.self, forKey: .libraryItemId)).flatMap { $0 > 0 ? $0 : nil }
    }
}

/// The answer of `GET x/app/state`: a state per way id.
struct WayStateAnswer: Decodable {
    var ways: [String: WayState]

    private enum CodingKeys: String, CodingKey { case ways }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ways = (try? c.decodeIfPresent([String: WayState].self, forKey: .ways)) ?? [:]
    }
}

/// `{"done": "…"}` of `POST x/app/cancel`.
struct WayDone: Decodable {
    var done: String?
}
