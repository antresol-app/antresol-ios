import Foundation

// «Семья»: the server's `GET /api/items/{id}/family` and `POST
// /api/progress/{id}/adopt`, the calls the web makes. A kid is listed
// nobody; a server without them answers 404 (an empty list here).

extension APIClient {
    /// `GET /api/items/{id}/family`: the other profiles' places in the item,
    /// most recent first. An entry in a format this app does not know is left out.
    public func family(itemId: Int64) async throws -> [FamilyMember] {
        struct Answer: Decodable { var members: Lossy<FamilyMember>? }
        do {
            let answer: Answer = try await get("/api/items/\(itemId)/family")
            return answer.members?.values ?? []
        } catch APIError.notFound {
            return []
        }
    }

    /// `POST /api/progress/{itemId}/adopt`: the profile's unfinished place in
    /// the item becomes this profile's own (theirs is never written). 404:
    /// that profile is not in this one's family or has nothing there.
    public func adoptProgress(itemId: Int64, from userId: Int64) async throws {
        try await sendNoContent("POST", "/api/progress/\(itemId)/adopt", body: AdoptBody(userId: userId))
    }
}

extension APIClient {
    /// `GET /api/title/{kind}/{tmdbId}/family`: where the other profiles
    /// stopped in a movie or show the library does not have (the addons that
    /// play it know): each place has `itemId` 0 and the `addonId` that has it.
    /// An older core (404, 405), a title over the profile's limit (404) and a
    /// kid (nobody is listed) are an empty list.
    public func titleFamily(kind: String, tmdbId: Int64) async throws -> [FamilyMember] {
        struct Answer: Decodable { var members: Lossy<FamilyMember>? }
        guard let path = Self.titlePath(kind, tmdbId, "family") else { return [] }
        do {
            let answer: Answer = try await get(path)
            return answer.members?.values ?? []
        } catch let error as APIError {
            switch error {
            case .notFound, .server(status: 400, _), .server(status: 405, _): return []
            default: throw error
            }
        }
    }

    /// `POST /api/title/{kind}/{tmdbId}/adopt {userId, addonId}`: `userId`'s
    /// unfinished place in the title of addon `addonId` becomes this
    /// profile's own (the addon copies its record; theirs is never written).
    /// 404 when they have no place to continue from, 409 with the addon's own
    /// words when it refuses, 502 when it does not answer.
    public func adoptTitle(kind: String, tmdbId: Int64, userId: Int64, addonId: String) async throws {
        guard let path = Self.titlePath(kind, tmdbId, "adopt") else { throw APIError.notFound(nil) }
        try await sendNoContent("POST", path, body: AdoptTitleBody(userId: userId, addonId: addonId))
    }

    /// A title's path: a movie or a series by a TMDB id, nothing else reaches a URL.
    static func titlePath(_ kind: String, _ tmdbId: Int64, _ rest: String) -> String? {
        guard kind == "movie" || kind == "series", tmdbId > 0 else { return nil }
        return "/api/title/\(kind)/\(tmdbId)/\(rest)"
    }

    /// Takes the member's place of `start` as this profile's own, when it has
    /// one. A member with no place to continue from any more (404: they
    /// finished it, or went elsewhere) is no error: the run goes on from this
    /// profile's own record. An addon's refusal (409) or silence (502) is.
    public func takePlace(of start: OnlineStart) async throws {
        guard let userId = start.adoptFrom else { return }
        do {
            try await adoptTitle(kind: start.target.kind, tmdbId: start.target.tmdbId, userId: userId, addonId: start.addonId)
        } catch APIError.notFound {
            return
        }
    }
}

struct AdoptTitleBody: Encodable, Sendable {
    var userId: Int64
    var addonId: String
}

struct AdoptBody: Encodable, Sendable {
    var userId: Int64
}
