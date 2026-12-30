import Foundation
import Testing
import VaultCore

/// The real Keychain inside the signed host app. iOS only: an ad-hoc Mac
/// build has no data-protection keychain (it uses FileTokenStore).
@Suite struct KeychainTests {
    @Test(.enabled(if: AppTestSupport.isIOS, "the ad-hoc Mac build has no data-protection keychain"))
    func keychainRoundTrip() throws {
        let store = KeychainTokenStore()
        let account = ServerAccount(serverId: "test-\(UUID().uuidString)", addresses: [URL(string: "http://127.0.0.1:1")!],
                                    userId: 1, userName: "Test", avatar: "grad-1")
        defer { try? store.delete(for: account) }
        #expect(try store.token(for: account) == nil)
        try store.save("token-1", for: account)
        #expect(try store.token(for: account) == "token-1")
        try store.save("token-2", for: account)
        #expect(try store.token(for: account) == "token-2")
        try store.delete(for: account)
        #expect(try store.token(for: account) == nil)
    }
}
