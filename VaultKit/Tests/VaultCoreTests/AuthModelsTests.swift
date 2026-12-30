import Foundation
import Testing
@testable import VaultCore

@Suite struct AuthModelsTests {
    private func decode<T: Decodable>(_ type: T.Type, _ name: String) throws -> T {
        try APIClient.decoder.decode(T.self, from: try fixture(name))
    }

    @Test func decodeCapturedFixtures() throws {
        let health = try decode(Health.self, "health")
        #expect(health.ok)
        #expect(health.serverId.count >= 16)

        let setup = try decode(SetupInfo.self, "setup")
        #expect(setup.needsSetup == false)

        let kid = try decode(Me.self, "me-kid")
        #expect(kid.isKid)
        #expect(!kid.hasPassword)
        #expect(kid.maxRating == "12+")
        #expect(kid.user.name == kid.name)

        let token = try decode(TokenResponse.self, "auth-token-kid")
        #expect(token.token == "tok")
        #expect(token.user == kid)
    }

    /// `/api/me`'s Family fields: a member's `families`, a Family profile's `isFamily`, and an older server without either.
    @Test func meDecodesTheFamilyFields() throws {
        func me(_ extra: String) throws -> Me {
            let json = #"{"id":1,"name":"Anna","avatar":"grad-1","hasPassword":false,"isAdmin":false,"isKid":false,"remote":false"# + extra + "}"
            return try APIClient.decoder.decode(Me.self, from: Data(json.utf8))
        }
        let member = try me(#","isFamily":false,"families":[9,12]"#)
        #expect(member.families == [9, 12] && member.isFamily == false && member.isFamilyMember)
        let outside = try me(#","isFamily":false"#)
        #expect(outside.families == nil && !outside.isFamilyMember)
        let family = try me(#","isFamily":true"#)
        #expect(family.isFamily == true && !family.isFamilyMember)
        let old = try me("")
        #expect(old.isFamily == nil && old.families == nil && !old.isFamilyMember)
        // kept through the stored copy of the account
        let again = try APIClient.decoder.decode(Me.self, from: try APIClient.encoder.encode(member))
        #expect(again == member)
    }

    @Test func storageKeyStableAcrossAddresses() {
        let home = ServerAccount(serverId: "abc", addresses: [URL(string: "http://192.168.1.10:8420")!], userId: 2, userName: "A", avatar: "grad-2")
        var away = home
        away.addresses.append(URL(string: "https://tv.example.com")!)
        #expect(home.storageKey == "abc/2")
        #expect(away.storageKey == home.storageKey)
        var other = home
        other.userId = 3
        #expect(other.storageKey != home.storageKey)
    }

    @Test func deviceIdentityStable() throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let a = DeviceIdentity.current(defaults: defaults, name: "iPhone", platform: "ios")
        let b = DeviceIdentity.current(defaults: defaults, name: "Детская", platform: "ipados")
        #expect(a.id == b.id)
        #expect(a.id.range(of: #"^[A-Za-z0-9-]{8,64}$"#, options: .regularExpression) != nil)
        #expect(b.name == "Детская")
        #expect(!a.model.isEmpty)
        #expect(!a.version.isEmpty)
        let other = try #require(UserDefaults(suiteName: UUID().uuidString))
        #expect(DeviceIdentity.current(defaults: other, name: "x", platform: "ios").id != a.id)
    }

    /// What the server is told: an iPhone is `ios`, an iPad `ipados`; the platform rides in the device block.
    @Test func devicePlatformFollowsTheIdiom() throws {
        #expect(DeviceIdentity.platform(idiom: .phone) == "ios")
        #expect(DeviceIdentity.platform(idiom: .pad) == "ipados")
        #expect(DeviceIdentity.platform(idiom: .other) == "other")
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let phone = DeviceIdentity.current(defaults: defaults, name: "iPhone", platform: DeviceIdentity.platform(idiom: .phone))
        let pad = DeviceIdentity.current(defaults: defaults, name: "iPad", platform: DeviceIdentity.platform(idiom: .pad))
        #expect(phone.platform == "ios")
        #expect(pad.platform == "ipados")
        #expect(phone.id == pad.id, "the platform never changes who the device is")
        let json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(pad)) as? [String: Any])
        #expect(json["platform"] as? String == "ipados")
    }

    @Test func accountStoreKeepsAccountsAndLast() throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let store = AccountStore(defaults: defaults)
        #expect(store.accounts.isEmpty)
        #expect(store.last == nil)
        let a = ServerAccount(serverId: "s", addresses: [URL(string: "http://h:1")!], userId: 1, userName: "A", avatar: "grad-1")
        let b = ServerAccount(serverId: "s", addresses: [URL(string: "http://h:1")!], userId: 2, userName: "B", avatar: "grad-2")
        store.save(a)
        store.save(b)
        var a2 = a
        a2.addresses.append(URL(string: "https://away")!)
        store.save(a2)
        let again = AccountStore(defaults: defaults)
        #expect(again.accounts.count == 2)
        #expect(again.last == a2)
        again.remove(a2)
        #expect(AccountStore(defaults: defaults).accounts == [b])
        #expect(AccountStore(defaults: defaults).last == nil)
    }

    /// An account without an address would crash AddressResolver on launch.
    @Test func accountStoreDropsAccountsWithoutAddress() throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let store = AccountStore(defaults: defaults)
        let a = ServerAccount(serverId: "s", addresses: [URL(string: "http://h:1")!], userId: 1, userName: "A", avatar: "grad-1")
        var broken = a
        broken.userId = 2
        broken.addresses = []
        store.save(a)
        store.save(broken)
        #expect(AccountStore(defaults: defaults).accounts == [a])
    }

    @Test func appIdentifiersDeriveFromBundleID() {
        #expect(AppIdentifiers.downloadsSession == AppIdentifiers.bundleID + ".downloads")
        #expect(AppIdentifiers.keychainService == AppIdentifiers.bundleID + ".token")
        #expect(AppIdentifiers.logSubsystem == AppIdentifiers.bundleID)
    }

    @Test func atomicFileWritesAndReplaces() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appending(path: "a.json")
        try AtomicFile.write(Data("one".utf8), to: file)
        try AtomicFile.write(Data("two".utf8), to: file)
        #expect(try String(contentsOf: file, encoding: .utf8) == "two")
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path(percentEncoded: false)) == ["a.json"])
        try AtomicFile.excludeFromBackup(file)
        #expect(try file.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
    }
}
