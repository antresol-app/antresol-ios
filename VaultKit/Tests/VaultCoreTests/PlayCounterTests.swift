import Foundation
import Testing
@testable import VaultCore

@Suite struct PlayCounterTests {
    @Test func playCounterThresholds() {
        #expect(!PlayCounter.shouldCount(listenedSec: 24.9, durationSec: 50))
        #expect(PlayCounter.shouldCount(listenedSec: 25, durationSec: 50))
        #expect(!PlayCounter.shouldCount(listenedSec: 29.9, durationSec: 600))
        #expect(PlayCounter.shouldCount(listenedSec: 30, durationSec: 600))
        #expect(PlayCounter.shouldCount(listenedSec: 30, durationSec: 0)) // unknown length: 30 s
        #expect(!PlayCounter.shouldCount(listenedSec: 10, durationSec: 0))
    }
}
