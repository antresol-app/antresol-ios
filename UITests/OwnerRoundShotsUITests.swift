import XCTest

/// Screens of the owner's 2026-11-23 round, shot in demo mode for a look
/// (skipped unless `SHOTS_DIR` is set, `TEST_RUNNER_SHOTS_DIR`): the way
/// picker's source and quality lists, the profile menu and «Настройки», the
/// movie page's action row, the tab roots scrolled, the card zoom into a page
/// and back by an edge swipe, the players' top buttons with their frames
/// (`<prefix>-<screen>-buttons.txt`: label, then x y w h in points).
/// `SHOTS_LANG` is `en` (default) or `ru`; files are `<lang>-<phone>-<screen>.png`.
@MainActor
final class OwnerRoundShotsUITests: XCTestCase {
    private var dir = ""
    private var lang = "en"

    private func launch(_ screen: String) -> XCUIApplication {
        let app = XCUIApplication()
        let locale = lang == "ru" ? "ru_RU" : "en_US"
        app.launchArguments = ["-VaultDemo", "1", "-VaultScreen", screen, "-AppleLanguages", "(\(lang))", "-AppleLocale", locale]
        app.launch()
        sleep(4)
        return app
    }

    private func shot(_ name: String) {
        let png = XCUIScreen.main.screenshot().pngRepresentation
        try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(lang)-\(name).png"))
    }

    private func frames(_ app: XCUIApplication, _ name: String, maxY: CGFloat) {
        var lines: [String] = []
        for b in app.buttons.allElementsBoundByIndex where b.exists && b.frame.minY < maxY && b.frame.width > 0 {
            let f = b.frame
            lines.append("\(b.label.isEmpty ? b.identifier : b.label)\t\(f.minX) \(f.minY) \(f.width) \(f.height)")
        }
        try? lines.joined(separator: "\n").write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(lang)-\(name)-buttons.txt"),
                                                 atomically: true, encoding: .utf8)
    }

    private func swipeUp(_ app: XCUIApplication) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)))
        sleep(2)
    }

    override func setUp() {
        let env = ProcessInfo.processInfo.environment
        dir = env["SHOTS_DIR"] ?? ""
        lang = env["SHOTS_LANG"] ?? "en"
    }

    private func skipUnlessShots() throws {
        if dir.isEmpty { throw XCTSkip("SHOTS_DIR not set") }
    }

    func test1WayPicker() throws {
        try skipUnlessShots()
        for screen in ["way-source", "way-quality"] {
            let app = launch(screen)
            sleep(2)
            shot(screen)
            app.terminate()
        }
    }

    func test2SettingsAndMenu() throws {
        try skipUnlessShots()
        let app = launch("menu")
        // the avatar's native menu opens only to a tap
        let avatar = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", lang == "ru" ? "Профиль: " : "Profile: ")).firstMatch
        XCTAssertTrue(avatar.waitForExistence(timeout: 10), "no avatar button")
        avatar.tap()
        sleep(1)
        shot("menu")
        let settings = app.buttons[lang == "ru" ? "Настройки" : "Settings"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 5), "no «Настройки» row")
        settings.tap()
        sleep(3)
        shot("settings")
        swipeUp(app)
        shot("settings-end")
        // the last rows, built as they scroll in: «Адрес вне дома», then «О приложении»
        let address = app.buttons["settings-address"].firstMatch
        for _ in 0..<4 where !(address.exists && address.isHittable) { swipeUp(app) }
        XCTAssertTrue(address.waitForExistence(timeout: 3), "no «Адрес вне дома» row")
        address.tap()
        sleep(2)
        shot("settings-address")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        sleep(1)
        let about = app.buttons["settings-about"].firstMatch
        for _ in 0..<4 where !(about.exists && about.isHittable) { swipeUp(app) }
        XCTAssertTrue(about.waitForExistence(timeout: 3), "no «О приложении» row")
        about.tap()
        sleep(2)
        shot("settings-about")
        app.terminate()
    }

    func test3ActionRow() throws {
        try skipUnlessShots()
        for screen in ["detail-movie", "detail-series"] {
            let app = launch(screen)
            shot(screen)
            app.terminate()
        }
    }

    func test4ScrolledTabs() throws {
        try skipUnlessShots()
        for screen in ["movies", "tv", "music-home", "books-home"] {
            let app = launch(screen)
            shot(screen)
            swipeUp(app)
            shot(screen + "-scrolled")
            app.terminate()
        }
    }

    func test5Zoom() throws {
        try skipUnlessShots()
        let app = launch("movies")
        let poster = app.scrollViews.firstMatch.buttons.element(boundBy: 2)
        XCTAssertTrue(poster.waitForExistence(timeout: 5))
        poster.tap()
        usleep(120_000)
        shot("zoom-mid")
        sleep(2)
        shot("zoom-page")
        // the interactive way back: a swipe from the left edge
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.55)))
        usleep(150_000)
        shot("zoom-back-mid")
        sleep(2)
        shot("zoom-back")
        XCTAssertTrue(poster.isHittable, "the edge swipe did not bring the grid back")
        // and a swipe down (the zoom's own dismissal)
        poster.tap()
        sleep(2)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)))
        sleep(2)
        shot("zoom-down-back")
        app.terminate()
    }

    func test6PlayerTop() throws {
        try skipUnlessShots()
        for screen in ["live", "player"] {
            let app = launch(screen)
            shot(screen)
            frames(app, screen, maxY: 160)
            app.terminate()
        }
    }
}
