import XCTest

/// An addon's cards in «Поиск», in demo mode (`-VaultScreen search-cards`: a
/// pasted address answered with four cards): the button, a transfer with
/// «Отменить», «Открыть», an error over the button; and a search field that
/// keeps what is typed. Screens are saved when `SHOTS_DIR` is set
/// (`TEST_RUNNER_SHOTS_DIR`) as `<iphone|ipad>-<lang>-<screen>.png`;
/// `SHOTS_LANG` is `en` (default) or `ru`.
@MainActor
final class SearchCardsUITests: XCTestCase {
    private var dir = ""
    private var lang = "en"

    private var words: (heading: String, download: String, downloading: String, cancel: String, open: String, unavailable: String,
                        search: String) {
        lang == "ru"
            ? ("По ссылке", "Скачать", "Скачано 40%", "Отменить", "Открыть", "Этот ролик недоступен", "Поиск")
            : ("From a link", "Download", "Downloading 40%", "Cancel", "Open", "This clip is not available", "Search")
    }

    override func setUp() {
        let env = ProcessInfo.processInfo.environment
        dir = env["SHOTS_DIR"] ?? ""
        lang = env["SHOTS_LANG"] ?? "en"
        continueAfterFailure = false
    }

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        let locale = lang == "ru" ? "ru_RU" : "en_US"
        app.launchArguments = ["-VaultDemo", "1", "-VaultScreen", "search-cards", "-AppleLanguages", "(\(lang))", "-AppleLocale", locale]
        app.launch()
        return app
    }

    private func shot(_ name: String) {
        guard !dir.isEmpty else { return }
        // the pictures decode and the page settles
        sleep(1)
        let png = XCUIScreen.main.screenshot().pngRepresentation
        let device = UIDevice.current.userInterfaceIdiom == .pad ? "ipad-" : "iphone-"
        try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(device)\(lang)-\(name).png"))
    }

    /// Whatever shows this label.
    private func text(_ app: XCUIApplication, _ label: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", label)).firstMatch
    }

    /// Scrolls the page up until the element can be tapped.
    private func scroll(_ app: XCUIApplication, to element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<12 where !(element.exists && element.isHittable) {
            app.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(element.exists && element.isHittable, "not on screen: \(element)", file: file, line: line)
    }

    /// Drags the page up so the element is about the middle of the screen, clear of the bars.
    private func raise(_ app: XCUIApplication, _ element: XCUIElement) {
        let delta = element.frame.midY - app.windows.firstMatch.frame.height * 0.55
        guard delta > 0 else { return }
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -delta)), withVelocity: .slow,
                    thenHoldForDuration: 0.3)
    }

    /// The search field; on an iPad it is a magnifier at the end of the top bar until tapped.
    private func searchField(_ app: XCUIApplication) -> XCUIElement {
        let field = app.searchFields.firstMatch
        if !field.waitForExistence(timeout: 3) {
            let magnifiers = app.buttons.matching(NSPredicate(format: "label == %@", words.search)).allElementsBoundByIndex
            magnifiers.max { $0.frame.minX < $1.frame.minX }?.tap()
        }
        return field
    }

    func testCardStates() throws {
        let app = launch()
        let action = app.buttons.matching(identifier: "search-card-action").firstMatch
        XCTAssertTrue(action.waitForExistence(timeout: 20), "no card")
        XCTAssertEqual(action.label, words.download)
        // the addon's heading, and no «nothing found» over its cards
        XCTAssertTrue(text(app, words.heading).exists)
        shot("cards-1")
        scroll(app, to: text(app, words.downloading))
        let cancel = app.buttons["search-card-cancel"].firstMatch
        scroll(app, to: cancel)
        XCTAssertEqual(cancel.label, words.cancel)
        raise(app, cancel)
        shot("cards-2")
        let open = app.buttons["search-card-open"].firstMatch
        scroll(app, to: open)
        XCTAssertEqual(open.label, words.open)
        scroll(app, to: text(app, words.unavailable))
        // the last card whole: its button is under the words
        let last = app.buttons.matching(identifier: "search-card-action")
        scroll(app, to: last.element(boundBy: last.count - 1))
        app.swipeUp()
        shot("cards-3")
        app.terminate()
    }

    func testTheSearchFieldKeepsTypedTextAsItIs() throws {
        let app = launch()
        XCTAssertTrue(app.buttons.matching(identifier: "search-card-action").firstMatch.waitForExistence(timeout: 20), "no card")
        let field = searchField(app)
        XCTAssertTrue(field.waitForExistence(timeout: 10), "no search field")
        field.tap()
        let clear = field.buttons.firstMatch
        XCTAssertTrue(clear.waitForExistence(timeout: 5), "no clear button")
        clear.tap()
        // an iPad folds the emptied field back into its magnifier: after that, it is opened again
        _ = field.waitForNonExistence(timeout: 3)
        XCTAssertTrue(searchField(app).waitForExistence(timeout: 5), "the emptied field is gone")
        field.tap()
        // an empty field offers small letters (where the software keyboard is up)
        if app.keyboards.firstMatch.waitForExistence(timeout: 3) {
            XCTAssertFalse(app.keyboards.keys["Q"].exists || app.keyboards.keys["Й"].exists, "the keyboard capitalises")
        }
        let typed = "https://example.com/v?a=1&b=x+y"
        field.typeText(typed)
        XCTAssertEqual(field.value as? String, typed)
        // the card of the new address comes
        XCTAssertTrue(app.buttons.matching(identifier: "search-card-action").firstMatch.waitForExistence(timeout: 10))
        shot("cards-field")
        app.terminate()
    }
}
