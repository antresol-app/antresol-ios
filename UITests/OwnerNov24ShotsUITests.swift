import XCTest

/// Screens of the owner's 2026-11-24 round, shot in demo mode for a look
/// (skipped unless `SHOTS_DIR` is set, `TEST_RUNNER_SHOTS_DIR`): «Кино»
/// scrolled at the top (frames of the bounce), its ⇅ menu, the movie and
/// series action rows and «…», the trailer's controls, «Поиск» before
/// typing and a genre, the home hero, the guide, «Кто смотрит?» with 1, 3
/// and 5 profiles, «Настройки» → «Календарь». `SHOTS_LANG` is `en`
/// (default) or `ru`; files are `<lang>-<screen>.png`.
@MainActor
final class OwnerNov24ShotsUITests: XCTestCase {
    private var dir = ""
    private var lang = "en"

    private func launch(_ screen: String, _ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        let locale = lang == "ru" ? "ru_RU" : "en_US"
        app.launchArguments = ["-VaultDemo", "1", "-VaultScreen", screen, "-AppleLanguages", "(\(lang))", "-AppleLocale", locale] + extra
        app.launch()
        sleep(4)
        return app
    }

    private func shot(_ name: String) {
        let png = XCUIScreen.main.screenshot().pngRepresentation
        try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(lang)-\(name).png"))
    }

    override func setUp() {
        let env = ProcessInfo.processInfo.environment
        dir = env["SHOTS_DIR"] ?? ""
        lang = env["SHOTS_LANG"] ?? "en"
    }

    private func skipUnlessShots() throws {
        if dir.isEmpty { throw XCTSkip("SHOTS_DIR not set") }
    }

    private func drag(_ app: XCUIApplication, from: CGFloat, to: CGFloat, hold: TimeInterval = 0.05, x: CGFloat = 0.5) {
        app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: from))
            .press(forDuration: hold, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: to)))
    }

    /// «Кино» at the top: a pull down and back, a short scroll up and back (the flicker was there).
    func test1Movies() throws {
        try skipUnlessShots()
        let app = launch("movies")
        shot("movies")
        drag(app, from: 0.4, to: 0.6)
        for i in 0..<4 { shot("movies-bounce-\(i)") }
        sleep(1)
        drag(app, from: 0.6, to: 0.45)
        for i in 0..<4 { shot("movies-up-\(i)") }
        sleep(1)
        shot("movies-up")
        drag(app, from: 0.45, to: 0.7)
        sleep(1)
        let sort = app.buttons[lang == "ru" ? "Сортировка" : "Sort"].firstMatch
        if sort.waitForExistence(timeout: 3) {
            sort.tap()
            sleep(1)
            shot("movies-menu")
            let show = app.buttons[lang == "ru" ? "Показать" : "Show"].firstMatch
            if show.waitForExistence(timeout: 2) {
                show.tap()
                sleep(1)
                shot("movies-menu-show")
                app.buttons[lang == "ru" ? "Сериалы" : "Shows"].firstMatch.tap()
                sleep(2)
                shot("movies-shows")
                // back to all for the next runs
                sort.tap()
                sleep(1)
                app.buttons[lang == "ru" ? "Показать" : "Show"].firstMatch.tap()
                sleep(1)
                app.buttons[lang == "ru" ? "Все" : "All"].firstMatch.tap()
                sleep(1)
            }
        }
        app.terminate()
    }

    func test2ActionRow() throws {
        try skipUnlessShots()
        var app = launch("detail-movie", ["-VaultLongFilm"])
        shot("detail-movie-resume")
        app.terminate()
        for screen in ["detail-movie", "detail-series"] {
            app = launch(screen)
            shot(screen)
            let more = app.buttons["item-more"]
            if more.waitForExistence(timeout: 5) {
                more.tap()
                sleep(1)
                shot(screen + "-more")
            }
            app.terminate()
        }
    }

    /// The trailer the server plays: a tap shows the player's controls; they hide again.
    func test3Trailer() throws {
        try skipUnlessShots()
        let app = launch("detail-movie")
        let more = app.buttons["item-more"]
        XCTAssertTrue(more.waitForExistence(timeout: 10))
        more.tap()
        let official = app.buttons["Official Trailer"]
        XCTAssertTrue(official.waitForExistence(timeout: 5))
        official.tap()
        // the demo answers after a busy retry and a pause, then plays a short clip
        let video = app.descendants(matching: .any)["trailer-video"]
        XCTAssertTrue(video.waitForExistence(timeout: 10))
        shot("trailer-playing")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        usleep(400_000)
        shot("trailer-controls")
        sleep(4)
        shot("trailer-controls-hidden")
        app.terminate()
    }

    func test4Search() throws {
        try skipUnlessShots()
        let app = launch("search-browse")
        shot("search")
        let tile = app.buttons.matching(identifier: "search-category").element(boundBy: 2)
        if tile.waitForExistence(timeout: 5) {
            tile.tap()
            sleep(2)
            shot("search-genre")
        }
        app.terminate()
    }

    func test5Home() throws {
        try skipUnlessShots()
        let app = launch("home")
        shot("home")
        drag(app, from: 0.8, to: 0.3)
        sleep(2)
        shot("home-scrolled")
        app.terminate()
    }

    func test6Guide() throws {
        try skipUnlessShots()
        var app = launch("tv-guide")
        sleep(2)
        shot("tv-guide")
        // the timeline dragged by finger: «Сейчас» shows
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.5)))
        sleep(2)
        shot("tv-guide-later")
        let now = app.buttons["guide-now"]
        if now.waitForExistence(timeout: 3) {
            now.tap()
            sleep(2)
            shot("tv-guide-back")
        }
        let title = app.buttons["tab-title-menu"]
        if title.waitForExistence(timeout: 3) {
            title.tap()
            sleep(1)
            shot("tv-title-menu")
        }
        app.terminate()
        app = launch("tv")
        shot("tv-channels")
        app.terminate()
    }

    func test7Profiles() throws {
        try skipUnlessShots()
        for n in [1, 3, 5] {
            let app = launch("switch-profile", ["-VaultProfiles", String(n)])
            shot("profiles-\(n)")
            app.terminate()
        }
    }

    func test8Calendar() throws {
        try skipUnlessShots()
        let app = launch("settings")
        shot("settings")
        let row = app.buttons["settings-calendar"].firstMatch
        if row.waitForExistence(timeout: 5) {
            row.tap()
            sleep(2)
            shot("calendar")
        }
        app.terminate()
    }

    /// A swipe down closes the film player and the channel (on its picture), as ✕ does.
    func test9SwipeDown() throws {
        try skipUnlessShots()
        for (screen, from) in [("player", 0.35), ("live", 0.12)] {
            let app = launch(screen)
            shot(screen + "-open")
            // beside the picture's centre buttons
            drag(app, from: from, to: 0.9, hold: 0.1, x: 0.3)
            sleep(2)
            shot(screen + "-swiped")
            XCTAssertFalse(app.buttons["Close Player"].exists || app.buttons["Закрыть плеер"].exists, "\(screen) still open")
            app.terminate()
        }
    }

    private func edgeSwipe(_ app: XCUIApplication) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.005, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.52)))
        sleep(2)
    }

    /// The left-edge swipe goes back everywhere: «Сменить профиль», a page of «Настройки»,
    /// a title's page, a genre of «Поиск».
    func test10EdgeSwipeBack() throws {
        try skipUnlessShots()
        var app = launch("switch-profile")
        edgeSwipe(app)
        shot("edge-switch-profile")
        XCTAssertTrue(app.buttons["Movies"].exists || app.buttons["Кино"].exists, "the picker did not go back")
        app.terminate()

        app = launch("settings")
        // near the end of the list, which builds its rows as they scroll in
        let address = app.buttons["settings-address"].firstMatch
        for _ in 0..<4 where !(address.exists && address.isHittable) { app.swipeUp() }
        XCTAssertTrue(address.waitForExistence(timeout: 5))
        address.tap()
        sleep(2)
        edgeSwipe(app)
        shot("edge-settings-page")
        XCTAssertTrue(app.buttons["settings-address"].firstMatch.waitForExistence(timeout: 3), "the settings page did not go back")
        app.terminate()

        app = launch("detail-movie")
        XCTAssertTrue(app.buttons["item-more"].waitForExistence(timeout: 5))
        edgeSwipe(app)
        shot("edge-detail")
        XCTAssertFalse(app.buttons["item-more"].exists, "the title's page did not go back")
        app.terminate()

        app = launch("search-browse")
        let tile = app.buttons.matching(identifier: "search-category").element(boundBy: 2)
        XCTAssertTrue(tile.waitForExistence(timeout: 5))
        tile.tap()
        sleep(2)
        edgeSwipe(app)
        shot("edge-genre")
        XCTAssertTrue(app.buttons.matching(identifier: "search-category").firstMatch.waitForExistence(timeout: 3), "the genre did not go back")
        app.terminate()
    }
}
