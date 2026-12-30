import XCTest

/// The reader's tap zones on a real touch screen (demo book, no server),
/// like Apple Books: only the edges turn the page; a tap anywhere between,
/// the middle of either column of an iPad spread included, shows or hides
/// the controls.
@MainActor
final class ReaderTapZonesUITests: XCTestCase {
    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
        super.tearDown()
    }

    private func launch(_ orientation: UIDeviceOrientation) -> XCUIApplication {
        XCUIDevice.shared.orientation = orientation
        let app = XCUIApplication()
        app.launchArguments = ["-VaultDemo", "1", "-AppleLanguages", "(ru)", "-VaultScreen", "reader-page"]
        app.launch()
        XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 15), "the reader did not open")
        // «Открываем книгу» has its own ✕; the book then lays out with the controls hidden
        _ = app.buttons["Закрыть"].firstMatch.waitForNonExistence(timeout: 20)
        sleep(1)
        return app
    }

    private func tap(_ app: XCUIApplication, x: CGFloat) {
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.5)).tap()
        sleep(1)
    }

    private func controlsShown(_ app: XCUIApplication) -> Bool {
        app.buttons["Закрыть"].firstMatch.exists
    }

    private func position(_ app: XCUIApplication) -> String {
        app.buttons["Позиция в книге"].firstMatch.value as? String ?? ""
    }

    private func checkZones(_ orientation: UIDeviceOrientation) {
        let app = launch(orientation)
        XCTAssertFalse(controlsShown(app), "controls up while reading")
        // the middle of the first column (a spread's left page on an iPad in landscape)
        tap(app, x: 0.3)
        XCTAssertTrue(controlsShown(app), "a tap in the middle of the left column did not show the controls")
        let before = position(app)
        XCTAssertFalse(before.isEmpty, "no page counter")
        tap(app, x: 0.3)
        XCTAssertFalse(controlsShown(app), "a second tap did not hide the controls")
        // the middle of the second column
        tap(app, x: 0.7)
        XCTAssertTrue(controlsShown(app), "a tap in the middle of the right column did not show the controls")
        XCTAssertEqual(position(app), before, "a tap in the middle turned the page")
        tap(app, x: 0.7)
        // the edges turn the page and keep the controls hidden. The demo book may open where
        // an earlier run left it, the last page included, so back first, then forward.
        // Not the very left edge: on a phone on its side the Dynamic Island is there.
        let back = turn(app, x: 0.1)
        let forward = turn(app, x: 0.96)
        XCTAssertNotEqual(forward, back, "the right edge did not turn the page")
        XCTAssertEqual(turn(app, x: 0.1), back, "the left edge did not turn the page back")
    }

    /// Taps an edge with the controls hidden, and reads the page it came to.
    private func turn(_ app: XCUIApplication, x: CGFloat) -> String {
        tap(app, x: x)
        XCTAssertFalse(controlsShown(app), "an edge tap showed the controls")
        tap(app, x: 0.5)
        XCTAssertTrue(controlsShown(app))
        let page = position(app)
        tap(app, x: 0.5)
        return page
    }

    func testZonesPortrait() {
        checkZones(.portrait)
    }

    func testZonesLandscape() {
        checkZones(.landscapeLeft)
    }
}
