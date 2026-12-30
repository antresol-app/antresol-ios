import Foundation
import Testing
@testable import VaultCore

/// The film/voices balance: the same anchor points on every platform, how it is stored, and what the ducker does with it.
@Suite struct TogetherBalanceTests {
    private func near(_ a: Double, _ b: Double, _ tolerance: Double = 1e-9) -> Bool { abs(a - b) <= tolerance }

    @Test func theVoiceGainAnchors() {
        #expect(near(TogetherBalance.voiceGainDb(0), -2))
        #expect(near(TogetherBalance.voiceGainDb(0.5), 4))
        #expect(near(TogetherBalance.voiceGainDb(1), 10))
        #expect(near(TogetherBalance.voiceGain(0.5), 1.5849, 1e-4))
        #expect(near(TogetherBalance.voiceGain(0), 0.7943, 1e-4))
        #expect(near(TogetherBalance.voiceGain(1), 3.1623, 1e-4))
    }

    @Test func theFilmDuckAnchors() {
        #expect(near(TogetherBalance.duckGainDb(0), -6))
        #expect(near(TogetherBalance.duckGainDb(0.5), -20))
        #expect(near(TogetherBalance.duckGainDb(1), -34))
        #expect(near(TogetherBalance.duckGain(0), 0.5012, 1e-4))
        #expect(near(TogetherBalance.duckGain(0.5), 0.1, 1e-9))
        #expect(near(TogetherBalance.duckGain(1), 0.0200, 1e-4))
    }

    @Test func theOwnVoiceDucksHalfAsFarInDecibels() {
        #expect(near(TogetherBalance.selfDuckGainDb(0), -3))
        #expect(near(TogetherBalance.selfDuckGainDb(0.5), -10))
        #expect(near(TogetherBalance.selfDuckGainDb(1), -17))
        #expect(near(TogetherBalance.selfDuckGain(0.5), 0.3162, 1e-4))
    }

    @Test func aMoreVoicesBalanceNeverMakesTheVoicesQuieterOrTheFilmLouder() {
        var last = (voice: 0.0, duck: 2.0)
        for step in 0...20 {
            let b = Double(step) / 20
            #expect(TogetherBalance.voiceGain(b) > last.voice)
            #expect(TogetherBalance.duckGain(b) < last.duck)
            last = (TogetherBalance.voiceGain(b), TogetherBalance.duckGain(b))
        }
    }

    @Test func aBalanceOutsideTheRangeOrNotANumberIsPulledIn() {
        #expect(TogetherBalance.clamped(-3) == 0)
        #expect(TogetherBalance.clamped(7) == 1)
        #expect(TogetherBalance.clamped(.nan) == TogetherBalance.defaultValue)
        #expect(TogetherBalance.clamped(nil) == TogetherBalance.defaultValue)
        #expect(near(TogetherBalance.voiceGainDb(9), 10))
    }

    @Test func itIsKeptOnThisDeviceUnderTogetherBalance() throws {
        let suite = "together-balance-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(TogetherBalance.key == "together.balance")
        #expect(TogetherBalance.stored(in: defaults) == 0.5)
        TogetherBalance.store(0.8, in: defaults)
        #expect(defaults.double(forKey: "together.balance") == 0.8)
        #expect(TogetherBalance.stored(in: defaults) == 0.8)
        TogetherBalance.store(4, in: defaults)
        #expect(TogetherBalance.stored(in: defaults) == 1)
        defaults.set("loud", forKey: "together.balance")
        #expect(TogetherBalance.stored(in: defaults) == 0.5)
    }

    @Test func theDuckerDucksToTheBalancesLevelAndFollowsAChangeLive() {
        let ducker = Ducker(balance: 0) { _ in }
        ducker.remoteLevel(0.5, nowMs: 0)
        ducker.tick(nowMs: 150)
        #expect(near(ducker.gain, TogetherBalance.duckGain(0)))
        // the slider moves while the voice goes on: the film heads to the new level
        ducker.balance = 1
        for t in stride(from: Int64(150), through: 1_000, by: 50) { ducker.remoteLevel(0.5, nowMs: t) }
        #expect(near(ducker.gain, TogetherBalance.duckGain(1)))
        // and back the other way, over the release
        ducker.balance = 0.5
        for t in stride(from: Int64(1_000), through: 3_000, by: 50) { ducker.remoteLevel(0.5, nowMs: t) }
        #expect(near(ducker.gain, TogetherBalance.duckGain(0.5)))
        ducker.balance = 42
        #expect(ducker.balance == 1)
    }

    @Test func theRampTakesTheSameTimeAtEveryBalance() {
        for b in [0.0, 0.5, 1.0] {
            let ducker = Ducker(balance: b) { _ in }
            ducker.remoteLevel(0.5, nowMs: 0)
            ducker.tick(nowMs: Ducker.attackMs)
            #expect(near(ducker.gain, TogetherBalance.duckGain(b)), "balance \(b)")
            #expect(ducker.gain > TogetherBalance.duckGain(b) - 1e-9)
        }
    }
}
