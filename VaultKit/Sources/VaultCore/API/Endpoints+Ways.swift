import Foundation

// The apps' protocol of the server's addons (`x/app`) and the core's input
// player (`/api/play/input/{id}`).

/// `GET /api/addons/web`: the addons open to the profile.
private struct AddonListEntry: Decodable {
    var id: String
}

/// `GET /api/play/input/{id}`: what an input is (never where it comes from).
public struct InputInfo: Decodable, Sendable, Hashable {
    public var id: String
    /// What the stream is called.
    public var name: String
    /// The library item whose position the server saves, when it names one.
    public var itemId: Int64?
    /// Where the profile left it, seconds.
    public var startSec: Double

    public init(id: String, name: String = "", itemId: Int64? = nil, startSec: Double = 0) {
        self.id = id
        self.name = name
        self.itemId = itemId
        self.startSec = startSec
    }

    private enum CodingKeys: String, CodingKey { case id, name, itemId, startSec }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        itemId = (try? c.decodeIfPresent(Int64.self, forKey: .itemId)).flatMap { $0 > 0 ? $0 : nil }
        startSec = max(0, (try? c.decodeIfPresent(Double.self, forKey: .startSec)) ?? 0)
    }
}

/// The body of `POST x/app/own`.
private struct OwnBody: Encodable {
    var kind: String
    var tmdbId: Int64
}

/// The body of `PUT /api/play/input/{id}/progress`.
struct InputProgressBody: Encodable {
    var positionMs: Int64
    var durationMs: Int64
    var keepalive: Bool
}

/// The answer of `POST /api/play/input/{id}` while the server is still
/// getting the stream ready (a 202).
private struct PendingAnswer: Decodable {
    var pending: Bool?
}

extension APIClient {
    /// A request for a step or a run may take as long as the addon searches.
    static let wayStepTimeout: TimeInterval = 75
    static let wayRunTimeout: TimeInterval = 100

    /// How often, and for how long, the input player's answer is asked for again.
    static let inputPollPause: TimeInterval = 1.5
    static let inputPollBudget: TimeInterval = 90

    /// An addon id or a session id that is safe to write into a path: the
    /// server refuses anything else (paths must be canonical).
    static func isPathSafe(_ id: String) -> Bool {
        guard !id.isEmpty, id.count <= 128, id != ".", id != ".." else { return false }
        return id.unicodeScalars.allSatisfy { s in
            s.isASCII && (CharacterSet.alphanumerics.contains(s) || s == "-" || s == "_" || s == ".")
        }
    }

    /// `/api/addons/{id}/x/app` + `rest` (nil: the addon's id is not a path segment).
    static func wayPath(_ addon: String, _ rest: String = "") -> String? {
        guard isPathSafe(addon) else { return nil }
        return "/api/addons/\(addon)/x/app" + rest
    }

    // MARK: discovery

    /// `GET /api/addons/web`: the ids of the addons open to this profile
    /// (kids get none), in id order, the ones whose id is a plain path segment.
    public func addonIds() async throws -> [String] {
        let list: [AddonListEntry] = try await get("/api/addons/web")
        return Array(Set(list.map(\.id).filter(Self.isPathSafe))).sorted()
    }

    /// `GET /api/addons/{id}/x/app`. A 404, a refusal, an error or an
    /// answer in a format this app does not know all throw: the addon has
    /// nothing for apps.
    public func appInfo(addon: String) async throws -> AppInfo {
        guard let path = Self.wayPath(addon) else { throw APIError.notFound(nil) }
        return try await get(path)
    }

    /// The addons of the profile that speak the apps' protocol and offer
    /// something, in id order. Any failure leaves an addon (or all of them)
    /// out, without a word: no addon, no buttons. nil only when the server
    /// did not answer at all, which is no news about the addons: the caller
    /// asks again later.
    public func discoverAddons() async -> [AddonApp]? {
        let ids: [String]
        do {
            ids = try await addonIds()
        } catch APIError.offline {
            return nil
        } catch {
            return []
        }
        guard !ids.isEmpty else { return [] }
        let found = await withTaskGroup(of: AddonApp?.self) { group in
            for id in ids {
                group.addTask { [self] in
                    guard let info = try? await appInfo(addon: id), !info.ways.isEmpty || info.search != nil else { return nil }
                    return AddonApp(id: id, info: info)
                }
            }
            var out: [AddonApp] = []
            for await app in group { if let app { out.append(app) } }
            return out
        }
        return found.sorted { $0.id < $1.id }
    }

    // MARK: search

    /// `GET x/app/search?q=&kind=`: the titles and cards an addon found.
    /// `kind` (one or a comma-separated list: `video`, `music`, `book`,
    /// `audiobook`) asks for the cards of those kinds; an addon that does not
    /// know it answers as without it.
    public func waySearch(addon: String, query: String, kind: String? = nil) async throws -> WaySearchResult {
        guard let path = Self.wayPath(addon, "/search") else { throw APIError.notFound(nil) }
        var items = [URLQueryItem(name: "q", value: query)]
        if let kind, !kind.isEmpty { items.append(URLQueryItem(name: "kind", value: kind)) }
        return try await get(path, query: items)
    }

    // MARK: choosing and running

    /// `POST x/app/step`: the next list to choose from (the first without `ref`).
    public func wayStep(addon: String, _ call: WayCall) async throws -> WayStep {
        guard let path = Self.wayPath(addon, "/step") else { throw APIError.notFound(nil) }
        return try await wayPost(path, call, timeout: Self.wayStepTimeout)
    }

    /// `POST x/app/run`.
    public func wayRun(addon: String, _ call: WayRunCall) async throws -> WayRunResult {
        guard let path = Self.wayPath(addon, "/run") else { throw APIError.notFound(nil) }
        return try await wayPost(path, call, timeout: Self.wayRunTimeout)
    }

    private func wayPost<B: Encodable, T: Decodable>(_ path: String, _ body: B, timeout: TimeInterval) async throws -> T {
        let base = await base()
        var req = URLRequest(url: Self.url(base: base, path: path))
        req.httpMethod = "POST"
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.timeoutInterval = timeout
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        do {
            req.httpBody = try Self.encoder.encode(body)
        } catch {
            throw APIError.decoding("POST \(path): \(error)")
        }
        let (data, _) = try await perform(req, active: base)
        do {
            return try Self.decoder.decode(T.self, from: data)
        } catch {
            throw APIError.decoding("POST \(path): \(error)")
        }
    }

    // MARK: playing

    /// The path of the addon's own progress route: `path` as the run's
    /// `progress` named it (relative to the addon, under `x/`), else the
    /// protocol's own. nil when the addon id is not a path segment.
    static func wayProgressPath(addon: String, path: String?) -> String? {
        guard isPathSafe(addon) else { return nil }
        let own = "x/app/progress"
        var rest = own
        if let path = path?.trimmingCharacters(in: .whitespaces), path.hasPrefix("x/"), path.count <= 128,
           !path.contains(".."), !path.contains("%"), !path.contains("?"), !path.contains("#"), !path.contains("\\"),
           !path.contains(";"), !path.contains("//") {
            rest = path
        }
        return "/api/addons/\(addon)/" + rest
    }

    /// `PUT x/app/progress` → 204.
    public func wayReport(addon: String, path: String?, _ progress: WayProgress) async throws {
        guard let path = Self.wayProgressPath(addon: addon, path: path) else { return }
        try await sendNoContent("PUT", path, body: progress)
    }

    /// `DELETE x/app/play/{session}` → 204: the stream is no longer watched.
    public func wayStop(addon: String, session: String) async throws {
        guard Self.isPathSafe(session), let path = Self.wayPath(addon, "/play/\(session)") else { return }
        try await sendNoContent("DELETE", path, body: nil as EmptyBody?)
    }

    // MARK: state

    /// `GET x/app/state`: where each way of the addon stands for the title
    /// (a way missing from the answer is idle).
    public func wayStates(addon: String, target: WayTarget) async throws -> [String: WayState] {
        guard let path = Self.wayPath(addon, "/state") else { throw APIError.notFound(nil) }
        var query = [URLQueryItem(name: "kind", value: target.kind), URLQueryItem(name: "tmdbId", value: String(target.tmdbId))]
        if let season = target.season { query.append(URLQueryItem(name: "season", value: String(season))) }
        let answer: WayStateAnswer = try await get(path, query: query)
        return answer.ways
    }

    /// `POST x/app/cancel` → `{done}`: stops what the way has under way for
    /// the title. The answer's words, when there are some.
    @discardableResult
    public func wayCancel(addon: String, _ call: WayCall) async throws -> String? {
        guard let path = Self.wayPath(addon, "/cancel") else { throw APIError.notFound(nil) }
        let done: WayDone = try await wayPost(path, call, timeout: Self.wayStepTimeout)
        return done.done
    }

    // MARK: own marks

    /// `GET x/app/own?kind=&tmdbId=`: this profile's own mark in an addon's title. nil when the addon has no such route
    /// (404, 405: it keeps no marks).
    public func wayOwn(addon: String, target: WayTarget) async throws -> AddonOwnAnswer? {
        guard let path = Self.wayPath(addon, "/own") else { return nil }
        let query = [URLQueryItem(name: "kind", value: target.kind), URLQueryItem(name: "tmdbId", value: String(target.tmdbId))]
        do {
            let answer: AddonOwnAnswer = try await get(path, query: query)
            return answer
        } catch APIError.notFound {
            return nil
        } catch APIError.server(status: 405, _) {
            return nil
        }
    }

    /// `POST x/app/own {kind, tmdbId}` → 204: the rows of the title a Family wrote in the addon's history go back to this
    /// profile's own place. 409 («Своего места здесь нет») when there is none: the server's words are the message.
    public func wayRestoreOwn(addon: String, target: WayTarget) async throws {
        guard let path = Self.wayPath(addon, "/own") else { throw APIError.notFound(nil) }
        try await sendNoContent("POST", path, body: OwnBody(kind: target.kind, tmdbId: target.tmdbId))
    }

    // MARK: search cards

    /// `POST x/app/step` for a card: the next list to choose from (the first
    /// with the card's own ref).
    public func cardStep(addon: String, _ call: CardCall) async throws -> WayStep {
        guard let path = Self.wayPath(addon, "/step") else { throw APIError.notFound(nil) }
        return try await wayPost(path, call, timeout: Self.wayStepTimeout)
    }

    /// `POST x/app/run` with the final row's ref.
    public func cardRun(addon: String, _ call: CardCall) async throws -> WayRunResult {
        guard let path = Self.wayPath(addon, "/run") else { throw APIError.notFound(nil) }
        return try await wayPost(path, call, timeout: Self.wayRunTimeout)
    }

    /// `GET x/app/state?ref=`: where each way of the addon stands for the
    /// card (a way missing from the answer is idle).
    public func cardState(addon: String, ref: String) async throws -> [String: WayState] {
        guard let path = Self.wayPath(addon, "/state") else { throw APIError.notFound(nil) }
        let answer: WayStateAnswer = try await get(path, query: [URLQueryItem(name: "ref", value: ref)])
        return answer.ways
    }

    /// `POST x/app/cancel` with the card's ref. The answer's words, when
    /// there are some.
    @discardableResult
    public func cardCancel(addon: String, _ call: CardCall) async throws -> String? {
        guard let path = Self.wayPath(addon, "/cancel") else { throw APIError.notFound(nil) }
        let done: WayDone = try await wayPost(path, call, timeout: Self.wayStepTimeout)
        return done.done
    }

    // MARK: offers

    /// How long one question for the offers is waited for (the server answers within 1.5 s).
    static let offersTimeout: TimeInterval = 10

    /// `POST /api/title/{kind}/{tmdbId}/offers`. An older server answers 404 or 405.
    public func titleOffers(kind: String, tmdbId: Int64, _ body: OffersRequest) async throws -> OffersAnswer {
        guard kind == "movie" || kind == "series", tmdbId > 0 else { throw APIError.notFound(nil) }
        return try await wayPost("/api/title/\(kind)/\(tmdbId)/offers", body, timeout: Self.offersTimeout)
    }

    // MARK: titles

    /// `GET /api/title/{kind}/{tmdbId}`: a movie or series by its TMDB id.
    public func title(kind: String, tmdbId: Int64) async throws -> TitleInfo {
        guard kind == "movie" || kind == "series", tmdbId > 0 else { throw APIError.notFound(nil) }
        return try await get("/api/title/\(kind)/\(tmdbId)")
    }

    // MARK: the core's input player

    /// `GET /api/play/input/{id}`.
    public func inputInfo(id: String) async throws -> InputInfo {
        guard Self.isPathSafe(id) else { throw APIError.notFound(nil) }
        return try await get("/api/play/input/\(id)")
    }

    /// `POST /api/play/input/{id}`: the stream as `/api/play` answers it. The
    /// server answers 202 `{"pending": true}` while it gets the stream
    /// ready; the same request is sent again every 1.5 s for up to 90 s
    /// (`pause` and the budget are the caller's to shorten in tests).
    public func playInput(id: String, _ request: PlayRequest,
                          sleep: @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) })
        async throws -> PlayResponse {
        guard Self.isPathSafe(id) else { throw APIError.notFound(nil) }
        let path = "/api/play/input/\(id)"
        var waited: TimeInterval = 0
        while true {
            let base = await base()
            var req = URLRequest(url: Self.url(base: base, path: path))
            req.httpMethod = "POST"
            req.cachePolicy = .reloadIgnoringLocalCacheData
            req.timeoutInterval = 70
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try Self.encoder.encode(request)
            let (data, response) = try await perform(req, active: base)
            let pending = response.statusCode == 202 || (try? Self.decoder.decode(PendingAnswer.self, from: data))?.pending == true
            if pending {
                guard waited + Self.inputPollPause <= Self.inputPollBudget else { throw APIError.server(status: 504, message: nil) }
                try await sleep(Self.inputPollPause)
                waited += Self.inputPollPause
                continue
            }
            do {
                return try Self.decoder.decode(PlayResponse.self, from: data)
            } catch {
                throw APIError.decoding("POST \(path): \(error)")
            }
        }
    }

    /// `PUT /api/play/input/{id}/progress` → 204. `keepalive` marks the last
    /// report of a player that is going away.
    public func inputProgress(id: String, positionMs: Int64, durationMs: Int64, keepalive: Bool) async throws {
        // without a length the server would read the position as the end: nothing is sent
        guard Self.isPathSafe(id), durationMs > 0 else { return }
        try await sendNoContent("PUT", "/api/play/input/\(id)/progress",
                                body: InputProgressBody(positionMs: positionMs, durationMs: durationMs, keepalive: keepalive))
    }
}
