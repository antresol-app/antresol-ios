import XCTest

/// The series page's episodes on the phone and the iPad, in demo mode: a carousel
/// of large cards (the TV app's). A tap on a card plays its episode; its «…» holds
/// saving, «Перейти к серии» and the watched mark; a series with one season has
/// a heading, not the season menu. The row opens at the next episode (the demo's second one).
@MainActor
final class EpisodeCardsUITests: XCTestCase {
    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-VaultDemo", "1", "-VaultScreen", "detail-series", "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        app.launch()
        return app
    }

    /// Scrolls the page until `element` is on screen.
    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        _ = element.waitForExistence(timeout: 10)
        for _ in 0..<5 where !element.isHittable { app.swipeUp() }
    }

    /// An episode's card by its number.
    private func card(_ number: Int, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Смотреть: серия \(number)")).firstMatch
    }

    func testACardPlaysALibraryEpisode() {
        let app = launch()
        let card = self.card(2, in: app)
        reveal(card, in: app)
        XCTAssertTrue(card.isHittable, "no episode card")
        // one season: a heading, no season menu
        XCTAssertFalse(app.buttons["season-menu"].exists)
        card.tap()
        let close = app.buttons["Закрыть плеер"]
        XCTAssertTrue(close.waitForExistence(timeout: 15), "the card did not open the player")
        close.tap()
        XCTAssertTrue(card.waitForExistence(timeout: 10), "the page is not back")
    }

    func testTheFirstCardPlaysToo() {
        let app = launch()
        let second = card(2, in: app), first = card(1, in: app)
        reveal(second, in: app)
        // on a phone the first card is before the row's edge: a swipe brings it in
        if !first.exists || !first.isHittable { second.swipeRight() }
        first.tap()
        XCTAssertTrue(app.buttons["Закрыть плеер"].waitForExistence(timeout: 15), "a tap on the card did not open the player")
    }

    func testTheCardMenuHasTheEpisodesRows() throws {
        let app = launch()
        let second = card(2, in: app)
        reveal(second, in: app)
        let more = app.buttons["episode-more"].firstMatch
        // the card's foot, where «…» sits, may still be under the tab bar
        reveal(more, in: app)
        XCTAssertTrue(more.isHittable, "no «…» on the card")
        more.tap()
        XCTAssertTrue(app.buttons["Перейти к серии"].waitForExistence(timeout: 5), "no «Перейти к серии»")
        // episode 1 of the demo is watched
        XCTAssertTrue(app.buttons["Отметить непросмотренной"].exists, "no watched mark")
    }

    func testGoToEpisodeOpensItsPage() throws {
        let app = launch()
        reveal(card(2, in: app), in: app)
        // the second card's «…» (the demo has its page)
        let more = app.buttons.matching(identifier: "episode-more").element(boundBy: 1)
        XCTAssertTrue(more.waitForExistence(timeout: 5))
        more.tap()
        let go = app.buttons["Перейти к серии"]
        XCTAssertTrue(go.waitForExistence(timeout: 5))
        go.tap()
        XCTAssertTrue(app.staticTexts["Серия 2"].waitForExistence(timeout: 10), "the episode's page did not open")
    }
}
