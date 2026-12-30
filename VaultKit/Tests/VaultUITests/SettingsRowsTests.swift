import Foundation
import Testing
@testable import VaultUI

/// The rows of «Настройки» say what is set, so they need no note.
@MainActor @Suite struct SettingsRowsTests {
    private func urls(_ strings: String...) -> [URL] { strings.map { URL(string: $0)! } }

    @Test func theAwayRowShowsTheHostOfTheSecondAddress() {
        // the first address is the one the account connected with; a later one is the away address
        #expect(AddressPage.awayValue(urls("http://192.168.1.10:8420", "https://media.example.com")) == "media.example.com")
        #expect(AddressPage.awayValue(urls("http://192.168.1.10:8420", "https://a.example.com", "https://b.example.com/path")) == "b.example.com")
    }

    @Test func theAwayRowSaysNotSetWithoutOne() {
        #expect(AddressPage.awayValue([]) == L10n.addressAwayNone)
        #expect(AddressPage.awayValue(urls("http://192.168.1.10:8420")) == L10n.addressAwayNone)
        #expect(L10n.translate(L10n.addressAwayNone, to: "en") == "Not Set")
    }

    @Test func theDownloadsPageHasItsOwnShortName() {
        // «На этом устройстве» is the saved state of an item; the page and its menu row are «Загрузки»,
        // which a large title still fits at the largest text size
        #expect(ProfileMenu.Item.downloads.title == "Загрузки")
        #expect(L10n.translate(L10n.downloadsTitle, to: "en") == "Downloads")
        #expect(L10n.translate(L10n.onThisDevice, to: "en") == "On This Device")
        #expect(L10n.downloadsTitle.count <= 10)
    }

    @Test func theWifiSwitchDoesNotBreakAtItsHyphen() {
        // «Wi-» / «Fi Only» on two lines at a large text size: the hyphen does not break
        #expect(L10n.wifiOnly.contains("\u{2011}") && !L10n.wifiOnly.contains("-"))
        #expect(L10n.translate(L10n.wifiOnly, to: "en").contains("\u{2011}"))
    }
}
