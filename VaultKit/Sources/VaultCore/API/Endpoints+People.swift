import Foundation

// A cast member's public page: the server knows where it is, the app opens it.

extension APIClient {
    /// `GET /api/people/{id}` (`CastMember.id`): the person's page on the web. A kid is refused (403);
    /// only a web address is taken.
    public func personPage(id: Int64) async throws -> URL {
        struct Answer: Decodable { var url: String }
        let answer: Answer = try await get("/api/people/\(id)")
        guard let url = URL(string: answer.url), ["http", "https"].contains(url.scheme?.lowercased() ?? "") else {
            throw APIError.notFound(nil)
        }
        return url
    }
}
