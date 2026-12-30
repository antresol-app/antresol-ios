import Foundation

/// How a track reaches the player.
public enum AudioSourceKind: Sendable, Hashable {
    /// The file itself, with Range: the player seeks inside it and knows its length.
    case direct
    /// A transcode (no Range, no length): it starts where `t` says and seeks
    /// by asking again; the length comes from the API.
    case transcoded
}

/// Decides direct vs transcoded (web engine.ts detectTranscode, done
/// before loading instead of after).
public enum AudioSource {
    /// A CUE slice is always cut by the server; a lossless file away from
    /// home is cut down to «Музыка вне дома»; otherwise the Range probe's
    /// `X-Vault-Transcode: 1` says so.
    public static func kind(for track: TrackDTO, remote: Bool, probeHeaders: [String: String]?) -> AudioSourceKind {
        if track.cue || (remote && track.lossless) { return .transcoded }
        if let probeHeaders, isTranscode(probeHeaders) { return .transcoded }
        return .direct
    }

    /// Only a track the rules above leave open needs the probe.
    public static func needsProbe(_ track: TrackDTO, remote: Bool) -> Bool {
        !(track.cue || (remote && track.lossless))
    }

    public static func isTranscode(_ headers: [String: String]) -> Bool {
        value("X-Vault-Transcode", in: headers) == "1"
    }

    /// `GET url` with `Range: bytes=0-1` (the URL carries `mk`, so no
    /// Bearer and no cookies): the status and headers; the body is not read.
    public static func probe(_ url: URL, session: URLSession) async -> ProbeResult {
        var req = URLRequest(url: url)
        req.setValue("bytes=0-1", forHTTPHeaderField: "Range")
        req.httpShouldHandleCookies = false
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.timeoutInterval = 15
        do {
            let (bytes, response) = try await session.bytes(for: req)
            bytes.task.cancel() // a transcode would stream on: only the headers matter
            guard let http = response as? HTTPURLResponse else { return .answer(status: 0, headers: [:]) }
            var headers: [String: String] = [:]
            for (k, v) in http.allHeaderFields {
                if let k = k as? String, let v = v as? String { headers[k] = v }
            }
            return .answer(status: http.statusCode, headers: headers)
        } catch {
            return .unreachable
        }
    }

    static func value(_ name: String, in headers: [String: String]) -> String? {
        headers.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value.trimmingCharacters(in: .whitespaces)
    }
}

/// The answer to a Range probe. Only a 2xx answer says how the server
/// serves the file: a busy server (503) drops the transcode headers before
/// it answers, so anything else leaves the question open.
public enum ProbeResult: Sendable, Equatable {
    case answer(status: Int, headers: [String: String])
    /// No answer (offline, timeout).
    case unreachable

    public var status: Int? {
        if case .answer(let s, _) = self { return s }
        return nil
    }

    public var headers: [String: String] {
        if case .answer(_, let h) = self { return h }
        return [:]
    }

    /// A 2xx answer: its headers decide direct vs transcoded.
    public var isDefinitive: Bool { status.map { (200..<300).contains($0) } ?? false }

    /// Worth asking again later: no answer, 408, 429 or 5xx.
    public var isTransient: Bool {
        guard let status else { return true }
        return status == 0 || status == 408 || status == 429 || status >= 500
    }

    /// `Retry-After` in seconds, when the server sent it.
    public var retryAfter: TimeInterval? {
        AudioSource.value("Retry-After", in: headers).flatMap(TimeInterval.init)
    }

    /// 401, or 403 (with the remote-passwordless tag): the app must react.
    public var authError: APIError? {
        switch status {
        case 401?: .unauthorized(nil)
        case 403?: .forbidden(nil, remotePasswordless: AudioSource.value("X-Vault-Error", in: headers) == "remote-passwordless")
        default: nil
        }
    }
}
