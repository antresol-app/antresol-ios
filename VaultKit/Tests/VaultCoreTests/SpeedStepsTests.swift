import Foundation
import Testing
@testable import VaultCore

@Suite struct SpeedStepsTests {
    @Test func stepsAreTenthsFromHalfToThree() {
        #expect(SpeedSteps.all.count == 26)
        #expect(SpeedSteps.all.first == 0.5 && SpeedSteps.all.last == 3)
        #expect(SpeedSteps.all.contains(1.3))
    }

    @Test func thePickerOpensOnPodcastsPresetsAndReachesEveryStep() {
        #expect(SpeedSteps.presets == [0.8, 1.0, 1.3, 1.5, 1.8, 2.0])
        #expect(SpeedSteps.pages[1] == SpeedSteps.presets)
        #expect(SpeedSteps.pages.allSatisfy { !$0.isEmpty && $0.count <= 6 })
        #expect(SpeedSteps.pages.flatMap { $0 }.sorted() == SpeedSteps.all)
    }

    @Test func memory() {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        #expect(SpeedSteps.load(defaults) == 1)
        SpeedSteps.save(1.8, defaults)
        #expect(defaults.double(forKey: "vault.audiobook.rate") == 1.8)
        #expect(SpeedSteps.load(defaults) == 1.8)
    }

    @Test func aRememberedQuarterMovesToTheNearestStep() {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        for (old, new) in [(0.75, 0.8), (1.25, 1.3), (1.75, 1.8), (2.75, 2.8), (9, 3), (0.1, 0.5)] {
            defaults.set(old, forKey: SpeedSteps.key)
            #expect(SpeedSteps.load(defaults) == new)
        }
        #expect(SpeedSteps.nearest(Double(Float(1.3))) == 1.3)
    }
}
