import Foundation

/// A TV's setup QR code (its first screen, before it knows a server):
/// `http://<tv private ip>:<port>/setup?n=<nonce>&v=1`. This device posts its own server
/// there; the TV checks and saves it, starts QR sign-in and answers with the code, which
/// this device then approves on its own server.
public struct TVSetupLink: Equatable, Sendable {
    /// `http://<ip>:<port>/setup` (no query).
    public var endpoint: URL
    public var nonce: String

    public init(endpoint: URL, nonce: String) {
        self.endpoint = endpoint
        self.nonce = nonce
    }

    /// The protocol version this app speaks (`v`).
    public static let version = "1"

    /// Accepts only plain http to a private, link-local or loopback IP literal with an
    /// explicit port, path `/setup`, a non-empty `n` and `v=1` (or no `v`); nil for
    /// anything else (a public host would be a phishing QR).
    public static func parse(_ text: String) -> TVSetupLink? {
        guard let c = URLComponents(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              c.scheme?.lowercased() == "http",
              let host = c.host, LocalAddress.isPrivate(host),
              let port = c.port, port > 0,
              c.path == "/setup" || c.path == "/setup/"
        else { return nil }
        let items = c.queryItems ?? []
        guard let n = items.first(where: { $0.name == "n" })?.value, !n.isEmpty, n.count <= 64 else { return nil }
        if let v = items.first(where: { $0.name == "v" })?.value, v != version { return nil }
        var base = URLComponents()
        base.scheme = "http"
        base.host = host
        base.port = port
        base.path = "/setup"
        guard let endpoint = base.url else { return nil }
        return TVSetupLink(endpoint: endpoint, nonce: n)
    }

    /// «192.168.1.50» for the confirm card.
    public var tvAddress: String { endpoint.host() ?? endpoint.absoluteString }
}

/// What a TV's QR code is: its sign-in code on a server, or its setup endpoint.
public enum TVLink: Equatable, Sendable {
    case pair(PairingLink)
    case setup(TVSetupLink)

    public static func parse(_ text: String) -> TVLink? {
        if let setup = TVSetupLink.parse(text) { return .setup(setup) }
        if let pair = PairingLink.parse(text) { return .pair(pair) }
        return nil
    }
}

/// Home-network addresses: private IPv4 (10/8, 172.16/12, 192.168/16), link-local
/// (169.254/16, fe80::/10), unique-local IPv6 (fc00::/7) and loopback; IP literals only.
public enum LocalAddress {
    public static func isPrivate(_ host: String) -> Bool {
        var text = host.lowercased()
        if text.hasPrefix("[") && text.hasSuffix("]") { text = String(text.dropFirst().dropLast()) }
        if let zone = text.firstIndex(of: "%") { text = String(text[..<zone]) }
        if text.hasPrefix("::ffff:") { text = String(text.dropFirst(7)) }
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        if parts.count == 4 {
            let octets = parts.compactMap { p -> UInt8? in p.count <= 3 && p.allSatisfy(\.isASCII) ? UInt8(p) : nil }
            guard octets.count == 4 else { return false }
            switch (octets[0], octets[1]) {
            case (10, _), (127, _), (172, 16...31), (192, 168), (169, 254): return true
            default: return false
            }
        }
        guard text.contains(":") else { return false }
        if text == "::1" { return true }
        guard let head = text.split(separator: ":", omittingEmptySubsequences: false).first,
              !head.isEmpty, head.count <= 4, let value = UInt16(head, radix: 16) else { return false }
        return value & 0xFE00 == 0xFC00 || value & 0xFFC0 == 0xFE80
    }
}

/// `200` of `POST /setup`: the TV shows sign-in code `code` of server `sid`.
public struct TVSetupAnswer: Codable, Equatable, Sendable {
    public var code: String
    public var sid: String
    public var server: String
    public var device: String

    public init(code: String, sid: String, server: String, device: String) {
        self.code = code
        self.sid = sid
        self.server = server
        self.device = device
    }
}

/// A refused `POST /setup`: the status and the `error` code (`expired_nonce`,
/// `not_antresol`, `unreachable`, `server_mismatch`, `rate_limited`, `bad_request`).
public struct TVSetupError: Error, Equatable, Sendable {
    public var status: Int
    public var code: String
    /// The TV's own text when it sent one (Apple TV does; others may not).
    public var message: String?

    public init(status: Int, code: String, message: String? = nil) {
        self.status = status
        self.code = code
        self.message = message
    }
}

/// The phone's side of TV setup: one JSON request to the TV's endpoint, no credentials
/// (the TV is not the server; nothing of the session goes to it).
public enum TVSetupClient {
    private struct Body: Encodable {
        var n: String
        var server: String
        var serverId: String
    }

    private struct ErrorBody: Decodable {
        var error: String?
        var message: String?
    }

    /// The request `send` makes.
    public static func request(_ link: TVSetupLink, server: URL, serverId: String, language: String) throws -> URLRequest {
        var request = URLRequest(url: link.endpoint, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(language, forHTTPHeaderField: "Accept-Language")
        request.httpBody = try JSONEncoder().encode(Body(n: link.nonce, server: server.absoluteString, serverId: serverId))
        return request
    }

    /// Reads the TV's answer.
    public static func answer(data: Data, status: Int) throws -> TVSetupAnswer {
        if status == 200, let answer = try? JSONDecoder().decode(TVSetupAnswer.self, from: data),
           PairingCode.normalize(answer.code) != nil {
            return answer
        }
        let body = try? JSONDecoder().decode(ErrorBody.self, from: data)
        throw TVSetupError(status: status, code: body?.error ?? "", message: body?.message.flatMap { $0.isEmpty ? nil : $0 })
    }

    /// Asks the TV behind `link` to use `server` (whose id is `serverId`).
    public static func send(_ link: TVSetupLink, server: URL, serverId: String, language: String,
                            session: URLSession = .ephemeralNoCredentials) async throws -> TVSetupAnswer {
        let (data, response) = try await session.data(for: try request(link, server: server, serverId: serverId, language: language))
        return try answer(data: data, status: (response as? HTTPURLResponse)?.statusCode ?? 0)
    }
}
