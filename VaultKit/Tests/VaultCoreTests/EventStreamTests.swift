import Foundation
import Testing
@testable import VaultCore

@Suite struct EventStreamTests {
    @Test func eventParserFrames() {
        var p = EventParser()
        #expect(p.feed(line: "retry: 5000") == nil)
        #expect(p.feed(line: ": connected") == nil)
        #expect(p.feed(line: "") == nil) // nothing buffered: no event
        #expect(p.feed(line: "event: library.updated") == nil)
        #expect(p.feed(line: "data: {}") == nil)
        let e = p.feed(line: "")
        #expect(e == ServerEvent(type: "library.updated", data: Data("{}".utf8)))

        #expect(p.feed(line: ": ping") == nil)
        #expect(p.feed(line: "") == nil)

        #expect(p.feed(line: "event: other.event") == nil)
        #expect(p.feed(line: "data: {\"a\":") == nil)
        #expect(p.feed(line: ": ping") == nil)
        #expect(p.feed(line: "data:1}") == nil)
        let multi = p.feed(line: "")
        #expect(multi?.type == "other.event")
        #expect(multi.map { String(decoding: $0.data, as: UTF8.self) } == "{\"a\":\n1}")

        // no event name: the SSE default "message"
        _ = p.feed(line: "data: x")
        #expect(p.feed(line: "")?.type == "message")
    }

    @Test func eventsFromServer() async throws {
        let host = Stub.host()
        let base = URL(string: "http://\(host):8420")!
        let body = "retry: 5000\n: connected\n\nevent: library.updated\ndata: {}\n\n: ping\n\nevent: disk.warning\ndata: {\"free\":1}\n\n"
        let stub = Stub { _ in .respond(.init(status: 200, headers: ["Content-Type": "text/event-stream"], body: Data(body.utf8))) }
        Stub.register(stub, host: host)
        let api = APIClient(resolver: AddressResolver(addresses: [base], probe: { _ in nil }), token: "tok",
                            session: Stub.session(), plainSession: Stub.session())
        var types: [String] = []
        for try await e in try await api.events() { types.append(e.type) }
        #expect(types == ["library.updated", "disk.warning"])
        let req = try #require(stub.requests.first)
        #expect(req.path == "/api/events")
        #expect(req.header("Authorization") == "Bearer tok")
        #expect(req.header("Accept") == "text/event-stream")
    }

    /// A connection that breaks after one frame.
    private struct Broken: AsyncSequence, Sendable {
        typealias Element = UInt8
        let bytes: [UInt8]
        let error: URLError.Code
        struct Iterator: AsyncIteratorProtocol {
            var rest: [UInt8]
            let error: URLError.Code
            mutating func next() async throws -> UInt8? {
                if rest.isEmpty { throw URLError(error) }
                return rest.removeFirst()
            }
        }
        func makeAsyncIterator() -> Iterator { Iterator(rest: bytes, error: error) }
    }

    @Test func parseThrowsMidStream() async {
        let frame = Array("event: library.updated\ndata: {}\n\n".utf8)
        var types: [String] = []
        do {
            for try await e in EventStream.parse(bytes: Broken(bytes: frame, error: .networkConnectionLost)) { types.append(e.type) }
            Issue.record("the stream should throw")
        } catch {
            #expect(error as? APIError == .offline)
        }
        #expect(types == ["library.updated"])

        do {
            for try await _ in EventStream.parse(bytes: Broken(bytes: [], error: .badServerResponse)) {}
            Issue.record("the stream should throw")
        } catch {
            #expect((error as? URLError)?.code == .badServerResponse)
        }
    }

    @Test func eventsErrorThrows() async throws {
        let host = Stub.host()
        let stub = Stub { _ in .respond(.json(#"{"error":"Нужен вход"}"#, status: 401)) }
        Stub.register(stub, host: host)
        let api = APIClient(resolver: AddressResolver(addresses: [URL(string: "http://\(host):1")!], probe: { _ in nil }), token: "tok",
                            session: Stub.session(), plainSession: Stub.session())
        await #expect(throws: APIError.unauthorized("Нужен вход")) { _ = try await api.events() }
    }
}
