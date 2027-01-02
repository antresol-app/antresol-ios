import Foundation

/// A profile's audio and subtitle defaults («Звук и субтитры», set in the
/// web): `GET /api/me/playback-prefs`, also inside `TrackPrefs`.
public struct PlaybackPrefs: Codable, Sendable, Hashable {
    /// Lang codes, best first ("ru", "en").
    public var audioLangs: [String]
    /// off (forced subtitles only) | foreign (the audio is in none of
    /// `audioLangs`) | always.
    public var subMode: String
    /// Empty: the audio languages.
    public var subLangs: [String]
    /// The web player's look (the app follows the system's caption style).
    public var subSize: String
    public var subBackground: String
    /// The profile saved its own (false: the household's «Языки»).
    public var custom: Bool
    /// «Выбирать очищенную озвучку»: the cleaned version of the chosen
    /// voice-over plays when there is one (an older server: false).
    public var preferCleaned: Bool
    /// «Пропускать сам»: the profile's, on every device. nil: the server keeps
    /// none (an older server) or was not asked (no connection).
    public var autoSkip: AutoSkip?

    public init(audioLangs: [String] = [], subMode: String = "off", subLangs: [String] = [], subSize: String = "m",
                subBackground: String = "translucent", custom: Bool = false, preferCleaned: Bool = false,
                autoSkip: AutoSkip? = nil) {
        self.audioLangs = audioLangs
        self.subMode = subMode
        self.subLangs = subLangs
        self.subSize = subSize
        self.subBackground = subBackground
        self.custom = custom
        self.preferCleaned = preferCleaned
        self.autoSkip = autoSkip
    }

    enum CodingKeys: String, CodingKey { case audioLangs, subMode, subLangs, subSize, subBackground, custom, preferCleaned, autoSkip }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        audioLangs = try c.decode([String].self, forKey: .audioLangs)
        subMode = try c.decode(String.self, forKey: .subMode)
        subLangs = try c.decodeIfPresent([String].self, forKey: .subLangs) ?? []
        subSize = try c.decodeIfPresent(String.self, forKey: .subSize) ?? "m"
        subBackground = try c.decodeIfPresent(String.self, forKey: .subBackground) ?? "translucent"
        custom = try c.decodeIfPresent(Bool.self, forKey: .custom) ?? false
        preferCleaned = try c.decodeIfPresent(Bool.self, forKey: .preferCleaned) ?? false
        autoSkip = try c.decodeIfPresent(AutoSkip.self, forKey: .autoSkip)
    }

    /// Nothing known (an older server, no connection): this device's choices and the file's defaults.
    public static let none = PlaybackPrefs()
}

/// A track as it is remembered: the file's language tag and the track's title (a dub's studio).
public struct TrackChoice: Codable, Sendable, Hashable {
    public var lang: String
    public var title: String
    /// "cleaned": the voice was its cleaned version (audio only; nil: the track itself).
    public var kind: String?

    public init(lang: String, title: String, kind: String? = nil) {
        self.lang = lang
        self.title = title
        self.kind = kind
    }

    public init(_ t: AudioTrack) { self.init(lang: t.lang, title: t.title, kind: t.isCleaned ? AudioTrack.Kind.cleaned.rawValue : nil) }
    public init(_ s: SubTrack) { self.init(lang: s.lang, title: s.title) }
}

/// What the profile chose in the episodes of a series.
public struct SeriesTracks: Codable, Sendable, Hashable {
    public var audio: TrackChoice?
    public var subtitle: TrackChoice?
    public var subtitlesOff: Bool

    public init(audio: TrackChoice? = nil, subtitle: TrackChoice? = nil, subtitlesOff: Bool = false) {
        self.audio = audio
        self.subtitle = subtitle
        self.subtitlesOff = subtitlesOff
    }

    public var isEmpty: Bool { audio == nil && subtitle == nil && !subtitlesOff }

    /// A choice as the server keeps it: subtitles and «off» replace each other.
    public mutating func apply(_ choice: RememberedTrack) {
        switch choice {
        case .audio(let c): audio = c
        case .subtitle(let c): (subtitle, subtitlesOff) = (c, false)
        case .subtitlesOff: (subtitle, subtitlesOff) = (nil, true)
        }
    }

    /// What is decided here, and `other`'s where nothing is.
    public func over(_ other: SeriesTracks?) -> SeriesTracks {
        guard let other else { return self }
        let subs = subtitle != nil || subtitlesOff
        return SeriesTracks(audio: audio ?? other.audio, subtitle: subs ? subtitle : other.subtitle,
                            subtitlesOff: subs ? subtitlesOff : other.subtitlesOff)
    }
}

/// The last choice of each series, kept while the app runs: a `GET track-prefs`
/// that fails, an older server or a saved copy offline lose nothing.
@MainActor
public final class TrackMemory {
    private struct Key: Hashable {
        var userId: Int64
        var seriesId: Int64
    }

    private var kept: [Key: SeriesTracks] = [:]

    public nonisolated init() {}

    public subscript(userId userId: Int64, seriesId seriesId: Int64) -> SeriesTracks? {
        get { kept[Key(userId: userId, seriesId: seriesId)] }
        set { kept[Key(userId: userId, seriesId: seriesId)] = newValue }
    }
}

/// `GET /api/items/{id}/track-prefs`: what the player needs before it starts.
public struct TrackPrefs: Codable, Sendable, Hashable {
    public var prefs: PlaybackPrefs
    public var series: SeriesTracks?
    /// «Субтитры раньше / позже» by file id, ms (positive: later).
    public var offsets: [String: Int]

    public init(prefs: PlaybackPrefs = .none, series: SeriesTracks? = nil, offsets: [String: Int] = [:]) {
        self.prefs = prefs
        self.series = series
        self.offsets = offsets
    }

    public func offset(fileId: Int64) -> Int { offsets[String(fileId)] ?? 0 }
}

/// A choice in the tracks menu, kept for the item's series (`APIClient.rememberTrack`).
public enum RememberedTrack: Sendable, Equatable {
    case audio(TrackChoice)
    case subtitle(TrackChoice)
    case subtitlesOff
}

/// The body of `PUT /api/items/{id}/track-prefs`: exactly one field.
struct RememberBody: Encodable {
    var audio: TrackChoice?
    var subtitle: TrackChoice?
    var subtitleOff: Bool?
}

/// `PUT /api/files/{id}/subtitle-offset` and its answer.
struct SubtitleOffsetBody: Codable {
    var offsetMs: Int
}

/// Which audio and subtitle track a file starts with (web trackPrefs.ts,
/// the same rules): what the profile chose in this series (a voice-over by
/// its title: «Кубик в кубе»), this device's last choice (only while the
/// profile keeps the household's defaults), the profile's languages, and
/// the file's own default.
public enum TrackPicker {
    // Language tags and names in tracks → the canonical code (timeline.ts
    // ALIASES, but for the Russian names: no Cyrillic outside L10n).
    private static let aliases: [String: String] = [
        "ru": "ru", "rus": "ru", "russian": "ru",
        "en": "en", "eng": "en", "english": "en",
        "uk": "uk", "ukr": "uk", "ukrainian": "uk",
        "de": "de", "ger": "de", "deu": "de", "german": "de",
        "fr": "fr", "fre": "fr", "fra": "fr", "french": "fr",
        "es": "es", "spa": "es", "spanish": "es",
        "it": "it", "ita": "it", "italian": "it",
        "ja": "ja", "jpn": "ja", "japanese": "ja",
        "zh": "zh", "chi": "zh", "zho": "zh", "chinese": "zh",
        "ko": "ko", "kor": "ko", "korean": "ko",
        "pl": "pl", "pol": "pl",
        "pt": "pt", "por": "pt",
        "tr": "tr", "tur": "tr",
        "be": "be", "bel": "be",
        "kk": "kk", "kaz": "kk",
        "he": "he", "heb": "he",
        "ar": "ar", "ara": "ar",
        "sv": "sv", "swe": "sv",
        "fi": "fi", "fin": "fi",
        "nl": "nl", "dut": "nl", "nld": "nl",
        "cs": "cs", "cze": "cs", "ces": "cs",
        "hi": "hi", "hin": "hi",
    ]

    /// The canonical code of a tag or name ("rus", "Russian" → "ru"); "" unknown.
    public static func langCode(_ tag: String) -> String {
        aliases[tag.trimmingCharacters(in: .whitespaces).lowercased()] ?? ""
    }

    /// The track's language: its tag, else a language named in its title
    /// (a word of 3+ letters: "it", "be", "he" are words, not tags), else
    /// the script of a Cyrillic title (Ukrainian by its own letters, else
    /// Russian); "" unknown.
    public static func trackLang(lang: String, title: String) -> String {
        let code = langCode(lang)
        if !code.isEmpty { return code }
        for w in title.lowercased().split(whereSeparator: { !$0.isLetter }) where w.count >= 3 {
            let c = langCode(String(w))
            if !c.isEmpty { return c }
        }
        let scalars = title.lowercased().unicodeScalars
        guard scalars.contains(where: { (0x400...0x4FF).contains($0.value) }) else { return "" }
        // i, yi, ye, ghe with upturn: only Ukrainian has them
        return scalars.contains { [0x456, 0x457, 0x454, 0x491].contains($0.value) } ? "uk" : "ru"
    }

    static func lang(_ t: AudioTrack) -> String { trackLang(lang: t.lang, title: t.title) }
    static func lang(_ s: SubTrack) -> String { trackLang(lang: s.lang, title: s.title) }
    static func lang(_ c: TrackChoice) -> String { trackLang(lang: c.lang, title: c.title) }

    /// Lower case, yo as ye, letters and digits only.
    private static func norm(_ s: String) -> String {
        String(s.lowercased().replacingOccurrences(of: "\u{0451}", with: "\u{0435}").unicodeScalars
            .filter { CharacterSet.letters.contains($0) || CharacterSet.decimalDigits.contains($0) }
            .map(Character.init))
    }

    // Words that say what a track is technically, not whose voice it is.
    private static let generic: Set<String> = [
        "ac3", "eac3", "dts", "hd", "ma", "truehd", "atmos", "aac", "flac", "mp3", "opus", "pcm", "lpcm", "dd", "ddp", "dolby", "digital",
        "plus", "stereo", "mono", "surround", "ch", "x", "kbps", "kbit", "khz", "bit", "audio", "track", "default", "original", "orig",
    ]

    /// A title of codec and channel words only ("AC3 5.1", "DTS", "Stereo"): it names no voice.
    public static func genericTitle(_ title: String) -> Bool {
        title.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .allSatisfy { generic.contains(String($0)) || $0.allSatisfy(\.isNumber) }
    }

    /// Two titles name the same voice: equal but for case, ё and
    /// punctuation, or one inside the other («MVO Кубик в Кубе (5.1)»);
    /// never a codec-only title.
    public static func sameTitle(_ x: String, _ y: String) -> Bool {
        guard !genericTitle(x), !genericTitle(y) else { return false }
        let a = norm(x), b = norm(y)
        if a == b { return true }
        let (short, long) = a.count < b.count ? (a, b) : (b, a)
        return short.count >= 4 && long.contains(short)
    }

    /// The index in `titles` of the one naming the same voice as `title`
    /// (an exact match before one inside another) in an agreeing language.
    private static func byTitle(_ items: [(title: String, lang: String)], _ title: String, lang want: String) -> Int? {
        guard !genericTitle(title) else { return nil }
        let n = norm(title)
        let ok = items.indices.filter { agree(items[$0].lang, want) }
        return ok.first { norm(items[$0].title) == n } ?? ok.first { sameTitle(items[$0].title, title) }
    }

    /// Languages agree unless both are known and differ.
    private static func agree(_ x: String, _ y: String) -> Bool { x.isEmpty || y.isEmpty || x == y }

    private static func bestAudio(_ tracks: [AudioTrack], _ match: (AudioTrack) -> Bool) -> AudioTrack? {
        let hits = tracks.filter(match)
        return hits.first { $0.default } ?? hits.first
    }

    /// The audio track to ask for, nil for the file's default. `device`
    /// says whether a track's language tag is this device's last choice.
    public static func audio(_ tracks: [AudioTrack], series: TrackChoice?, prefs: PlaybackPrefs,
                             device: ((String) -> Bool)? = nil) -> Int? {
        guard let def = tracks.first(where: { $0.default }) ?? tracks.first else { return nil }
        var pick = chooseAudio(tracks, series: series, prefs: prefs, device: device) ?? def
        // «Выбирать очищенную озвучку», or the series voice was its cleaned
        // version: that version of the chosen voice
        if prefs.preferCleaned || series?.kind == AudioTrack.Kind.cleaned.rawValue,
           let c = tracks.first(where: { $0.isCleaned && $0.cleanedFrom == pick.index }) { pick = c }
        return pick.index == def.index ? nil : pick.index
    }

    private static func chooseAudio(_ tracks: [AudioTrack], series: TrackChoice?, prefs: PlaybackPrefs,
                                    device: ((String) -> Bool)?) -> AudioTrack? {
        if let series {
            let want = lang(series)
            // the studio's track before its cleaned version (preferCleaned swaps to that)
            let ordered = tracks.filter { !$0.isCleaned } + tracks.filter(\.isCleaned)
            if let i = byTitle(ordered.map { ($0.title, lang($0)) }, series.title, lang: want) { return ordered[i] }
            if !want.isEmpty, let hit = bestAudio(tracks, { lang($0) == want }) { return hit }
        }
        if !prefs.custom, let device, let hit = bestAudio(tracks, { device($0.lang) }) { return hit }
        for l in prefs.audioLangs {
            if let hit = bestAudio(tracks, { lang($0) == l }) { return hit }
        }
        return nil
    }

    /// What this device remembers of subtitles: off, or a language.
    public enum Device {
        case off
        case lang((String) -> Bool)
    }

    /// The subtitle track to show, −1 for none. `audio` is the track that plays.
    public static func subtitle(_ subs: [SubTrack], audio: AudioTrack?, series: TrackChoice?, seriesOff: Bool,
                                prefs: PlaybackPrefs, device: Device? = nil) -> Int {
        let usable = subs.filter { !$0.burnIn && $0.url != nil }
        let audioLang = audio.map(lang) ?? ""
        // forced subtitles translate the odd foreign line of the audio's language
        func forced() -> Int { usable.first { $0.forced && agree(lang($0), audioLang) }?.index ?? -1 }
        func best(_ l: [SubTrack]) -> SubTrack? { l.first { !$0.forced } ?? l.first }
        func byLangs(_ langs: [String]) -> Int {
            for l in langs {
                if let hit = best(usable.filter({ lang($0) == l })) { return hit.index }
            }
            return -1
        }
        if seriesOff { return forced() }
        if let series {
            let want = lang(series)
            if let i = byTitle(usable.map { ($0.title, lang($0)) }, series.title, lang: want) { return usable[i].index }
            if !want.isEmpty, case let i = byLangs([want]), i >= 0 { return i }
        }
        if !prefs.custom, let device {
            switch device {
            case .off: return forced()
            case .lang(let match):
                if let hit = best(usable.filter({ match($0.lang) })) { return hit.index }
            }
        }
        let mine = prefs.audioLangs
        let foreign = !audioLang.isEmpty && !mine.contains(audioLang)
        if prefs.subMode == "always" || (prefs.subMode == "foreign" && foreign) {
            let i = byLangs(prefs.subLangs.isEmpty ? mine : prefs.subLangs)
            if i >= 0 { return i }
        }
        return forced()
    }

    /// The server keeps an offset within ±60 s; the player moves it by 0,25 s.
    public static let offsetStepMs = 250
    public static let offsetMaxMs = 60_000

    /// `ms` on the 0,25 s grid within ±60 s.
    public static func clampOffset(_ ms: Int) -> Int {
        let v = Int((Double(ms) / Double(offsetStepMs)).rounded()) * offsetStepMs
        return max(-offsetMaxMs, min(offsetMaxMs, v))
    }
}
