import Foundation

/// One server-sent event of `GET /api/events` (`library.updated`, …).
/// `data` is the frame's JSON as sent.
public struct ServerEvent: Sendable, Equatable {
    public var type: String
    public var data: Data

    public init(type: String, data: Data) {
        self.type = type
        self.data = data
    }
}

/// The `text/event-stream` line protocol: `event:` and `data:` fields until
/// a blank line; `:` lines are comments (`: ping`); several `data:` lines are
/// joined with "\n".
public struct EventParser: Sendable {
    private var type = ""
    private var data: [String] = []

    public init() {}

    public mutating func feed(line: String) -> ServerEvent? {
        if line.isEmpty {
            defer { type = ""; data = [] }
            guard !data.isEmpty else { return nil }
            return ServerEvent(type: type.isEmpty ? "message" : type, data: Data(data.joined(separator: "\n").utf8))
        }
        if line.hasPrefix(":") { return nil }
        let field: Substring
        var value: Substring
        if let colon = line.firstIndex(of: ":") {
            field = line[..<colon]
            value = line[line.index(after: colon)...]
            if value.hasPrefix(" ") { value = value.dropFirst() }
        } else {
            field = Substring(line)
            value = ""
        }
        switch field {
        case "event": type = String(value)
        case "data": data.append(String(value))
        default: break // id, retry: not needed
        }
        return nil
    }
}

public enum EventStream {
    /// Events from an open stream. It finishes when the server closes the
    /// stream and throws when the connection fails mid-stream (the caller
    /// logs it and reconnects). The bytes are split into lines here, not with
    /// `AsyncBytes.lines`, which drops the blank lines that end a frame.
    public static func parse(_ bytes: URLSession.AsyncBytes) -> AsyncThrowingStream<ServerEvent, Error> {
        parse(bytes: bytes)
    }

    static func parse<S: AsyncSequence & Sendable>(bytes: S) -> AsyncThrowingStream<ServerEvent, Error> where S.Element == UInt8 {
        AsyncThrowingStream { continuation in
            let task = Task {
                var parser = EventParser()
                var line: [UInt8] = []
                func emit() {
                    if line.last == 0x0D { line.removeLast() }
                    if let event = parser.feed(line: String(decoding: line, as: UTF8.self)) { continuation.yield(event) }
                    line.removeAll(keepingCapacity: true)
                }
                do {
                    for try await byte in bytes {
                        if byte == 0x0A { emit() } else { line.append(byte) }
                    }
                    if !line.isEmpty { emit() }
                    // a last frame without the closing blank line
                    if let event = parser.feed(line: "") { continuation.yield(event) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: APIError.transport(error))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

extension APIClient {
    /// Opens `GET /api/events`. Throws the mapped error when the server
    /// refuses; the stream finishes when the server closes it and throws
    /// when the connection fails.
    public func events() async throws -> AsyncThrowingStream<ServerEvent, Error> {
        // one read of the active address for the URL and the token (see `request`)
        let base = await base()
        var req = URLRequest(url: Self.url(base: base, path: "/api/events"))
        req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        req.cachePolicy = .reloadIgnoringLocalCacheData
        // the server sends `: ping` every 25 s
        req.timeoutInterval = 90
        let (authorized, session) = try await authorize(req, active: base)
        let bytes: URLSession.AsyncBytes
        let response: URLResponse
        do {
            (bytes, response) = try await session.bytes(for: authorized)
        } catch {
            throw APIError.transport(error)
        }
        _ = try await check(response, for: authorized) { try await APIError.errorBody(bytes) }
        return EventStream.parse(bytes)
    }
}
