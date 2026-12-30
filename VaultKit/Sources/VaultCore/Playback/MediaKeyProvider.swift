import Foundation

/// The media key of one signed-in client. AVPlayer and AirPlay receivers
/// cannot send `Authorization`, so media URLs carry `mk` instead (accepted
/// only on GET of /api/stream, /api/hls, /api/audio and track streams).
/// The key is never logged.
public actor MediaKeyProvider {
    /// A key with less than this left is replaced.
    public static let refreshMargin: TimeInterval = 3600

    private let api: APIClient
    private var current: MediaKey?
    private var inFlight: Task<MediaKey, Error>?

    public init(api: APIClient) {
        self.api = api
    }

    /// A key with at least an hour left. Concurrent callers share one request.
    public func key() async throws -> String {
        if let current, await isFresh(current) { return current.key }
        if let inFlight { return try await inFlight.value.key }
        let api = api
        let task = Task { try await api.mediaKey() }
        inFlight = task
        defer { inFlight = nil }
        let fresh = try await task.value
        current = fresh
        return fresh.key
    }

    /// `url` with `mk=<key>`; other query items are kept, an old `mk` is replaced.
    /// Throws `.offline` for an address that may not be the server's now (`APIClient.authorize`).
    public func keyed(_ url: URL) async throws -> URL {
        guard await api.mayCarryKey(url) else { throw APIError.offline }
        let key = try await key()
        guard var c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        var items = (c.queryItems ?? []).filter { $0.name != "mk" }
        items.append(URLQueryItem(name: "mk", value: key))
        c.queryItems = items
        // `+` is legal in a query but a server reads it as a space.
        c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return c.url ?? url
    }

    /// `expiresAt` is server time: compare it with the server's now.
    private func isFresh(_ key: MediaKey) async -> Bool {
        let now = await api.clock?.serverTime(for: Date()) ?? Date()
        return key.expiresAt.timeIntervalSince(now) >= Self.refreshMargin
    }
}
