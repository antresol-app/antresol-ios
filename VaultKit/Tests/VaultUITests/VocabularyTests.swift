import Testing
@testable import VaultUI

@MainActor
@Suite struct VocabularyTests {
    @Test func ruPlural() {
        let forms = [1: "песня", 2: "песни", 5: "песен", 11: "песен", 12: "песен", 14: "песен", 21: "песня", 22: "песни", 25: "песен", 101: "песня", 111: "песен", 0: "песен"]
        for (n, want) in forms {
            #expect(RuPlural.form(n, "песня", "песни", "песен") == want, "\(n)")
        }
    }

    @Test func setupInBrowserNamesTheAddress() {
        #expect(L10n.setupInBrowser("http://192.168.1.10:8420") == "Сначала создайте администратора в браузере: http://192.168.1.10:8420")
    }
}
