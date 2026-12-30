import Foundation

/// A trailer or teaser of a movie or series (`GET /api/items/{id}/trailers`):
/// TMDB's videos, YouTube only, in the server's order (the viewer's language,
/// then English, official first, trailers before teasers).
public struct Trailer: Codable, Sendable, Hashable, Identifiable {
    public var name: String
    public var site: String
    public var key: String
    /// Trailer or Teaser.
    public var type: String
    public var lang: String
    public var official: Bool
    public var url: String
    /// `POST` here to have the server play the trailer in the app
    /// (`/api/trailers/<key>/play`); nil when the server cannot (an older
    /// server, or trailers off): the app plays it in the site's embedded
    /// player instead.
    public var play: String?

    public var id: String { site + ":" + key }

    public init(name: String, site: String = "YouTube", key: String, type: String = "Trailer", lang: String = "",
                official: Bool = false, url: String = "", play: String? = nil) {
        self.name = name
        self.site = site
        self.key = key
        self.type = type
        self.lang = lang
        self.official = official
        self.url = url
        self.play = play
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        site = try c.decodeIfPresent(String.self, forKey: .site) ?? ""
        key = try c.decodeIfPresent(String.self, forKey: .key) ?? ""
        type = try c.decodeIfPresent(String.self, forKey: .type) ?? ""
        lang = try c.decodeIfPresent(String.self, forKey: .lang) ?? ""
        official = try c.decodeIfPresent(Bool.self, forKey: .official) ?? false
        url = try c.decodeIfPresent(String.self, forKey: .url) ?? ""
        play = Self.playPath((try? c.decodeIfPresent(String.self, forKey: .play)) ?? nil)
    }

    /// Only a server path under `/api/trailers/` is kept: the app never
    /// posts anywhere else.
    static func playPath(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespaces), value.hasPrefix("/api/trailers/"),
              !value.contains(".."), !value.contains("?"), !value.contains("#") else { return nil }
        return value
    }

    /// The server plays it (`play` is set).
    public var playsOnServer: Bool { play != nil }

    /// The video id when it is a YouTube video with a plain id (letters,
    /// digits, `-` and `_`, as the site's ids are); nil otherwise.
    public var embedKey: String? {
        guard site.lowercased() == "youtube", (1...32).contains(key.count),
              key.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }) else { return nil }
        return key
    }

    /// The privacy-enhanced embedded player of the video, started at once
    /// and inline, without other channels' videos at the end; nil without
    /// an `embedKey`. `origin` is the page's own origin (the IFrame API
    /// wants it); `language` ("ru" / "en", the app's interface language) is
    /// the player's own (`hl`: its menus and errors), the web view's
    /// otherwise, which is the system's.
    public func embedURL(origin: String, language: String? = nil) -> URL? {
        guard let key = embedKey else { return nil }
        var c = URLComponents(string: "https://www.youtube-nocookie.com/embed/\(key)")
        c?.queryItems = [URLQueryItem(name: "autoplay", value: "1"), URLQueryItem(name: "playsinline", value: "1"),
                         URLQueryItem(name: "rel", value: "0"), URLQueryItem(name: "origin", value: origin)]
            + (language.map { [URLQueryItem(name: "hl", value: $0)] } ?? [])
        return c?.url
    }
}

/// The answer of `GET /api/items/{id}/trailers`.
public struct TrailerList: Codable, Sendable, Hashable {
    public var trailers: [Trailer]

    public init(trailers: [Trailer] = []) { self.trailers = trailers }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        trailers = try c.list(.trailers)
    }

    /// The ones the app can play, in the server's order: the server plays
    /// it, or the site's embedded player can.
    public var playable: [Trailer] { trailers.filter { $0.playsOnServer || $0.embedKey != nil } }
}
