import Foundation
import Testing
@testable import VaultUI

@Suite struct FormattersTests {
    @Test func clockShowsHoursOnlyWhenThereAreSome() {
        #expect(L10n.clock(4365) == "1:12:45")
        #expect(L10n.clock(65) == "1:05")
        #expect(L10n.clock(0) == "0:00")
        #expect(L10n.clock(3600) == "1:00:00")
    }

    @Test func clockClampsWhatIsNotATime() {
        #expect(L10n.clock(-5) == "0:00")
        #expect(L10n.clock(.nan) == "0:00")
        #expect(L10n.clock(.infinity) == "0:00")
    }

    /// A formatter costs about a millisecond to make: the same template gets the same one.
    @Test func formattersAreBuiltOncePerSetting() {
        #expect(Formatters.date(template: "dMMMM") === Formatters.date(template: "dMMMM"))
        #expect(Formatters.date(template: "dMMMM") !== Formatters.date(template: "dMMMy"))
        #expect(Formatters.number(maxFraction: 2) === Formatters.number(maxFraction: 2))
        #expect(Formatters.number(maxFraction: 2) !== Formatters.number(minFraction: 2, maxFraction: 2))
    }

    /// The decimal mark is the formatter's (the interface language's locale), not a replaced dot.
    @Test func fileSizeUsesTheLocalesDecimalMark() {
        let mark = Formatters.number(minFraction: 1, maxFraction: 1).string(from: 1.5) ?? ""
        #expect(L10n.fileSize(1_500_000) == mark + " " + L10n.sizeUnits[2])
        #expect(L10n.fileSize(1500) == mark + " " + L10n.sizeUnits[1])
        #expect(L10n.fileSize(512) == "512 " + L10n.sizeUnits[0])
        #expect(L10n.fileSize(300_000) == "300 " + L10n.sizeUnits[1])
        // a decimal unit begins at 1000, as on the web and the TV
        #expect(L10n.fileSize(1000) == (Formatters.number(minFraction: 1, maxFraction: 1).string(from: 1) ?? "") + " " + L10n.sizeUnits[1])
    }

    @Test func numbersKeepTheirShape() {
        #expect(L10n.offsetSeconds(0) == (Formatters.number(minFraction: 2, maxFraction: 2).string(from: 0) ?? ""))
        #expect(L10n.offsetSeconds(500).hasPrefix("+"))
        #expect(L10n.offsetSeconds(-1250).hasPrefix("-"))
        #expect(L10n.rateLabel(1.25).hasSuffix("×"))
    }
}
