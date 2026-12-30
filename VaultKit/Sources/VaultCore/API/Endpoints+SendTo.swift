import Foundation

// «Продолжить на TV»: the calls the phone makes to hand the place it is watching to a TV of the house.
// A server without the feature answers 404 to the list (no targets, no button); the send itself is only
// reached from a list that had a target.

extension APIClient {
    /// `GET /api/sendto/targets`: the TVs this profile may send to, in the server's order (the one it sent to
    /// last first, then the one on most recently). An entry in a format this app does not know is left out,
    /// a server without the call (404) has none.
    public func targets() async throws -> [SendTarget] {
        struct Answer: Decodable { var targets: Lossy<SendTarget>? }
        do {
            let answer: Answer = try await get("/api/sendto/targets")
            return answer.targets?.values ?? []
        } catch APIError.notFound {
            return []
        }
    }

    /// `POST /api/sendto`: sends a place to a TV, which shows an offer for 30 minutes. A TV whose profile may
    /// not play it is refused at once: `APIError.forbidden` carries the server's text («На «Проектор» нельзя: …»).
    /// Other refusals carry theirs too: 404 (the TV is gone), 503 (the title service is down).
    public func send(_ body: SendBody) async throws -> SendResult {
        try await send("POST", "/api/sendto", body: body)
    }
}
