import Foundation
import Network
import Synchronization

/// A file over HTTP on this machine, for what a stubbed protocol cannot show (the system makes resume data
/// only for its own HTTP): `Range` requests, and a link that goes silent after `stopsAfter` bytes.
nonisolated final class RangeServer: Sendable {
    /// The file's `Last-Modified`, the same at every address of a server.
    static let modified = "Wed, 23 Dec 2026 10:00:00 GMT"

    private let listener: NWListener
    private let body: Data
    private let stopsAfter: Int?
    private let seen = Mutex<[[String: String]]>([])
    private let connections = Mutex<[NWConnection]>([])
    private let queue = DispatchQueue(label: "range-server")

    init(body: Data, stopsAfter: Int? = nil) async throws {
        self.body = body
        self.stopsAfter = stopsAfter
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] in self?.accept($0) }
        let (states, feed) = AsyncStream<NWListener.State>.makeStream()
        listener.stateUpdateHandler = { feed.yield($0) }
        listener.start(queue: queue)
        for await state in states {
            if case .ready = state { break }
            if case .failed(let error) = state { throw error }
        }
    }

    var url: URL { URL(string: "http://127.0.0.1:\(listener.port?.rawValue ?? 0)")! }
    /// The headers of each request, by lowercase name.
    var requests: [[String: String]] { seen.withLock { $0 } }

    func stop() {
        listener.cancel()
        for c in connections.withLock({ $0 }) { c.cancel() }
    }

    private func accept(_ connection: NWConnection) {
        connections.withLock { $0.append(connection) }
        connection.start(queue: queue)
        read(connection, Data())
    }

    private func read(_ connection: NWConnection, _ head: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, _, error in
            guard let self, let data, error == nil else { return }
            let head = head + data
            guard head.range(of: Data("\r\n\r\n".utf8)) != nil else { return self.read(connection, head) }
            self.answer(connection, String(decoding: head, as: UTF8.self))
        }
    }

    private func answer(_ connection: NWConnection, _ head: String) {
        var headers: [String: String] = [:]
        for line in head.components(separatedBy: "\r\n").dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        seen.withLock { $0.append(headers) }
        let from = headers["range"].flatMap { Int($0.dropFirst("bytes=".count).dropLast()) } ?? 0
        var lines = [from > 0 ? "HTTP/1.1 206 Partial Content" : "HTTP/1.1 200 OK", "Content-Type: video/mp4",
                     "Content-Length: \(body.count - from)", "Accept-Ranges: bytes", "Last-Modified: \(Self.modified)", "Connection: close"]
        if from > 0 { lines.append("Content-Range: bytes \(from)-\(body.count - 1)/\(body.count)") }
        let end = stopsAfter.map { min($0, body.count) } ?? body.count
        let answer = Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8) + body[from..<end]
        // the whole of it: the connection closes after it; a part: it stays open and says no more
        connection.send(content: answer, contentContext: end < body.count ? .defaultMessage : .finalMessage, isComplete: true,
                        completion: .idempotent)
    }
}
