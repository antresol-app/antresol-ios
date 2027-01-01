import XCTest

/// The offers on the page of a title the library lacks, in English and in Russian, against the tvOS app's
/// `scripts/mock-server.py --addons --offers` (its second port: the third profile has no password there). Skips itself
/// without `VAULT_OFFERS_MOCK` (`TEST_RUNNER_VAULT_OFFERS_MOCK=127.0.0.1:8422`); `SHOTS_DIR` gets the pictures as
/// `iphone-<lang>-<screen>.png`. Run on a fresh install: it starts from the address screen.
@MainActor
final class OffersShotsUITests: XCTestCase {
    private var server = ""
    private var dir = ""
    private var lang = "en"

    override func setUpWithError() throws {
        let env = ProcessInfo.processInfo.environment
        server = env["VAULT_OFFERS_MOCK"] ?? ""
        dir = env["SHOTS_DIR"] ?? ""
        try XCTSkipUnless(!server.isEmpty, "needs the mock server and VAULT_OFFERS_MOCK")
        continueAfterFailure = false
    }

    func testOffers() throws {
        try walk()
    }

    func testOffersInRussian() throws {
        lang = "ru"
        try walk()
    }

    private func walk() throws {
        let ru = lang == "ru"
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(\(lang))", "-AppleLocale", ru ? "ru_RU" : "en_US"]
        app.launch()
        signIn(app)

        // a film the library lacks, by search
        openTitle(app, "Sample Film")
        let play = app.buttons["way-primary"]
        XCTAssertTrue(play.waitForExistence(timeout: 30), "no way button: \(app.debugDescription)")
        // the offers are asked for a moment after the page opens
        sleep(4)
        shot("01-title-offer")

        app.buttons["item-ways"].tap()
        // the system's menu keeps no identifier of ours: its rows by place, the last is the choice by steps
        let rows = app.collectionViews.cells.buttons
        let other = rows.matching(NSPredicate(format: "label IN %@", ["Audio & Quality", "Озвучка и качество"])).firstMatch
        XCTAssertTrue(other.waitForExistence(timeout: 10), "the menu did not open: \(app.debugDescription)")
        sleep(1)
        XCTAssertEqual(rows.count, 7, "six offers and the choice by steps")
        shot("02-offer-list")
        other.tap()
        sleep(1)
        shot("03-offer-ways")
        // closed by a tap beside the menu (one on the list behind the inner menu closes that one only)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.35)).tap()
        XCTAssertTrue(other.waitForNonExistence(timeout: 5), "a tap outside closes the menu")

        // a row picked by hand plays, and is the title's choice from now on
        app.buttons["item-ways"].tap()
        XCTAssertTrue(other.waitForExistence(timeout: 10))
        rows.element(boundBy: 1).tap()
        sleep(6)
        shot("04-playing")
    }

    private func signIn(_ app: XCUIApplication) {
        let family = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Family")).firstMatch
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 30), "no address field: \(app.debugDescription)")
        field.tap()
        field.typeText(server + "\n")
        XCTAssertTrue(family.waitForExistence(timeout: 30), "no profiles: \(app.debugDescription)")
        family.tap()
    }

    private func openTitle(_ app: XCUIApplication, _ title: String) {
        let search = app.buttons[lang == "ru" ? "Поиск" : "Search"].firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 30), "no search tab: \(app.debugDescription)")
        search.tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "no search field: \(app.debugDescription)")
        field.tap()
        field.typeText("sample\n")
        let card = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 30), "no «\(title)»: \(app.debugDescription)")
        card.tap()
    }

    private func shot(_ name: String) {
        guard !dir.isEmpty else { return }
        sleep(1)
        let png = XCUIScreen.main.screenshot().pngRepresentation
        try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("iphone-\(lang)-\(name).png"))
    }
}
