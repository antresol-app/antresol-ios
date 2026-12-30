import Foundation
import Testing
import VaultCore
import VaultUI

@MainActor
@Suite struct LaunchTests {
    @Test func launchesToAddressScreen() async {
        let model = AppModel(defaults: AppTestSupport.freshDefaults())
        await model.launch()
        #expect(model.phase == .address)
    }

    @Test(.enabled(if: AppTestSupport.fixtureURL != nil, "VAULT_FIXTURE_URL is not set"))
    func fixtureServerSignIn() async throws {
        let url = try #require(AppTestSupport.fixtureURL)
        let model = AppModel(defaults: AppTestSupport.freshDefaults(), tokens: MemoryTokenStore())
        await model.connect(address: url)
        #expect(model.addressError == nil)
        #expect(model.phase == .profiles)
        let api = try #require(model.api)
        let admin = try #require(model.profiles.first { $0.hasPassword })
        let device = DeviceIdentity.current(defaults: AppTestSupport.freshDefaults(), name: "VaultAppTests", platform: "ios")
        let resp = try await api.issueToken(userId: admin.id, password: AppTestSupport.adminPassword, device: device)
        #expect(!resp.token.isEmpty)
        let signed = APIClient(resolver: api.resolver, token: resp.token)
        let me = try await signed.me()
        #expect(me.isAdmin)
        try await signed.logout()
        await #expect(throws: APIError.self) { try await signed.me() }
    }
}
