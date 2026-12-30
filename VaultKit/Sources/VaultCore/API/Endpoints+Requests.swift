import Foundation

// The kid profile's «Попросить»: the server's `/api/requests…`, the same
// calls the web makes (`GET /api/requests/search`, `POST /api/requests`,
// `GET /api/requests/mine`). Only a kid's profile gets answers, and only
// while requests are open on the server (`canRequest` of `GET /api/me`).

extension APIClient {
    /// `GET /api/requests/search?q=&kind=`: what a kid may see and ask for,
    /// each with where its request stands. A result in a format this app
    /// does not know is left out.
    public func requestSearch(_ query: String, kind: RequestSearchKind) async throws -> [KidCandidate] {
        let list: Lossy<KidCandidate> = try await get("/api/requests/search",
                                                        query: [URLQueryItem(name: "q", value: query), URLQueryItem(name: "kind", value: kind.rawValue)])
        return list.values
    }

    /// `POST /api/requests`: the kid's request of the title, made once
    /// (asking again returns it). 403 with the server's words: the title is
    /// above the profile's age limit.
    public func askRequest(_ ask: KidRequestAsk) async throws -> KidRequest {
        try await send("POST", "/api/requests", body: ask)
    }

    /// `GET /api/requests/mine`: the profile's requests, newest first.
    public func myRequests() async throws -> [KidRequest] {
        let list: Lossy<KidRequest> = try await get("/api/requests/mine")
        return list.values
    }
}
