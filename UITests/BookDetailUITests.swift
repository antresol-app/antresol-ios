import XCTest

/// A book's page (demo data, no server): «Продолжить» opens the reader,
/// before and after «Подробнее» unfolds the description.
@MainActor
final class BookDetailUITests: XCTestCase {
    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-VaultDemo", "1", "-AppleLanguages", "(ru)", "-VaultScreen", "book-detail"]
        app.launch()
        return app
    }

    private func continueButton(_ app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Продолжить' OR label BEGINSWITH 'Читать'")).firstMatch
    }

    func testContinueOpensTheReader() {
        let app = launch()
        let go = continueButton(app)
        XCTAssertTrue(go.waitForExistence(timeout: 10), "no «Продолжить»")
        go.tap()
        XCTAssertTrue(app.buttons["Закрыть"].waitForExistence(timeout: 10), "the reader did not open")
    }

    func testContinueStillOpensTheReaderAfterUnfolding() {
        let app = launch()
        let more = app.buttons["Подробнее"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 10), "no «Подробнее» under the description")
        more.tap()
        XCTAssertTrue(app.buttons["Свернуть"].waitForExistence(timeout: 5), "the description did not unfold")
        let go = continueButton(app)
        XCTAssertTrue(go.exists, "no «Продолжить»")
        go.tap()
        XCTAssertTrue(app.buttons["Закрыть"].waitForExistence(timeout: 10), "the reader did not open after «Подробнее»")
    }

    /// «Подробнее», the book, ✕, then «Продолжить» again.
    func testContinueAgainAfterClosingTheReader() {
        let app = launch()
        let more = app.buttons["Подробнее"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 10), "no «Подробнее» under the description")
        more.tap()
        let go = continueButton(app)
        XCTAssertTrue(go.waitForExistence(timeout: 5))
        go.tap()
        let close = app.buttons["Закрыть"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 10), "the reader did not open")
        sleep(2)
        if !close.isHittable { app.tap() }
        close.tap()
        let again = continueButton(app)
        XCTAssertTrue(again.waitForExistence(timeout: 10), "back on the page: no «Продолжить»")
        sleep(1)
        again.tap()
        XCTAssertTrue(app.buttons["Закрыть"].firstMatch.waitForExistence(timeout: 10), "the reader did not open the second time")
    }
}
