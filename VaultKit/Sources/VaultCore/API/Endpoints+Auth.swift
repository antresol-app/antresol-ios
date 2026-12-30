import Foundation

extension APIClient {
    /// `GET /api/health` at a given address (not necessarily the active one),
    /// without credentials. Returns the server's `Date` header for the clock.
    public func health(at base: URL) async throws -> (Health, serverDate: Date?) {
        try await Self.health(at: base, session: plainSession)
    }

    public static func health(at base: URL, session: URLSession, timeout: TimeInterval = 10) async throws -> (Health, serverDate: Date?) {
        var req = URLRequest(url: url(base: base, path: "/api/health"))
        req.timeoutInterval = timeout
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.httpShouldHandleCookies = false
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await send(req, on: session)
        do {
            let health = try decoder.decode(Health.self, from: data)
            return (health, response.value(forHTTPHeaderField: "Date").flatMap(httpDate))
        } catch {
            throw APIError.decoding(String(describing: error))
        }
    }

    public func setup() async throws -> SetupInfo {
        try await get("/api/setup")
    }

    public func profiles() async throws -> [ProfileSummary] {
        try await get("/api/profiles")
    }

    /// Signs this device in to a profile. A nil password for passwordless
    /// profiles (at home only).
    public func issueToken(userId: Int64, password: String?, device: DeviceInfo) async throws -> TokenResponse {
        try await send("POST", "/api/auth/token", body: TokenRequest(userId: userId, password: password, device: device))
    }

    /// `PATCH /api/me/device {"platform"}`: tells the server what this token's app runs on (the sign-in
    /// says it itself; this is for a token signed in before the app did). Answers whether the server took
    /// it: a server without the call (404 or 405) answers false, silently. Any other failure throws.
    @discardableResult
    public func reportPlatform(_ platform: String) async throws -> Bool {
        do {
            try await sendNoContent("PATCH", "/api/me/device", body: PlatformBody(platform: platform))
            return true
        } catch APIError.notFound {
            return false
        } catch APIError.server(status: 405, _) {
            return false
        }
    }

    /// Revokes this client's token on the server.
    public func logout() async throws {
        try await sendNoContent("POST", "/api/logout", body: nil as EmptyBody?)
    }

    public func me() async throws -> Me {
        try await get("/api/me")
    }

    /// RFC 1123 (`Sun, 25 Oct 2026 19:30:00 GMT`), the HTTP `Date` header.
    static func httpDate(_ s: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "GMT")
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return f.date(from: s)
    }
}

struct PlatformBody: Encodable, Sendable {
    var platform: String
}
