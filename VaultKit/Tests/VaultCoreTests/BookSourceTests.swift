import Foundation
import Testing
@testable import VaultCore

@Suite struct BookSourceTests {
    @Test func serverBookSourceUsesStreamWithBearer() async throws {
        let bytes = Data([0x50, 0x4B, 0x03, 0x04, 1, 2, 3])
        let h = StubClient { req in
            switch req.path {
            case "/api/stream/7": .respond(.data(bytes))
            case "/api/comics/9/page/2": .respond(.data(Data([0xFF, 0xD8])))
            default: .respond(.json(#"{"error":"Не найдено"}"#, status: 404))
            }
        }
        let source = ServerBookSource(api: h.client)
        #expect(try await source.data(fileId: 7) == bytes)
        #expect(try await source.comicPage(fileId: 9, n: 2) == Data([0xFF, 0xD8]))
        #expect(h.stub.requests.allSatisfy { $0.header("Authorization") == "Bearer tok" })
        await #expect(throws: APIError.self) { try await source.data(fileId: 8) }
    }
}
