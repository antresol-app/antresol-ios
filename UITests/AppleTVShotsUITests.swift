import XCTest

/// The series page, the quality sheet and the «Продолжить» menu against the TV app's (owner
/// round 12.12), in demo mode. Skipped unless `SHOTS_DIR` is set (`TEST_RUNNER_SHOTS_DIR`);
/// `SHOTS_ORIENT=landscape` turns an iPad on its side (`TEST_RUNNER_SHOTS_ORIENT`),
/// `SHOTS_LANG=en` shoots in English. Files: `<phone|pad-portrait|pad-landscape>-<what>.png`.
@MainActor
final class AppleTVShotsUITests: XCTestCase {
    private var dir = ""
    private var kind = ""
    private var english = false

    override func setUpWithError() throws {
        let env = ProcessInfo.processInfo.environment
        guard let dir = env["SHOTS_DIR"], !dir.isEmpty else { throw XCTSkip("SHOTS_DIR not set") }
        self.dir = dir
        english = env["SHOTS_LANG"] == "en"
        if UIDevice.current.userInterfaceIdiom == .pad {
            let landscape = env["SHOTS_ORIENT"] == "landscape"
            XCUIDevice.shared.orientation = landscape ? .landscapeLeft : .portrait
            kind = landscape ? "pad-landscape" : "pad-portrait"
        } else {
            kind = "phone"
        }
    }

    private func launch(_ screen: String, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        let language = english ? ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"] : ["-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        app.launchArguments = ["-VaultDemo", "1", "-VaultScreen", screen] + language + extra
        app.launch()
        return app
    }

    /// A menu row by its words (the identifiers do not reach every menu).
    private func row(_ ru: String, _ en: String, in app: XCUIApplication) -> XCUIElement {
        let label = english ? en : ru
        let button = app.buttons[label].firstMatch
        if button.waitForExistence(timeout: 2) { return button }
        return app.descendants(matching: .any).matching(NSPredicate(format: "label == %@ OR identifier == %@", label, label)).firstMatch
    }

    /// The screen upright whatever the sideways turn of the pixels (an iPad on its side).
    private func shot(_ name: String) throws {
        let suffix = english ? "-en" : ""
        let image = XCUIScreen.main.screenshot().image
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        let png = UIGraphicsImageRenderer(size: image.size, format: format).pngData { _ in image.draw(at: .zero) }
        try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(kind)-\(name)\(suffix).png"))
    }

    /// The page at rest, then scrolled a step at a time: the episodes' carousel, the action row going under the bar.
    func testSeriesPage() throws {
        let app = launch("detail-series")
        XCTAssertTrue(app.buttons["episode-play"].firstMatch.waitForExistence(timeout: 15))
        sleep(2)
        try shot("series-1-top")
        for step in 2...4 {
            app.swipeUp(velocity: .slow)
            sleep(2)
            try shot("series-\(step)-scrolled")
        }
    }

    /// The ↓ at the top right of the bar, then «Скачать сезон 1», opens the quality sheet for the season.
    func testSeasonDownloadIsInTheBar() throws {
        let app = launch("detail-series")
        // the bar's ↓ opens the title's downloads; «Скачать сезон 1» is its first row
        let bar = app.buttons["title-downloads"]
        XCTAssertTrue(bar.waitForExistence(timeout: 15), "no downloads button in the bar")
        XCTAssertTrue(bar.isHittable)
        bar.tap()
        let download = row("Скачать сезон 1", "Download Season 1", in: app)
        XCTAssertTrue(download.waitForExistence(timeout: 5), "no «Скачать сезон 1» behind the ↓")
        download.tap()
        XCTAssertTrue(app.navigationBars.firstMatch.waitForExistence(timeout: 5))
        sleep(2)
        try shot("series-season-download-sheet")
    }

    /// Data Saver on: every row has the download arrow, 480p is the default; the sheet opens tall enough.
    func testQualitySheetWithDataSaver() throws {
        let app = launch("video-quality", extra: ["-vault.player.dataSaver", "YES"])
        XCTAssertTrue(app.staticTexts[english ? "Quality" : "Качество"].firstMatch.waitForExistence(timeout: 20))
        sleep(2)
        try shot("quality-sheet-datasaver")
    }

    func testQualitySheetWithoutDataSaver() throws {
        let app = launch("video-quality")
        XCTAssertTrue(app.staticTexts[english ? "Quality" : "Качество"].firstMatch.waitForExistence(timeout: 20))
        sleep(2)
        try shot("quality-sheet")
    }

    /// A long press on the episode of «Продолжить»: the TV app's menu; «Сохранить на устройство» asks for the quality.
    func testContinueMenu() throws {
        let app = launch("home")
        let card = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Fixture Show · ")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 15))
        // at the card's corner: a finger left over a row of the menu keeps that row lit and the next tap is lost
        card.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.1)).press(forDuration: 1.2)
        let save = row("Сохранить на устройство", "Save to Device", in: app)
        XCTAssertTrue(save.waitForExistence(timeout: 5), "no copy row")
        XCTAssertTrue(row("Перейти к серии", "Go to Episode", in: app).exists, "no «Go to Episode»")
        XCTAssertTrue(row("Перейти к сериалу", "Go to Show", in: app).exists, "no «Go to Show»")
        XCTAssertTrue(row("Отметить просмотренной", "Mark as Watched", in: app).exists, "no mark")
        sleep(1)
        try shot("continue-menu")
        save.tap()
        XCTAssertTrue(app.staticTexts[english ? "Quality" : "Качество"].firstMatch.waitForExistence(timeout: 10), "no quality sheet over Home")
        sleep(2)
        try shot("continue-save-sheet")
    }

    /// «Продолжить» as the TV app's cards: the words over the art, ▶ С1, Э2 · 48 мин, the ↓ of a
    /// saved one, the «•••» that opens the card's menu. «home-saving»: the demo's saved copies are on the device.
    func testContinueCards() throws {
        let app = launch("home-saving")
        let card = app.buttons["continue-card"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 15))
        // the shelf under the hero, in the middle of the screen
        for _ in 0..<4 where card.frame.maxY > app.frame.height * 0.75 {
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.6))
            from.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.35)),
                       withVelocity: .slow, thenHoldForDuration: 0.5)
            sleep(1)
        }
        sleep(2)
        try shot("continue-cards")
        let more = app.buttons["continue-more"].firstMatch
        XCTAssertTrue(more.exists, "no «•••» on the card")
        more.tap()
        XCTAssertTrue(row("Перейти к сериалу", "Go to Show", in: app).waitForExistence(timeout: 5), "the «•••» opened no menu")
        XCTAssertTrue(row("Отметить просмотренной", "Mark as Watched", in: app).exists, "no mark")
        sleep(1)
        try shot("continue-more-menu")
        // the menu away, then the shelf along: the long titles and the saved one further on
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15)).tap()
        sleep(1)
        // along the shelf's row (the first card leaves the screen after a swipe)
        let row = card.frame.midY / app.frame.height
        for step in 1...2 {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: row))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: row)),
                       withVelocity: .slow, thenHoldForDuration: 0.5)
            sleep(2)
            try shot("continue-cards-\(step + 1)")
        }
    }

    func testGoToShowOpensTheSeries() throws {
        let app = launch("home")
        let card = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Fixture Show · ")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 15))
        // at the card's corner: a finger left over a row of the menu keeps that row lit and the next tap is lost
        card.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.1)).press(forDuration: 1.2)
        let show = row("Перейти к сериалу", "Go to Show", in: app)
        XCTAssertTrue(show.waitForExistence(timeout: 5))
        sleep(1)
        show.tap()
        let opened = app.buttons["episode-play"].firstMatch.waitForExistence(timeout: 15)
        if !opened { try shot("go-to-show-failed") }
        XCTAssertTrue(opened, "the series page did not open")
    }

    /// A series page long enough to scroll (large text): the action row goes up under the bar's back button.
    func testActionRowUnderTheBar() throws {
        let app = launch("detail-series", extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])
        XCTAssertTrue(app.buttons["episode-play"].firstMatch.waitForExistence(timeout: 15))
        sleep(2)
        try shot("under-bar-0")
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.75))
        let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.60))
        for step in 1...7 {
            from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.5)
            sleep(1)
            try shot("under-bar-\(step)")
        }
    }
}
