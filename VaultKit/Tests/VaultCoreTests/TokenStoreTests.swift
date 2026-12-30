import Foundation
import Testing
@testable import VaultCore

@Suite struct TokenStoreTests {
    private let a = ServerAccount(serverId: "srv", addresses: [URL(string: "http://h:1")!], userId: 1, userName: "A", avatar: "grad-1")
    private let b = ServerAccount(serverId: "srv", addresses: [URL(string: "http://h:1")!], userId: 2, userName: "B", avatar: "grad-2")

    private func exercise(_ store: TokenStore) throws {
        #expect(try store.token(for: a) == nil)
        try store.save("token-a", for: a)
        try store.save("token-b", for: b)
        #expect(try store.token(for: a) == "token-a")
        #expect(try store.token(for: b) == "token-b")
        try store.save("token-a2", for: a)
        #expect(try store.token(for: a) == "token-a2")
        try store.delete(for: a)
        #expect(try store.token(for: a) == nil)
        #expect(try store.token(for: b) == "token-b")
        try store.delete(for: a) // deleting a missing token is fine
    }

    @Test func memoryAndFileTokenStore() throws {
        try exercise(MemoryTokenStore())

        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = FileTokenStore(dir: dir)
        try exercise(file)
        let path = dir.appending(path: "tokens.json").path(percentEncoded: false)
        let mode = try #require(try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? NSNumber)
        #expect(mode.intValue & 0o777 == 0o600)
        // a second instance reads what the first wrote
        #expect(try FileTokenStore(dir: dir).token(for: b) == "token-b")
    }
}
