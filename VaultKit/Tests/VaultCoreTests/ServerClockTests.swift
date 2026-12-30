import Foundation
import Testing
@testable import VaultCore

@Suite struct ServerClockTests {
    private let device = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func serverClockIgnoresSmallSkew() async throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let clock = ServerClock(defaults: defaults, serverId: "s")
        await clock.update(serverDate: device.addingTimeInterval(3), at: device)
        #expect(await clock.offset == 0)
        #expect(await clock.serverTime(for: device) == device)
    }

    @Test func serverClockAppliesLargeSkew() async throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let clock = ServerClock(defaults: defaults, serverId: "s")
        await clock.update(serverDate: device.addingTimeInterval(120), at: device)
        #expect(await clock.serverTime(for: device) == device.addingTimeInterval(120))
        // persisted per server
        #expect(await ServerClock(defaults: defaults, serverId: "s").offset == 120)
        #expect(await ServerClock(defaults: defaults, serverId: "other").offset == 0)
        // a later small skew resets it
        await clock.update(serverDate: device.addingTimeInterval(-2), at: device)
        #expect(await clock.offset == 0)
        #expect(await ServerClock(defaults: defaults, serverId: "s").offset == 0)
    }
}
