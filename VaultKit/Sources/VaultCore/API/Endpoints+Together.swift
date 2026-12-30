import Foundation

// «Смотреть вместе»: the calls of `/api/me/together/...`. Refusals are an `APIError` with the server's text:
// `.forbidden` (the title or a profile may not be asked, or this profile is not yet in the session),
// `.notFound` (the session is gone, ended or not this profile's), `.server(400, …)` (no one chosen, a title that
// cannot be watched together), `.server(409, …)` (the session is full; a joined profile cannot decline),
// `.server(410, …)` (the invitation is out of date: after 30 minutes), `.server(503, …)` (the server has no
// voice service).

extension APIClient {
    private static let togetherPath = "/api/me/together"

    /// `GET /api/me/together/config`: whether the feature is there (`available`); a server without it (404,
    /// 405) says no.
    public func togetherConfig() async throws -> TogetherConfig {
        do {
            return try await get(Self.togetherPath + "/config")
        } catch APIError.notFound {
            return TogetherConfig()
        } catch APIError.server(status: 405, _) {
            return TogetherConfig()
        }
    }

    /// `GET /api/me/together/people?item=`: the profiles that may be asked to watch `itemId` with this one,
    /// those who may not with the reason. An entry the app cannot read is left out.
    public func togetherPeople(itemId: Int64) async throws -> [TogetherPerson] {
        let list: Lossy<TogetherPerson> = try await get(Self.togetherPath + "/people",
                                                        query: [URLQueryItem(name: "item", value: String(itemId))])
        return list.values
    }

    /// `POST /api/me/together`: starts a session for `itemId` and asks `invite`; this profile has joined it
    /// already.
    public func startTogether(itemId: Int64, invite: [Int64]) async throws -> TogetherSessionView {
        try await send("POST", Self.togetherPath, body: TogetherCreateBody(itemId: itemId, invite: invite))
    }

    /// `GET /api/me/together`: the sessions this profile is asked to (for 30 minutes) or in: what the banner
    /// shows after the event stream opens.
    public func togetherSessions() async throws -> [TogetherSessionView] {
        let list: Lossy<TogetherSessionView> = try await get(Self.togetherPath)
        return list.values
    }

    /// `GET /api/me/together/{id}`.
    public func togetherSession(id: Int64) async throws -> TogetherSessionView {
        try await get("\(Self.togetherPath)/\(id)")
    }

    /// `POST /api/me/together/{id}/join`: comes in: the session as it stands and the voice room's address and token.
    public func joinTogether(id: Int64) async throws -> TogetherJoin {
        try await send("POST", "\(Self.togetherPath)/\(id)/join", body: nil as EmptyBody?)
    }

    /// `POST /api/me/together/{id}/leave`.
    public func leaveTogether(id: Int64) async throws {
        try await sendNoContent("POST", "\(Self.togetherPath)/\(id)/leave", body: nil as EmptyBody?)
    }

    /// `POST /api/me/together/{id}/decline`.
    public func declineTogether(id: Int64) async throws {
        try await sendNoContent("POST", "\(Self.togetherPath)/\(id)/decline", body: nil as EmptyBody?)
    }

    /// `POST /api/me/together/{id}/invite`.
    public func inviteToTogether(id: Int64, users: [Int64]) async throws {
        try await sendNoContent("POST", "\(Self.togetherPath)/\(id)/invite", body: TogetherInviteBody(users: users))
    }

    /// `PUT /api/me/together/{id}/state`: offers `state`; the server keeps it when its `seq` is greater than its
    /// own, else answers 409 with its own, which comes back as `.stale`. A new `itemId` moves everyone on to that
    /// title; only a joined member may put a state.
    public func putTogetherState(id: Int64, state: TogetherState) async throws -> TogetherStateResult {
        if cacheOnly { throw ResponseCacheMiss() }
        // Not `send`: the body of a 409 is the answer, not an error text.
        let base = await base()
        var req = URLRequest(url: Self.url(base: base, path: "\(Self.togetherPath)/\(id)/state"))
        req.httpMethod = "PUT"
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try Self.encoder.encode(state)
        let (authorized, session) = try await authorize(req, active: base)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: authorized)
        } catch {
            throw APIError.transport(error)
        }
        struct Seq: Decodable { var seq: Int64 }
        if (response as? HTTPURLResponse)?.statusCode == 409, (try? Self.decoder.decode(Seq.self, from: data)) != nil,
           let current = try? Self.decoder.decode(TogetherState.self, from: data) {
            return .stale(current)
        }
        _ = try await check(response, for: authorized) { data }
        do {
            return .accepted(try Self.decoder.decode(TogetherState.self, from: data))
        } catch {
            throw APIError.decoding("PUT \(Self.togetherPath)/\(id)/state: \(error)")
        }
    }

    /// `POST /api/me/together/{id}/diag`: the voice's diagnostics (`TogetherVoiceDiag`); the server logs one line per
    /// report and takes one every few seconds (429 sooner).
    public func postTogetherDiag(id: Int64, _ diag: TogetherVoiceDiag) async throws {
        try await sendNoContent("POST", "\(Self.togetherPath)/\(id)/diag", body: diag)
    }

    /// `GET /api/me/together/clock`: the server's clock in milliseconds.
    public func togetherClock() async throws -> Int64 {
        let clock: TogetherClock = try await get(Self.togetherPath + "/clock")
        return clock.serverMs
    }

    /// One round trip to the server's clock, for `TogetherSync.estimateOffset`; `now` is this device's clock in
    /// milliseconds.
    public func sampleTogetherClock(now: () -> Int64 = { Int64((Date().timeIntervalSince1970 * 1000).rounded()) }) async throws -> ClockSample {
        let sent = now()
        let server = try await togetherClock()
        let received = now()
        return ClockSample(sentMs: sent, serverMs: server, recvMs: received)
    }
}
