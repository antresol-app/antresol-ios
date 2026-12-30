#if DEBUG
import Foundation
import Synchronization
import VaultCore

/// Serves Resources/Demo for any host: `/api/<a>/<b>` → `<a>-<b>.json`
/// (with `?kind=<k>`: `<a>-<k>.json` first; `?starred=1`: `<a>-<b>-starred.json`;
/// `?q=<q>`: `<a>-<q lowercased>.json` first), images from
/// `Demo/images/<name>` (a profile's photo from `Demo/images/profiles/<id>.jpg`);
/// writes → 204; anything else 404. The `search-cards` screen adds one addon
/// that searches (`searchCards`).
nonisolated final class DemoURLProtocol: URLProtocol, @unchecked Sendable {
    static func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [DemoURLProtocol.self]
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        return URLSession(configuration: config)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let path = url.path()
        if (request.httpMethod ?? "GET") == "POST", let answer = Self.trailerPlay(path) {
            // as a first fetch: the answer comes after a pause
            DispatchQueue.global().asyncAfter(deadline: .now() + answer.delay) { [self] in
                var headers = ["Content-Type": "application/json", "Date": Self.httpDate()]
                if let retry = answer.retryAfter { headers["Retry-After"] = retry }
                let response = HTTPURLResponse(url: url, statusCode: answer.status, httpVersion: "HTTP/1.1", headerFields: headers)!
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: answer.body)
                client?.urlProtocolDidFinishLoading(self)
            }
            return
        }
        var status = 404
        var type = "application/json"
        var body = Data()
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let kind = query.first { $0.name == "kind" }?.value
        let starred = query.contains { $0.name == "starred" && $0.value == "1" }
        let q = query.first { $0.name == "q" }?.value?.lowercased()
        if (request.httpMethod ?? "GET") != "GET", let name = Self.writeAnswer(path), let data = DemoData.data(name) {
            // a write that answers with a body
            status = 200
            body = data
        } else if let data = Self.searchCards(path) {
            status = 200
            body = data
        } else if path == "/api/me", ProcessInfo.processInfo.arguments.contains("-VaultKid"), let data = DemoData.data("demo-me-kid") {
            // `-VaultKid 1`: the demo profile is a kid who may ask a parent for titles
            status = 200
            body = data
        } else if path.hasPrefix("/api/items/"), path.hasSuffix("/family") {
            // «Семья» (`-VaultFamily 1`): the other profiles' places, made up round now; none without the flag
            if ProcessInfo.processInfo.arguments.contains("-VaultFamily"),
               let id = Int64(path.dropFirst(11).dropLast(7)), let data = Self.family(id) {
                status = 200
                body = data
            }
        } else if path == "/api/logout" || (request.httpMethod ?? "GET") != "GET" {
            // writes (logout, watchlist, watched) succeed without a body
            status = 204
        } else if path == "/api/tracking/calendar", let data = Self.calendar(query) {
            // «Календарь»: made up round the asked week
            status = 200
            body = data
        } else if path == "/api/channels/epg", let data = Self.guide(query) {
            // «Телегид»: made up round the asked window (a captured one would be days old)
            status = 200
            body = data
        } else if let kind, let data = DemoData.data(DemoData.resourceName(for: path) + "-" + kind) {
            // /api/items?kind=movie → items-movie.json
            status = 200
            body = data
        } else if starred, let data = DemoData.data(DemoData.resourceName(for: path) + "-starred") {
            // /api/music/songs?starred=1 → music-songs-starred.json («Избранное»)
            status = 200
            body = data
        } else if let q, let data = DemoData.data(DemoData.resourceName(for: path) + "-" + q) {
            // /api/search?q=Two → search-two.json (the search with songs)
            status = 200
            body = data
        } else if path.hasPrefix("/api/profiles/"), path.hasSuffix("/photo"), let dir = DemoData.directory,
                  let data = try? Data(contentsOf: dir.appending(path: "images/profiles")
                                       .appending(path: String(path.dropFirst(14).dropLast(6)) + ".jpg")) {
            // a profile's photo (`photo` of profiles.json / me.json): images/profiles/<id>.jpg
            status = 200
            type = "image/jpeg"
            body = data
        } else if path.hasPrefix("/api/images/"), let dir = DemoData.directory,
                  let data = try? Data(contentsOf: dir.appending(path: "images").appending(path: String(path.dropFirst(12)))) {
            status = 200
            type = "image/jpeg"
            body = data
        } else if let data = DemoData.data(DemoData.resourceName(for: path)) {
            status = 200
            body = data
        }
        if status == 200, ProcessInfo.processInfo.arguments.contains("-VaultLongFilm"), path.hasPrefix("/api/items/"),
           var json = try? JSONSerialization.jsonObject(with: body) as? [String: Any], var files = json["files"] as? [[String: Any]] {
            // a film of 1 h 40 min watched to its 4th minute: the action row's «Продолжить» and time left
            for i in files.indices { files[i]["durationMs"] = 100 * 60_000 }
            json["files"] = files
            json["progress"] = 0.04
            body = (try? JSONSerialization.data(withJSONObject: json)) ?? body
        }
        if status == 200, path == "/api/me", let name = UserDefaults.standard.string(forKey: "VaultName"),
           var json = try? JSONSerialization.jsonObject(with: body) as? [String: Any] {
            // `-VaultName <name>`: the demo profile's name (the longest one, for the profile menu's layout)
            json["name"] = name
            body = (try? JSONSerialization.data(withJSONObject: json)) ?? body
        }
        let headers = ["Content-Type": type, "Date": Self.httpDate()]
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
        let deliver = { [self] in
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: body)
            client?.urlProtocolDidFinishLoading(self)
        }
        // `-VaultDelay <ms>`: every answer but a picture comes that late (a server away from home)
        if type == "application/json", let delay = Self.delay {
            DispatchQueue.global().asyncAfter(deadline: .now() + delay, execute: deliver)
        } else {
            deliver()
        }
    }

    static let delay: TimeInterval? = {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-VaultDelay"), i + 1 < args.count, let ms = Double(args[i + 1]), ms > 0 else { return nil }
        return ms / 1000
    }()

    override func stopLoading() {}

    /// The `search-cards` screen only (every other one has no addons): one addon
    /// that answers a search with four cards, and a library with nothing for it.
    /// `demo-cards-<en|ru>.json` is both what the addon offers and what it found,
    /// in the interface's language. Its `state` is not served (404), so the cards
    /// stay as the search answered them.
    static func searchCards(_ path: String, arguments: [String] = ProcessInfo.processInfo.arguments) -> Data? {
        guard arguments.contains("search-cards") else { return nil }
        switch path {
        case "/api/addons/web": return Data(#"[{"id":"demo","entry":""}]"#.utf8)
        case "/api/addons/demo/x/app", "/api/addons/demo/x/app/search":
            return DemoData.data("demo-cards-\(L10n.isEnglish ? "en" : "ru")")
        case "/api/search": return DemoData.data("demo-cards-search")
        default: return nil
        }
    }

    /// `POST /api/trailers/{key}/play`: `trailers-<key>-play.json` (status
    /// 200, or its `status`), each first request of a pair busy (503 +
    /// `Retry-After: 1`, as a server fetching two others).
    static func trailerPlay(_ path: String) -> (status: Int, body: Data, retryAfter: String?, delay: Double)? {
        guard path.hasPrefix("/api/trailers/"), path.hasSuffix("/play"),
              let data = DemoData.data(DemoData.resourceName(for: path)) else { return nil }
        let attempt = trailerAttempts.withLock { counts in
            counts[path, default: 0] += 1
            return counts[path, default: 0]
        }
        if attempt % 2 == 1 { return (503, Data(#"{"error":"busy"}"#.utf8), "1", 0.2) }
        let status = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["status"] as? Int ?? 200
        return (status, data, nil, 2.5)
    }

    /// `GET /api/channels/epg?from=&hours=`: every channel of channels.json
    /// with programmes of mixed lengths (20 min to 1.5 h, some episodes with a
    /// subtitle) laid end to end through the window, the same for the same
    /// time, so pages and refreshes agree.
    static func guide(_ query: [URLQueryItem]) -> Data? {
        let iso = ISO8601DateFormatter()
        guard let fromText = query.first(where: { $0.name == "from" })?.value, let from = iso.date(from: fromText),
              let data = DemoData.data("channels"),
              let list = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["channels"] as? [[String: Any]] else { return nil }
        let hours = Double(query.first { $0.name == "hours" }?.value ?? "6") ?? 6
        let to = from.addingTimeInterval(hours * 3600)
        let lengths: [Double] = [25, 50, 90, 30, 45, 60, 20, 40]
        let shows: [(String, String?)] = [("Planet Earth III", "S1 E4 · Freshwater"), ("Blue Planet II", "S1 E4 · The Big Blue"),
                                          ("Billions", "S3 E10 · Redemption"), ("A Merry Day", nil), ("The Comedy of Errors", nil),
                                          ("A New Year Story", nil), ("Africa", "S1 E2 · Savannah"), ("News", nil)]
        var rows: [[String: Any]] = []
        for (i, c) in list.enumerated() {
            guard let id = c["id"] as? Int, let number = c["number"] as? Int, let name = c["name"] as? String else { continue }
            // a fixed grid of the day per channel: start from midnight UTC and walk to the window
            var t = (from.timeIntervalSince1970 / 86400).rounded(.down) * 86400
            var k = i * 3
            var programs: [[String: Any]] = []
            while t < to.timeIntervalSince1970 {
                let length = lengths[k % lengths.count] * 60
                let end = t + length
                if end > from.timeIntervalSince1970 {
                    let show = shows[(k + i) % shows.count]
                    var p: [String: Any] = ["itemId": (k % 4) + 1, "title": show.0, "kind": show.1 == nil ? "movie" : "episode",
                                            "start": iso.string(from: Date(timeIntervalSince1970: t)),
                                            "end": iso.string(from: Date(timeIntervalSince1970: end))]
                    if let sub = show.1 { p["subtitle"] = sub }
                    programs.append(p)
                }
                t = end
                k += 1
            }
            rows.append(["id": id, "number": number, "name": name, "category": c["category"] ?? "",
                         "categories": c["categories"] ?? [], "programs": programs])
        }
        return try? JSONSerialization.data(withJSONObject: ["from": iso.string(from: from), "to": iso.string(from: to), "channels": rows])
    }

    /// `GET /api/tracking/calendar?from=&to=`: the demo series' episodes on
    /// today and two days on (today's available), a film at the week's end.
    static func calendar(_ query: [URLQueryItem]) -> Data? {
        guard let from = query.first(where: { $0.name == "from" })?.value, let start = CalendarDay.parse(from) else { return nil }
        let cal = Calendar.current
        let show: [String: Any] = ["kind": "series", "tmdbId": 1399, "name": "Fixture Show", "poster": "/api/images/local/4/poster", "status": "", "itemId": 4]
        let film: [String: Any] = ["kind": "movie", "tmdbId": 603, "name": "Fixture One", "poster": "/api/images/local/1/poster", "status": "", "itemId": 1]
        var days: [[String: Any]] = []
        for offset in 0..<7 {
            guard let d = cal.date(byAdding: .day, value: offset, to: start) else { continue }
            var items: [[String: Any]] = []
            let ahead = cal.dateComponents([.day], from: cal.startOfDay(for: Date()), to: d).day ?? 0
            if ahead == 0 {
                items.append(["title": show, "season": 1, "episode": 2, "name": "Episode 2", "still": "/api/images/frame/7",
                              "firstSeen": ISO8601DateFormatter().string(from: Date()), "kinds": ["library"]])
            } else if ahead == 2 {
                for e in 3...4 {
                    items.append(["title": show, "season": 1, "episode": e, "name": "Episode \(e)", "firstSeen": NSNull(), "kinds": []])
                }
            }
            if offset == 6 { items.append(["title": film, "season": 0, "episode": 0, "name": "", "firstSeen": NSNull(), "kinds": []]) }
            days.append(["date": CalendarDay.ymd(d), "items": items])
        }
        return try? JSONSerialization.data(withJSONObject: ["days": days])
    }

    /// `GET /api/items/{id}/family`: three profiles in the demo film, series, episode, PDF book,
    /// audiobook and comic series, as the server lists them (one finished, one on the way, one
    /// just started or, for a series, up next), their times moved to a few hours ago.
    static func family(_ id: Int64, now: Date = Date()) -> Data? {
        let iso = ISO8601DateFormatter()
        func ago(_ hours: Double) -> String { iso.string(from: now.addingTimeInterval(-hours * 3600)) }
        func member(_ user: Int, _ name: String, _ avatar: String, item: Int, hours: Double, _ rest: [String: Any]) -> [String: Any] {
            var m: [String: Any] = ["userId": user, "name": name, "avatar": avatar, "isKid": false, "itemId": item, "updatedAt": ago(hours),
                                    "positionMs": 0, "durationMs": 0, "fraction": 0, "finished": false]
            for (k, v) in rest { m[k] = v }
            return m
        }
        let film = 110 * 60_000, episode = 45 * 60_000
        let members: [[String: Any]]
        switch id {
        case 1:
            members = [member(2, "Alex", "grad-3", item: 1, hours: 0.3, ["positionMs": 34 * 60_000, "durationMs": film, "fraction": 0.31]),
                       member(4, "Kim", "grad-7", item: 1, hours: 2, ["positionMs": 5 * 60_000, "durationMs": film, "fraction": 0.05]),
                       member(3, "Sam", "grad-5", item: 1, hours: 26, ["positionMs": film, "durationMs": film, "fraction": 1, "finished": true])]
        case 4:
            members = [member(2, "Alex", "grad-3", item: 7, hours: 2, ["positionMs": 17 * 60_000, "durationMs": episode, "fraction": 0.38,
                                                                        "season": 1, "episode": 2, "done": 1, "total": 2]),
                       member(3, "Sam", "grad-5", item: 7, hours: 5, ["season": 1, "episode": 2, "next": true, "done": 1, "total": 2]),
                       member(4, "Kim", "grad-7", item: 7, hours: 26, ["positionMs": episode, "durationMs": episode, "fraction": 1, "finished": true,
                                                                       "season": 1, "episode": 2, "done": 2, "total": 2])]
        case 7:
            members = [member(2, "Alex", "grad-3", item: 7, hours: 2, ["positionMs": 17 * 60_000, "durationMs": episode, "fraction": 0.38,
                                                                        "season": 1, "episode": 2]),
                       member(4, "Kim", "grad-7", item: 7, hours: 26, ["positionMs": episode, "durationMs": episode, "fraction": 1, "finished": true,
                                                                       "season": 1, "episode": 2])]
        case 15:
            members = [member(2, "Alex", "grad-3", item: 15, hours: 3, ["locator": "page:12", "page": 12, "pages": 40, "fraction": 0.3]),
                       member(4, "Kim", "grad-7", item: 15, hours: 50, ["fraction": 1, "finished": true, "locator": "page:40", "page": 40, "pages": 40])]
        case 16:
            members = [member(2, "Alex", "grad-3", item: 16, hours: 3, ["positionMs": 9000, "durationMs": 16000, "fraction": 0.56]),
                       member(3, "Sam", "grad-5", item: 16, hours: 30, ["positionMs": 16000, "durationMs": 16000, "fraction": 1, "finished": true])]
        case 17:
            members = [member(2, "Alex", "grad-3", item: 18, hours: 3, ["locator": "page:12", "page": 12, "pages": 40, "fraction": 0.3, "volume": 1,
                                                                        "done": 0, "total": 1]),
                       member(4, "Kim", "grad-7", item: 18, hours: 30, ["fraction": 1, "finished": true, "volume": 1, "done": 1, "total": 1])]
        default:
            return nil
        }
        return try? JSONSerialization.data(withJSONObject: ["members": members])
    }

    private static let trailerAttempts = Mutex<[String: Int]>([:])

    /// The writes that answer with a body (auth-media-key.json; auth-token.json: any password signs in).
    static func writeAnswer(_ path: String) -> String? {
        // the media key for a keyed URL; a kid's «Попросить» is answered as made
        switch path {
        case "/api/auth/media-key", "/api/auth/token": DemoData.resourceName(for: path)
        case "/api/requests": "demo-requests-asked"
        default: nil
        }
    }

    private static func httpDate() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "GMT")
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        return f.string(from: Date())
    }
}
#endif
