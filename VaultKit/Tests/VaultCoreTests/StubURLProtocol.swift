import Foundation
import Synchronization

/// A URLProtocol stub. Tests run in parallel, so every test registers a
/// `Stub` under its own host (`Stub.host()` makes a unique one) and the
/// protocol routes each request to the stub registered for its host.
final class Stub: Sendable {
    struct Response: Sendable {
        var status: Int = 200
        var headers: [String: String] = [:]
        var body: Data = Data()
        /// Called on the loading thread after the first 64 KB: the rest waits for its return.
        var afterFirstPiece: (@Sendable () -> Void)?

        static func json(_ text: String, status: Int = 200, headers: [String: String] = [:]) -> Response {
            var h = headers
            h["Content-Type"] = "application/json"
            return Response(status: status, headers: h, body: Data(text.utf8))
        }

        static func data(_ data: Data, status: Int = 200, headers: [String: String] = [:]) -> Response {
            Response(status: status, headers: headers, body: data)
        }
    }

    enum Outcome: Sendable {
        case respond(Response)
        case fail(URLError)
        /// The response after `delay` seconds, without holding the URL loading thread meanwhile (a stub that sleeps
        /// there stalls every other test's requests, and short waiter budgets time out).
        case after(TimeInterval, Response)
        /// The failure after `delay` seconds, the same way.
        case failAfter(TimeInterval, URLError)
    }

    /// A request as the stub saw it, with the body read from its stream.
    struct Seen: Sendable {
        var method: String
        var url: URL
        var headers: [String: String]
        var body: Data?
        var path: String { url.path }
        func header(_ name: String) -> String? {
            headers.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value
        }
    }

    private let handler: @Sendable (Seen) -> Outcome
    private let seenRequests = Mutex<[Seen]>([])

    init(_ handler: @escaping @Sendable (Seen) -> Outcome) {
        self.handler = handler
    }

    var requests: [Seen] { seenRequests.withLock { $0 } }

    func handle(_ seen: Seen) -> Outcome {
        seenRequests.withLock { $0.append(seen) }
        return handler(seen)
    }

    // MARK: registry

    private static let registry = Mutex<[String: Stub]>([:])

    static func register(_ stub: Stub, host: String) {
        registry.withLock { $0[host.lowercased()] = stub }
    }

    static func stub(for host: String) -> Stub? {
        registry.withLock { $0[host.lowercased()] }
    }

    /// A unique host for one test.
    static func host() -> String { "t\(UUID().uuidString.prefix(8).lowercased()).test" }

    /// A session whose requests go to the registered stubs.
    static func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        return URLSession(configuration: config)
    }
}

final class StubURLProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let stub = Stub.stub(for: url.host() ?? "") else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost))
            return
        }
        let seen = Stub.Seen(
            method: request.httpMethod ?? "GET",
            url: url,
            headers: request.allHTTPHeaderFields ?? [:],
            body: request.httpBody ?? Self.read(request.httpBodyStream)
        )
        switch stub.handle(seen) {
        case .fail(let error):
            client?.urlProtocol(self, didFailWithError: error)
        case .respond(let r):
            deliver(r)
        case .after(let delay, let r):
            later(delay, Delivery(.respond(r)))
        case .failAfter(let delay, let error):
            later(delay, Delivery(.fail(error)))
        }
    }

    /// Delivers `box` back on this loading thread's run loop once `delay` is up.
    private func later(_ delay: TimeInterval, _ box: Delivery) {
        let thread = Thread.current
        DispatchQueue.global().asyncAfter(deadline: .now() + delay) { [self] in
            perform(#selector(deliverLater(_:)), on: thread, with: box, waitUntilDone: false,
                    modes: [RunLoop.Mode.common.rawValue])
        }
    }

    private final class Delivery: NSObject, @unchecked Sendable {
        let outcome: Stub.Outcome
        init(_ outcome: Stub.Outcome) { self.outcome = outcome }
    }

    private let stopped = Mutex(false)

    @objc private func deliverLater(_ box: Delivery) {
        guard !stopped.withLock({ $0 }) else { return }
        switch box.outcome {
        case .respond(let r): deliver(r)
        case .fail(let error): client?.urlProtocol(self, didFailWithError: error)
        default: break
        }
    }

    private func deliver(_ r: Stub.Response) {
        guard let url = request.url else { return }
        let response = HTTPURLResponse(url: url, statusCode: r.status, httpVersion: "HTTP/1.1", headerFields: r.headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        // in 64 KB pieces, as a network delivers a large body
        var offset = 0
        repeat {
            let end = min(r.body.count, offset + 64 << 10)
            client?.urlProtocol(self, didLoad: r.body.subdata(in: offset..<end))
            offset = end
            if end == min(r.body.count, 64 << 10) { r.afterFirstPiece?() }
            // a moment between pieces, so the session hands them on one by one
            if offset < r.body.count, r.body.count <= 4 << 20 { Thread.sleep(forTimeInterval: 0.002) }
        } while offset < r.body.count
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {
        stopped.withLock { $0 = true }
    }


    private static func read(_ stream: InputStream?) -> Data? {
        guard let stream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let n = stream.read(&buffer, maxLength: buffer.count)
            if n <= 0 { break }
            data.append(buffer, count: n)
        }
        return data
    }
}

/// Reads a captured fixture from Tests/VaultCoreTests/Fixtures.
func fixture(_ name: String) throws -> Data {
    guard let url = Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures") else {
        throw CocoaError(.fileNoSuchFile)
    }
    return try Data(contentsOf: url)
}

func fixtureText(_ name: String) throws -> String {
    String(decoding: try fixture(name), as: UTF8.self)
}
