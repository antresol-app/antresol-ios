import XCTest

/// «Семья»: the other profiles' places under a page's actions, in demo mode (`-VaultFamily 1`:
/// three made-up profiles in the demo film, series, PDF book, audiobook and comic series).
/// The line, the list it opens, «Продолжить с их места» and the player's «Семья» menu. Screens
/// are saved when `SHOTS_DIR` is set (`TEST_RUNNER_SHOTS_DIR`) as `<lang>-family-<screen>.png`;
/// `SHOTS_LANG` is `en` (default) or `ru`.
@MainActor
final class FamilyUITests: XCTestCase {
    private var dir = ""
    private var lang = "en"

    private var words: (family: String, resume: String, watch: String, close: String, yesterday: String) {
        lang == "ru" ? ("Семья", "Продолжить с их места", "Смотреть С1, Э2", "Закрыть", "вчера")
                     : ("Family", "Continue from Their Place", "Play S1, E2", "Close", "yesterday")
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
        app.launchArguments = ["-VaultDemo", "1", "-VaultFamily", "1", "-VaultScreen", screen, "-AppleLanguages", "(\(lang))", "-AppleLocale", locale]
        app.launch()
        return app
    }

    private func shot(_ name: String) {
        guard !dir.isEmpty else { return }
        sleep(1)
        let png = XCUIScreen.main.screenshot().pngRepresentation
        try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(lang)-family-\(name).png"))
    }

    private func text(_ app: XCUIApplication, _ label: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", label)).firstMatch
    }

    /// Whatever carries this accessibility identifier, a button or a combined element.
    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    /// The folded line, scrolled into view when the page is taller than the screen.
    private func line(_ app: XCUIApplication) -> XCUIElement {
        let line = element(app, "family-line")
        XCTAssertTrue(line.waitForExistence(timeout: 20), "no «Семья» line")
        return line
    }

    func testFilmLineAndList() throws {
        let app = launch("detail-movie")
        let line = line(app)
        XCTAssertTrue(line.label.hasPrefix(words.family), line.label)
        // the most recent first, the rest counted
        XCTAssertTrue(line.label.contains("Alex"), line.label)
        XCTAssertTrue(line.label.contains(lang == "ru" ? "ещё 2" : "2 more"), line.label)
        shot("film")
        line.tap()
        XCTAssertTrue(text(app, "Alex").waitForExistence(timeout: 8))
        XCTAssertTrue(text(app, "Sam").exists && text(app, "Kim").exists)
        XCTAssertTrue(text(app, lang == "ru" ? "34 мин из 1 ч 50 мин" : "34 min of 1 hr 50 min").exists)
        // Alex and Kim have a place to continue from; Sam finished the film
        XCTAssertTrue(element(app, "family-jump-2").exists && element(app, "family-jump-4").exists)
        XCTAssertFalse(element(app, "family-jump-3").exists, "a finished profile has nothing to continue")
        XCTAssertEqual(element(app, "family-jump-2").label.hasPrefix(words.resume), true)
        // minimal text: no explanation under the list
        XCTAssertFalse(text(app, lang == "ru" ? "прогресс сохранится" : "your progress is saved").exists, "a note under the list")
        shot("film-list")
        app.terminate()
    }

    func testContinuingFromTheirPlaceOpensThePlayer() throws {
        let app = launch("detail-movie")
        line(app).tap()
        let jump = element(app, "family-jump-2")
        XCTAssertTrue(jump.waitForExistence(timeout: 8))
        jump.tap()
        // the list closes, then the player opens
        XCTAssertTrue(app.buttons["player-more"].firstMatch.waitForExistence(timeout: 20), "the player did not open")
        XCTAssertFalse(element(app, "family-jump-2").exists)
        shot("film-playing")
        app.terminate()
    }

    func testSeriesLineShowsEpisodesAndNextOnes() throws {
        let app = launch("detail-series")
        let line = line(app)
        XCTAssertTrue(line.label.contains(lang == "ru" ? "С1, Э2 · 17 мин" : "S1, E2 · 17 min"), line.label)
        shot("series")
        line.tap()
        XCTAssertTrue(text(app, "Alex").waitForExistence(timeout: 8))
        // Sam finished the episode before: «Далее», and a button that plays it without taking anyone's place
        XCTAssertTrue(text(app, lang == "ru" ? "Далее: С1, Э2" : "Up next: S1, E2").exists)
        XCTAssertTrue(element(app, "family-jump-3").label.hasPrefix(words.watch), element(app, "family-jump-3").label)
        XCTAssertTrue(text(app, lang == "ru" ? "Всё просмотрено" : "All watched").exists)
        XCTAssertFalse(element(app, "family-jump-4").exists)
        shot("series-list")
        element(app, "family-jump-2").tap()
        XCTAssertTrue(app.buttons["player-more"].firstMatch.waitForExistence(timeout: 20), "the player did not open")
        app.terminate()
    }

    func testThePlayersMenuHasFamily() throws {
        let app = launch("player")
        let more = app.buttons["player-more"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 20))
        // «…» › «Семья»: the family's places sit in their own submenu
        func openFamily() {
            more.tap()
            let family = app.buttons["player-menu-family"].firstMatch
            XCTAssertTrue(family.waitForExistence(timeout: 8), "no «Семья» row in «…»")
            sleep(1) // a tap while the menu still opens is lost
            family.tap()
        }
        openFamily()
        // the menu's rows are found by their words: Alex at 34:00, Kim at 5:00; Sam finished, so no row
        func row(_ name: String) -> XCUIElement {
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
        }
        let alex = row("Alex")
        XCTAssertTrue(alex.waitForExistence(timeout: 8), "no profiles in «…» › «Семья»")
        XCTAssertTrue(row("Kim").exists)
        XCTAssertFalse(row("Sam").exists, "a profile that finished has no place to look at")
        XCTAssertTrue(alex.label.contains("34:00"), alex.label)
        shot("player-menu")
        alex.tap()
        // after the jump the menu offers the way back
        openFamily()
        let back = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", lang == "ru" ? "Вернуться к" : "Back to")).firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 8), "no way back after the jump")
        shot("player-menu-back")
        back.tap()
        sleep(1)
        openFamily()
        XCTAssertTrue(row("Alex").waitForExistence(timeout: 8))
        XCTAssertFalse(back.exists, "the way back stays after it was taken")
        app.terminate()
    }

    func testBookLineAndReading() throws {
        let app = launch("book-detail")
        let line = line(app)
        XCTAssertTrue(line.label.contains(lang == "ru" ? "стр. 12 из 40" : "p. 12 of 40"), line.label)
        shot("book")
        line.tap()
        XCTAssertTrue(element(app, "family-jump-2").waitForExistence(timeout: 8))
        shot("book-list")
        element(app, "family-jump-2").tap()
        XCTAssertTrue(app.buttons[words.close].firstMatch.waitForExistence(timeout: 20), "the reader did not open")
        app.terminate()
    }

    func testAudiobookLine() throws {
        let app = launch("audiobook")
        let line = line(app)
        XCTAssertTrue(line.label.contains("Alex"), line.label)
        shot("audiobook")
        line.tap()
        XCTAssertTrue(element(app, "family-jump-2").waitForExistence(timeout: 8))
        shot("audiobook-list")
        app.terminate()
    }

    func testComicSeriesLine() throws {
        let app = launch("comic-series")
        let line = line(app)
        XCTAssertTrue(line.label.contains(lang == "ru" ? "Том 1" : "Vol. 1"), line.label)
        shot("comic")
        line.tap()
        XCTAssertTrue(element(app, "family-jump-2").waitForExistence(timeout: 8))
        shot("comic-list")
        app.terminate()
    }

    /// Without the flag (a profile nobody else watches with) the pages have no line.
    func testNothingWhenNobodyElseHasProgress() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-VaultDemo", "1", "-VaultScreen", "detail-movie", "-AppleLanguages", "(\(lang))"]
        app.launch()
        XCTAssertTrue(app.staticTexts.firstMatch.waitForExistence(timeout: 20))
        sleep(5)
        XCTAssertFalse(element(app, "family-line").exists)
        shot("none")
        app.terminate()
    }
}
