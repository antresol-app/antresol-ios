import Foundation

extension APIClient {
    /// `GET /api/home`: the hero and the shelves of Главная, only the cards
    /// the app can open, each once (`Home.openable`): every screen built on
    /// Home relies on it. `online` (a screen opts in: Главная) also asks for
    /// what is watched outside the library: the addons' «Продолжить»
    /// (`addons=1`, with the Family's online places on the Family profile) and
    /// the online part of «Семья смотрит» (`family=1`), and keeps those cards
    /// (`Home.openableOnline`). They open by `Route.of`, never by item id.
    public func home(online: Bool = false) async throws -> Home {
        guard online else {
            let home: Home = try await get("/api/home")
            return home.openable
        }
        let home: Home = try await get("/api/home", query: [URLQueryItem(name: "addons", value: "1"), URLQueryItem(name: "family", value: "1")])
        return home.openableOnline
    }

    /// `GET /api/items?kind&sort&limit&offset` (`kind` = movie | series; "" = both
    /// in one list, the server's default without `kind`).
    public func items(kind: String, sort: ItemSort = .recent, limit: Int = 100, offset: Int = 0) async throws -> ItemsPage {
        var query = kind.isEmpty ? [] : [URLQueryItem(name: "kind", value: kind)]
        query += [URLQueryItem(name: "sort", value: sort.rawValue), URLQueryItem(name: "limit", value: String(limit))]
        if offset > 0 { query.append(URLQueryItem(name: "offset", value: String(offset))) }
        return try await get("/api/items", query: query)
    }

    /// `GET /api/items/{id}`.
    public func item(id: Int64) async throws -> ItemDetail {
        try await get("/api/items/\(id)")
    }

    /// `GET /api/items/{id}/related`: «Коллекция» and «Похожие».
    public func related(id: Int64) async throws -> RelatedRows {
        try await get("/api/items/\(id)/related")
    }

    /// `GET /api/items/{id}/trailers`: the title's trailers (a season or an
    /// episode answers with its series'). Empty, not an error, for a
    /// server without them (404 / 405 of an older one).
    public func trailers(id: Int64) async throws -> [Trailer] {
        do {
            let list: TrailerList = try await get("/api/items/\(id)/trailers")
            return list.playable
        } catch let error as APIError {
            switch error {
            case .notFound, .server(status: 405, _): return []
            default: throw error
            }
        }
    }

    /// `GET /api/tracking/series/{tmdbId}/episodes`: the series' every
    /// episode (`TitleEpisodes`). nil when the server has no guide for it:
    /// 404 (the age filter hides the title) or a server older than 0.5.0
    /// (404 / 405); the page keeps the library's list then.
    public func seriesEpisodes(tmdbId: Int64) async throws -> TitleEpisodes? {
        do {
            return try await get("/api/tracking/series/\(tmdbId)/episodes")
        } catch let error as APIError {
            switch error {
            case .notFound, .server(status: 405, _): return nil
            default: throw error
            }
        }
    }

    /// `GET /api/search?q=`.
    public func search(_ query: String) async throws -> SearchResult {
        try await get("/api/search", query: [URLQueryItem(name: "q", value: query)])
    }

    /// «Хочу посмотреть»: `POST` (on) or `DELETE` (off) `/api/watchlist/{id}`.
    public func setWatchlist(id: Int64, on: Bool) async throws {
        try await sendNoContent(on ? "POST" : "DELETE", "/api/watchlist/\(id)", body: on ? EmptyBody() : nil)
    }

    /// «Отметить как просмотренное» / «непросмотренное». The mark is made
    /// online only, so it carries no time: the server stamps it with its
    /// own now, which no stored position is newer than (a device clock that
    /// is off, or a clock offset not known yet, can never make it a no-op).
    /// An «unwatched» mark is kept as a tombstone an older queued write
    /// from another device cannot undo.
    public func setWatched(id: Int64, watched: Bool) async throws {
        try await sendNoContent("POST", "/api/items/\(id)/watched", body: WatchedBody(watched: watched))
    }

    /// `POST /api/progress/{itemId}/own`: what a Family wrote over this profile's own place in the item (an episode, or a
    /// series or season: in the whole series) goes back to it. Answers like `GET /api/progress`; 404 when there is no mark.
    @discardableResult
    public func restoreOwnMark(itemId: Int64) async throws -> ServerProgress {
        try await send("POST", "/api/progress/\(itemId)/own", body: nil as EmptyBody?)
    }

    /// «Вернуться к своей отметке»: puts the marks of `back` back — the library's (one `POST /api/progress/{id}/own`) and,
    /// beside it, those of `back.addons` (whose refusals change nothing: they had no mark); or the addon's alone, whose
    /// refusal is the error. Answers what plays now.
    public func returnToOwnMark(_ back: OwnMarkReturn) async throws -> OwnMarkStart {
        guard let start = back.start else { throw OwnMarkError.noMark }
        if let itemId = back.libraryItemId, back.library != nil {
            try await restoreOwnMark(itemId: itemId)
            if let target = back.target, !back.addons.isEmpty {
                try await withThrowingTaskGroup(of: Void.self) { group in
                    for addon in back.addons {
                        group.addTask {
                            do {
                                try await self.wayRestoreOwn(addon: addon, target: target)
                            } catch where Task.isCancelled || error is CancellationError {
                                // a cancelled return goes no further (nothing plays)
                                throw CancellationError()
                            } catch {
                                // no mark in that addon (409), or it does not answer: nothing to put back there
                            }
                        }
                    }
                    try await group.waitForAll()
                }
            }
            try Task.checkCancellation()
        } else if let addon = back.addon, let target = back.target {
            try await wayRestoreOwn(addon: addon, target: target)
        }
        return start
    }
}

private struct WatchedBody: Encodable {
    var watched: Bool
}
