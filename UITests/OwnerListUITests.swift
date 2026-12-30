import XCTest

/// The owner's list of 2026-11-15 on the phone, in demo mode: «Продолжить»
/// resumes on a tap and offers «Перейти к серии» on a long press; the item page
/// has «Трейлер» (a chooser with two). `SHOTS_DIR` (`TEST_RUNNER_SHOTS_DIR`)
/// saves `owner-<step>.png` there.
@MainActor
final class OwnerListUITests: XCTestCase {
    private func launch(_ screen: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-VaultDemo", "1", "-VaultScreen", screen, "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        app.launch()
        return app
    }

    private func shot(_ name: String) throws {
        guard let dir = ProcessInfo.processInfo.environment["SHOTS_DIR"], !dir.isEmpty else { return }
        let png = XCUIScreen.main.screenshot().pngRepresentation
        try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("owner-\(name).png"))
    }

    func testContinueLongPressOpensDetails() throws {
        let app = launch("home")
        // the episode on «Продолжить» (its label: title, then «Fixture Show · …»)
        let card = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Fixture Show · ")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        try shot("home")
        // at the card's corner: a finger left over a row of the menu keeps that row lit and the next tap is lost
        card.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.1)).press(forDuration: 1.2)
        // the menu's «Перейти к серии» (an episode's page; a film's is «Подробнее»), not the hero's «Подробнее»;
        // the rows inside a menu section carry no identifier, so by their words
        let details = app.buttons["Перейти к серии"]
        XCTAssertTrue(details.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["continue-resume"].exists)
        try shot("continue-menu")
        details.tap()
        // the episode's own page: its eyebrow names the series and episode
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Сезон 1, серия 2")).firstMatch.waitForExistence(timeout: 10))
        try shot("continue-details")
    }

    /// A watched film on «Недавно добавленные»: the eye and dimmed art.
    func testWatchedCardOnHome() throws {
        let app = launch("home")
        let watched = app.buttons.matching(NSPredicate(format: "value == %@", "Просмотрено")).firstMatch
        XCTAssertTrue(watched.waitForExistence(timeout: 10))
        app.swipeUp()
        sleep(2)
        try shot("home-watched")
    }

    func testTrailerChooser() throws {
        let app = launch("detail-movie")
        // the trailers are in «…» (one row of the pill, «+» and «…»)
        let trailer = app.buttons["item-more"]
        XCTAssertTrue(trailer.waitForExistence(timeout: 10))
        try shot("detail-movie")
        trailer.tap()
        XCTAssertTrue(app.buttons["Official Trailer"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Teaser"].exists)
        try shot("trailer-menu")
        // the cast: the photo and the silhouette under the fold
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap()
        sleep(1)
        app.swipeUp()
        sleep(2)
        try shot("detail-movie-cast")
    }

    func testSeriesTrailerAndEpisodes() throws {
        let app = launch("detail-series")
        // one trailer: a plain «Трейлер» row in «…»
        let more = app.buttons["item-more"]
        XCTAssertTrue(more.waitForExistence(timeout: 10))
        more.tap()
        // by its words: a row inside a menu section carries no identifier
        XCTAssertTrue(app.buttons["Трейлер"].waitForExistence(timeout: 5))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap()
        sleep(1)
        try shot("detail-series")
    }

    /// A trailer the server plays: the player opens at once on its name and
    /// a spinner (the demo server is busy once, then slow), then plays; ✕
    /// closes it.
    func testTrailerPlaysInApp() throws {
        let app = launch("detail-movie")
        let trailer = app.buttons["item-more"]
        XCTAssertTrue(trailer.waitForExistence(timeout: 10))
        trailer.tap()
        let official = app.buttons["Official Trailer"]
        XCTAssertTrue(official.waitForExistence(timeout: 5))
        official.tap()
        XCTAssertTrue(app.staticTexts["Official Trailer"].waitForExistence(timeout: 3), "the name shows while loading")
        try shot("trailer-loading")
        // the demo clip is short: look while it plays
        XCTAssertTrue(app.staticTexts["Official Trailer"].waitForNonExistence(timeout: 10), "the trailer starts")
        sleep(1)
        try shot("trailer-playing")
        // ✕ closes it; the 2 s demo clip may have ended (and closed it) first
        let close = app.buttons["trailer-close"]
        if close.exists { close.tap() }
        XCTAssertTrue(app.buttons["item-more"].waitForExistence(timeout: 5), "the trailer closes")
        XCTAssertFalse(close.exists)
    }

    /// The server could not fetch the teaser: the error with «Повторить»,
    /// which asks again; ✕ closes it.
    func testTrailerErrorAndRetry() throws {
        let app = launch("detail-movie")
        let trailer = app.buttons["item-more"]
        XCTAssertTrue(trailer.waitForExistence(timeout: 10))
        trailer.tap()
        let teaser = app.buttons["Teaser"]
        XCTAssertTrue(teaser.waitForExistence(timeout: 5))
        teaser.tap()
        let retry = app.buttons["Повторить"]
        XCTAssertTrue(retry.waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["Не удалось получить трейлер с видеосайта. Попробуйте позже."].exists, "the server's message")
        try shot("trailer-error")
        retry.tap()
        XCTAssertTrue(app.staticTexts["Teaser"].waitForExistence(timeout: 3), "loading again")
        XCTAssertTrue(retry.waitForExistence(timeout: 15))
        app.buttons["Закрыть"].firstMatch.tap()
        XCTAssertTrue(trailer.waitForExistence(timeout: 5))
    }

    /// A trailer the server does not play: the site's embedded player, in
    /// the app (needs the internet).
    func testTrailerEmbedded() throws {
        let app = launch("detail-series")
        let trailer = app.buttons["item-more"]
        XCTAssertTrue(trailer.waitForExistence(timeout: 10))
        trailer.tap()
        let row = app.buttons["Трейлер"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 10))
        sleep(8)
        try shot("trailer-embed")
        let text = app.webViews.firstMatch.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " | ")
        XCTAssertFalse(text.contains("153"), "the embed is refused without a referrer: \(text)")
        app.buttons["trailer-close"].tap()
        XCTAssertTrue(trailer.waitForExistence(timeout: 5))
    }
}
