import Foundation
import Synchronization

/// A body for requests that send none (`send(_:_:body: nil as EmptyBody?)`).
public struct EmptyBody: Codable, Sendable {}

extension URLSession {
    /// No cookies, no credential storage, no cache: for foreign hosts
    /// (TMDB, Cover Art Archive) and server probes.
    public static let ephemeralNoCredentials: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.urlCredentialStorage = nil
        config.urlCache = nil
        return URLSession(configuration: config)
    }()

    /// The server session: no cookies (a stale `vault_session` cookie would
    /// beat a valid Bearer token, because the server checks the cookie first),
    /// and a 100 MB disk cache for images (JSON requests bypass it).
    public static let vault: URLSession = {
        let config = URLSessionConfiguration.default
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.urlCredentialStorage = nil
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?.appending(path: "VaultHTTP")
        config.urlCache = URLCache(memoryCapacity: 20 << 20, diskCapacity: 100 << 20, directory: caches)
        config.requestCachePolicy = .useProtocolCachePolicy
        return URLSession(configuration: config)
    }()
}

/// The Vault API client. A client carries one token; a new sign-in makes a
/// new client. `Authorization: Bearer` goes only to this server's own
/// addresses (the active one or any other in the resolver's list: same
/// scheme, host and port), and to none of the plain-http ones while the
/// resolver is `lost` (`authorize`); any other URL is fetched through the
/// credential-less session.
public final class APIClient: Sendable {
    public let resolver: AddressResolver
    public let clock: ServerClock?
    private let token: String?
    let session: URLSession
    let plainSession: URLSession
    /// Names this client in the caches of what it fetched (covers, scrub
    /// sheets). Never an object's address: once a client is freed, a new one
    /// can get the same address, and with it the old server's pictures.
    public let cacheID = UUID().uuidString
    /// Where this client keeps the answers of the main screens (`ResponseCache`):
    /// the cache and this profile's partition; nil keeps nothing.
    public let answers: (cache: ResponseCache, partition: String)?
    /// Answers GETs from `answers` only, never asking the network (`cachedReads`).
    let cacheOnly: Bool

    /// A client without a token keeps nothing (`answers` is dropped).
    public convenience init(resolver: AddressResolver, token: String?, session: URLSession = .vault,
                            plainSession: URLSession = .ephemeralNoCredentials, clock: ServerClock? = nil,
                            answers: (cache: ResponseCache, partition: String)? = nil) {
        self.init(resolver: resolver, token: token, session: session, plainSession: plainSession, clock: clock,
                  answers: token == nil ? nil : answers, cacheOnly: false)
    }

    private init(resolver: AddressResolver, token: String?, session: URLSession, plainSession: URLSession,
                 clock: ServerClock?, answers: (cache: ResponseCache, partition: String)?, cacheOnly: Bool) {
        self.resolver = resolver
        self.token = token
        self.session = session
        self.plainSession = plainSession
        self.clock = clock
        self.answers = answers
        self.cacheOnly = cacheOnly
    }

    /// The same endpoints answered from this profile's kept answers only:
    /// a screen runs its usual fetch on it to show the last answer at once
    /// (a miss throws `ResponseCacheMiss`; nothing goes to the network).
    /// nil when this client keeps nothing.
    public func cachedReads() -> APIClient? {
        guard answers != nil, !cacheOnly else { return nil }
        return APIClient(resolver: resolver, token: token, session: session, plainSession: plainSession, clock: clock,
                         answers: answers, cacheOnly: true)
    }

    /// Forgets this profile's kept answers (a write changed what they show).
    public func forgetAnswers() async {
        guard let answers else { return }
        await answers.cache.invalidate(answers.partition)
    }

    /// Whether this client signs its requests.
    public var hasToken: Bool { token != nil }

    /// Drops what the session cached on disk (covers, pages: authorised
    /// responses): a profile that signed out leaves none on the device.
    /// Its kept JSON answers go too (`ResponseCache`); the returned task ends once they are deleted.
    @discardableResult
    public func removeCachedResponses() -> Task<Void, Never> {
        session.configuration.urlCache?.removeAllCachedResponses()
        return Task { await forgetAnswers() }
    }

    public static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .custom { date, encoder in
            var c = encoder.singleValueContainer()
            try c.encode(RFC3339.string(from: date))
        }
        return e
    }()

    public static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { decoder in
            let c = try decoder.singleValueContainer()
            let s = try c.decode(String.self)
            guard let date = RFC3339.date(from: s) else {
                throw DecodingError.dataCorruptedError(in: c, debugDescription: "not an RFC 3339 time: \(s)")
            }
            return date
        }
        return d
    }()

    // MARK: URLs

    /// `path` (with its leading slash) on the active address.
    public func url(_ path: String, query: [URLQueryItem] = []) async -> URL {
        Self.url(base: await resolver.ready(), path: path, query: query)
    }

    static func url(base: URL, path: String, query: [URLQueryItem] = []) -> URL {
        var c = URLComponents(url: base, resolvingAgainstBaseURL: false)!
        let basePath = c.path.hasSuffix("/") ? String(c.path.dropLast()) : c.path
        c.path = basePath + (path.hasPrefix("/") ? path : "/" + path)
        c.queryItems = query.isEmpty ? nil : query
        // URLComponents leaves «+» and «;» as they are; the server reads «+» as a
        // space and drops a parameter with a «;» in it
        c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
            .replacingOccurrences(of: ";", with: "%3B")
        return c.url!
    }

    /// Same scheme, host and port (default ports filled in).
    static func sameOrigin(_ a: URL, _ b: URL) -> Bool {
        func port(_ u: URL) -> Int? { u.port ?? (u.scheme?.lowercased() == "https" ? 443 : u.scheme?.lowercased() == "http" ? 80 : nil) }
        return a.scheme?.lowercased() == b.scheme?.lowercased()
            && a.host()?.lowercased() == b.host()?.lowercased()
            && port(a) == port(b)
    }

    // MARK: requests

    /// A cacheable answer (`ResponseCache.cacheable`) is kept once it decodes;
    /// on a `cachedReads` client it comes from the cache alone.
    public func get<T: Decodable>(_ path: String, query: [URLQueryItem] = []) async throws -> T {
        guard let answers, ResponseCache.cacheable(path) else {
            if cacheOnly { throw ResponseCacheMiss() }
            let (data, _) = try await request("GET", path, query: query, body: nil)
            return try decode(data)
        }
        let key = ResponseCache.key(path: path, query: query, language: Self.language)
        if cacheOnly {
            // an answer of an older build that no longer decodes is a miss
            guard let data = await answers.cache.read(key, in: answers.partition),
                  let value = try? Self.decoder.decode(T.self, from: data) else { throw ResponseCacheMiss() }
            return value
        }
        let stamp = await answers.cache.stamp(answers.partition)
        let (data, _) = try await request("GET", path, query: query, body: nil)
        let value: T = try decode(data)
        await answers.cache.write(data, for: key, in: answers.partition, stamp: stamp)
        return value
    }

    public func send<B: Encodable, T: Decodable>(_ method: String, _ path: String, body: B?) async throws -> T {
        let (data, _) = try await request(method, path, body: try body.map(encode))
        return try decode(data)
    }

    public func sendNoContent<B: Encodable>(_ method: String, _ path: String, body: B?) async throws {
        _ = try await request(method, path, body: try body.map(encode))
    }

    /// Like `send`, but an empty answer (a 204, or the demo's writes) is nil.
    public func sendOptional<B: Encodable, T: Decodable>(_ method: String, _ path: String, body: B?) async throws -> T? {
        let (data, _) = try await request(method, path, body: try body.map(encode))
        guard !data.isEmpty else { return nil }
        return try decode(data) as T
    }

    /// The interface language («ru», «en») sent to the server as
    /// `Accept-Language`, so its own texts (shelves, errors, statuses) and
    /// live TMDB lookups come in it; set once at launch by the app (nil: none).
    public static var language: String? {
        get { languageBox.withLock { $0 } }
        set { languageBox.withLock { $0 = newValue } }
    }
    /// Written when the language changes, read by every request on any thread.
    private static let languageBox = Mutex<String?>(nil)

    /// Raw bytes (images, files). Bearer only when `url` is one of the
    /// server's addresses.
    public func data(from url: URL) async throws -> (Data, HTTPURLResponse) {
        var req = URLRequest(url: url)
        req.cachePolicy = .useProtocolCachePolicy
        return try await perform(req)
    }

    private func request(_ method: String, _ path: String, query: [URLQueryItem] = [], body: Data?) async throws -> (Data, HTTPURLResponse) {
        if cacheOnly { throw ResponseCacheMiss() }
        guard let answers, let change = ResponseCache.change(method: method, path: path) else {
            return try await transmit(method, path, query: query, body: body)
        }
        // a write forgets the kept answers it can change (`ResponseCache.change`): a mark or a place in
        // one item forgets Главная and what shows that item, not the rest; an answer asked before it and
        // covered by it is not kept when it lands
        do {
            let answer = try await transmit(method, path, query: query, body: body)
            await answers.cache.invalidate(change, in: answers.partition)
            return answer
        } catch {
            // it may have reached the server (a reset, a 5xx): forget all the same; not when there was no network
            // or the server refused it (4xx): what is kept is still the server's, and offline the progress
            // queue's failed retries must not empty Главная (a timed-out write is retried; its success forgets)
            if !Self.leftNothingChanged(error) { await answers.cache.invalidate(change, in: answers.partition) }
            throw error
        }
    }

    /// A write that failed without changing anything on the server.
    static func leftNothingChanged(_ error: Error) -> Bool {
        guard let api = error as? APIError else { return false }
        switch api {
        case .offline, .unauthorized, .forbidden, .notFound, .tooMany: return true
        case .server(let status, _): return (400..<500).contains(status)
        case .decoding: return false
        }
    }

    private func transmit(_ method: String, _ path: String, query: [URLQueryItem], body: Data?) async throws -> (Data, HTTPURLResponse) {
        // One read of the active address for both the URL and the token: the
        // resolver can switch between two reads (a refresh resumes from its
        // probes), and a request built for one address and checked against
        // the other would go out unsigned and come back 401.
        // While a refresh is choosing the address, the request waits for it.
        let base = await base()
        var req = URLRequest(url: Self.url(base: base, path: path, query: query))
        req.httpMethod = method
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return try await perform(req, active: base)
    }

    /// Adds the token for the server's addresses only, sends, maps errors.
    /// `active` is the address the URL was built from, when it was.
    func perform(_ request: URLRequest, active: URL? = nil) async throws -> (Data, HTTPURLResponse) {
        if cacheOnly { throw ResponseCacheMiss() }
        let (req, session) = try await authorize(request, active: active)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: req)
        } catch {
            throw APIError.transport(error)
        }
        return (data, try await check(response, for: req) { data })
    }

    /// The address to build a request on. A signed one asks the addresses again when none answered last time.
    func base() async -> URL {
        hasToken ? await resolver.readyToSign() : await resolver.ready()
    }

    /// The request with the token and the session to send it on. The token
    /// goes to `active` (the address the URL was built from, when the caller
    /// read one) and to every address in the resolver's list, so a URL built
    /// on home and sent after a refresh moved to away (or back) is still
    /// signed, whichever way the caller built it (`url(_:)` then
    /// `data(from:)`, an image ref, a download).
    /// While no address answers with this server's id, a plain-http one may
    /// be a stranger's (the same private IP on another network): nothing is
    /// sent there, the request throws `.offline`.
    func authorize(_ request: URLRequest, active: URL? = nil) async throws -> (URLRequest, URLSession) {
        var req = request
        req.httpShouldHandleCookies = false
        req.setValue(nil, forHTTPHeaderField: "Authorization")
        let onActive = req.url.flatMap { url in active.map { Self.sameOrigin(url, $0) } } ?? false
        let isServer = onActive ? true : await isServer(req.url)
        if isServer, let token {
            guard let url = req.url, await resolver.mayCarryToken(url, asked: onActive) else { throw APIError.offline }
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if isServer, let language = Self.language, req.value(forHTTPHeaderField: "Accept-Language") == nil {
            req.setValue(language, forHTTPHeaderField: "Accept-Language")
        }
        if isServer {
            req.setValue(Self.capabilities, forHTTPHeaderField: "X-Vault-Caps")
        }
        return (req, isServer ? session : plainSession)
    }

    /// What this app understands beyond the first App Store build, which the
    /// server keeps from that build: `external-audio` — the audio files
    /// beside a video (index 2000+, their studio, src and «Очищено»).
    static let capabilities = "external-audio"

    /// Sends a credential-less request (the health probe) and maps errors.
    static func send(_ req: URLRequest, on session: URLSession) async throws -> (Data, HTTPURLResponse) {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: req)
        } catch {
            throw APIError.transport(error)
        }
        return (data, try await APIError.check(response) { data })
    }

    /// Whether `url` is on one of this server's addresses (the active one
    /// included), read in one actor hop.
    func isServer(_ url: URL?) async -> Bool {
        guard let url else { return false }
        let (active, all) = await resolver.snapshot()
        return Self.sameOrigin(url, active) || all.contains { Self.sameOrigin(url, $0) }
    }

    /// Whether the media key may go into `url`: the rule of `authorize`.
    func mayCarryKey(_ url: URL) async -> Bool {
        guard await isServer(url) else { return true }
        return await resolver.mayCarryToken(url, asked: false)
    }

    /// `APIError.check` for a request this client sent. A 401 on a request
    /// that went out without the token, while the client has one, says
    /// nothing about the token (it never reached the server): it maps to
    /// `.server(401)`, never `.unauthorized`, which signs the profile out.
    /// A client without a token (sign-in) keeps `.unauthorized`.
    func check(_ response: URLResponse, for req: URLRequest, body: () async throws -> Data) async throws -> HTTPURLResponse {
        do {
            return try await APIError.check(response, body: body)
        } catch APIError.unauthorized(let message) where token != nil && req.value(forHTTPHeaderField: "Authorization") == nil {
            throw APIError.server(status: 401, message: message)
        }
    }

    private func encode<B: Encodable>(_ body: B) throws -> Data {
        try Self.encoder.encode(body)
    }

    private func decode<T: Decodable>(_ data: Data) throws -> T {
        do {
            return try Self.decoder.decode(T.self, from: data)
        } catch {
            throw APIError.decoding(String(describing: error))
        }
    }
}
