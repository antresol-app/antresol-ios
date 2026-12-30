import Foundation

/// A failed API call. `message` values are the server's `error` string
/// (already human-readable); VaultUI shows `message ?? L10n.genericError`.
public enum APIError: Error, Equatable, Sendable {
    /// 401: no session, or the token was revoked.
    case unauthorized(String?)
    /// 403. `remotePasswordless` comes from `X-Vault-Error: remote-passwordless`:
    /// a passwordless profile used from outside the home network.
    case forbidden(String?, remotePasswordless: Bool)
    case notFound(String?)
    /// 429, with `Retry-After` in seconds when the server sent it.
    case tooMany(String?, retryAfter: TimeInterval?)
    /// The server could not be reached.
    case offline
    case server(status: Int, message: String?)
    case decoding(String)

    /// The server's own message, when it sent one.
    public var message: String? {
        switch self {
        case .unauthorized(let m), .forbidden(let m, _), .notFound(let m), .tooMany(let m, _), .server(_, let m): m
        case .offline, .decoding: nil
        }
    }

    /// URLError codes that mean "the server is not reachable": no route,
    /// no answer, or the device may not use the network right now (cellular
    /// data off for the app, roaming off, a call on a network without
    /// simultaneous data). `secureConnectionFailed` is mostly a captive portal
    /// in front of an https address.
    static let offlineCodes: Set<URLError.Code> = [
        .notConnectedToInternet, .cannotConnectToHost, .cannotFindHost, .timedOut, .networkConnectionLost, .dnsLookupFailed,
        .internationalRoamingOff, .callIsActive, .dataNotAllowed, .cannotLoadFromNetwork, .secureConnectionFailed,
    ]

    /// The one transport classifier, used by every request path (API calls,
    /// downloads, subtitles, the playlist waiter, the events stream): a
    /// URLError that means "not reachable" becomes `.offline`; anything else
    /// is passed through unchanged.
    public static func transport(_ error: Error) -> Error {
        if let url = error as? URLError, offlineCodes.contains(url.code) { return APIError.offline }
        return error
    }

    /// Checks a response: the HTTP response for a 2xx; otherwise throws the
    /// mapped error, with the server's message read from `body`.
    static func check(_ response: URLResponse, body: () async throws -> Data) async throws -> HTTPURLResponse {
        guard let http = response as? HTTPURLResponse else { throw APIError.server(status: 0, message: nil) }
        guard (200..<300).contains(http.statusCode) else {
            throw APIError.from(status: http.statusCode, headers: http, body: (try? await body()) ?? Data())
        }
        return http
    }

    /// At most 64 KB of an error body from a byte stream.
    static func errorBody<S: AsyncSequence>(_ bytes: S) async throws -> Data where S.Element == UInt8 {
        var body = Data()
        for try await b in bytes {
            body.append(b)
            if body.count >= 64 << 10 { break }
        }
        return body
    }

    /// Maps a non-2xx response.
    static func from(status: Int, headers: HTTPURLResponse, body: Data) -> APIError {
        let message = (try? JSONDecoder().decode(ErrorBody.self, from: body))?.error
        switch status {
        case 401:
            return .unauthorized(message)
        case 403:
            let tag = headers.value(forHTTPHeaderField: "X-Vault-Error")
            return .forbidden(message, remotePasswordless: tag == "remote-passwordless")
        case 404:
            return .notFound(message)
        case 429:
            let retry = headers.value(forHTTPHeaderField: "Retry-After").flatMap { TimeInterval($0.trimmingCharacters(in: .whitespaces)) }
            return .tooMany(message, retryAfter: retry)
        default:
            return .server(status: status, message: message)
        }
    }

    private struct ErrorBody: Decodable { var error: String }
}
