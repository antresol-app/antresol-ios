import XCTest

/// A kid profile asks a parent for what the library lacks, in demo mode
/// (`-VaultKid 1`: the demo profile may ask): the search section and its
/// button, the title page's button, «Мои запросы» and the profile menu.
/// Screens are saved when `SHOTS_DIR` is set (`TEST_RUNNER_SHOTS_DIR`) as
/// `<lang>-<screen>.png`; `SHOTS_LANG` is `en` (default) or `ru`.
@MainActor
final class KidRequestsUITests: XCTestCase {
    private var dir = ""
    private var lang = "en"

    private var words: (ask: String, askParent: String, pending: String, approved: String, declined: String, inLibrary: String, mine: String) {
        lang == "ru"
            ? ("Попросить", "Попросить у родителя", "Ждёт ответа", "Одобрено — скоро появится", "Родитель отказал", "Уже в медиатеке", "Мои запросы")
            : ("Ask", "Ask a Parent", "Waiting for an answer", "Approved — coming soon", "A parent said no", "Already in the library", "My Requests")
    }

    override func setUp() {
        let env = ProcessInfo.processInfo.environment
        dir = env["SHOTS_DIR"] ?? ""
        lang = env["SHOTS_LANG"] ?? "en"
        continueAfterFailure = false
    }

    private func launch(_ screen: String) -> XCUIApplication {
        let app = XCUIApplication()
        let locale = lang == "ru" ? "ru_RU" : "en_US"
        app.launchArguments = ["-VaultDemo", "1", "-VaultKid", "1", "-VaultScreen", screen, "-AppleLanguages", "(\(lang))", "-AppleLocale", locale]
        app.launch()
        return app
    }

    private func shot(_ name: String) {
        guard !dir.isEmpty else { return }
        let png = XCUIScreen.main.screenshot().pngRepresentation
        try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(lang)-\(name).png"))
    }

    /// Whatever shows this label, a text, a button or a combined row.
    private func text(_ app: XCUIApplication, _ label: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", label)).firstMatch
    }

    func testSearchSectionAndAsking() throws {
        let app = launch("kid-search")
        // the library's own result, then the section of what it lacks
        XCTAssertTrue(text(app, "Paddington 2").waitForExistence(timeout: 15))
        XCTAssertTrue(text(app, "Paddington in Peru").waitForExistence(timeout: 10))
        // the answered ones show where they stand, not a button
        XCTAssertTrue(text(app, words.pending).exists)
        XCTAssertTrue(text(app, words.approved).exists)
        XCTAssertTrue(text(app, words.declined).exists)
        XCTAssertTrue(text(app, "“Maybe when you are older”").exists || text(app, "«Maybe when you are older»").exists)
        app.swipeUp()
        sleep(1)
        shot("kid-search")
        let ask = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", words.ask + ": ")).firstMatch
        XCTAssertTrue(ask.waitForExistence(timeout: 5), "the unasked title has a button")
        ask.tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", words.pending)).count >= 2, "the asked title waits for an answer")
        shot("kid-search-asked")
        app.terminate()
    }

    func testTitlePageAsksAParent() throws {
        let app = launch("kid-title")
        let button = app.buttons[words.askParent].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 15))
        shot("kid-title")
        button.tap()
        XCTAssertTrue(text(app, words.pending).waitForExistence(timeout: 8))
        XCTAssertFalse(button.exists, "asked once: no second button")
        shot("kid-title-asked")
        app.terminate()
    }

    func testMyRequests() throws {
        let app = launch("kid-requests")
        XCTAssertTrue(text(app, "Paddington in Peru").waitForExistence(timeout: 15))
        XCTAssertTrue(text(app, words.inLibrary).exists)
        XCTAssertTrue(text(app, words.declined).exists)
        shot("kid-requests")
        app.terminate()
    }

    func testProfileMenuHasMyRequests() throws {
        let app = launch("kid-menu")
        // the avatar's native menu opens to a tap
        let avatar = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", lang == "ru" ? "Профиль: " : "Profile: ")).firstMatch
        XCTAssertTrue(avatar.waitForExistence(timeout: 15), "no avatar button")
        avatar.tap()
        XCTAssertTrue(app.buttons[words.mine].firstMatch.waitForExistence(timeout: 5))
        shot("kid-menu")
        app.buttons[words.mine].firstMatch.tap()
        XCTAssertTrue(text(app, "Paddington in Peru").waitForExistence(timeout: 8))
        app.terminate()
    }
}
