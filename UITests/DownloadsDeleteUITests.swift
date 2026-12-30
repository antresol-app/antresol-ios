import XCTest

/// Deleting in «Загрузки», in demo mode with `-VaultSeasonSaving 1`: the swipe,
/// «Изменить», a whole season and the cancel of a queued episode, each performed and checked.
/// Screenshots when `SHOTS_DIR` is set (`TEST_RUNNER_SHOTS_DIR`); `SHOTS_LANG=en` for English. An
/// iPad is on its side, as the owner holds it.
@MainActor
final class DownloadsDeleteUITests: XCTestCase {
    private var english = false

    override func setUpWithError() throws {
        continueAfterFailure = false
        english = ProcessInfo.processInfo.environment["SHOTS_LANG"] == "en"
        if UIDevice.current.userInterfaceIdiom == .pad { XCUIDevice.shared.orientation = .landscapeLeft }
    }

    private func text(_ ru: String, _ en: String) -> String { english ? en : ru }

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        let language = english ? ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"] : ["-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        app.launchArguments = ["-VaultDemo", "1", "-VaultScreen", "downloads", "-VaultSeasonSaving", "1"] + language
        app.launchEnvironment["VAULT_UI_LANGUAGE"] = english ? "en" : "ru"
        app.launch()
        XCTAssertTrue(app.buttons["downloads-edit"].waitForExistence(timeout: 20), "no Edit button")
        sleep(2)
        return app
    }

    private func shot(_ name: String) throws {
        let env = ProcessInfo.processInfo.environment
        guard let dir = env["SHOTS_DIR"], !dir.isEmpty else { return }
        let kind = UIDevice.current.userInterfaceIdiom == .pad ? "pad" : "phone"
        let image = XCUIScreen.main.screenshot().image
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        let png = UIGraphicsImageRenderer(size: image.size, format: format).pngData { _ in image.draw(at: .zero) }
        try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(kind)-\(name)\(english ? "-en" : "").png"))
    }

    private func row(_ app: XCUIApplication, _ title: String) -> XCUIElement {
        app.cells.containing(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
    }

    private func seasonHeading(_ app: XCUIApplication) -> XCUIElement {
        app.cells.containing(NSPredicate(format: "label BEGINSWITH %@", "Fixture Show, ")).firstMatch
    }

    private func scroll(_ app: XCUIApplication, to element: XCUIElement) {
        var tries = 0
        while !(element.exists && element.isHittable) && tries < 8 {
            app.swipeUp(velocity: .slow)
            tries += 1
        }
        XCTAssertTrue(element.exists && element.isHittable, "not on screen: \(element)")
    }

    /// The dialog's button (the last one of that name: the bar's button has the same one).
    private func confirm(_ app: XCUIApplication, _ title: String) -> XCUIElement {
        let buttons = app.buttons.matching(NSPredicate(format: "label == %@", title))
        XCTAssertTrue(buttons.firstMatch.waitForExistence(timeout: 5), "no «\(title)»")
        sleep(1)
        return buttons.element(boundBy: buttons.count - 1)
    }

    func testSwipeDeletesAfterAsking() throws {
        let app = launch()
        try shot("1-normal")
        let album = row(app, "Fixture Album")
        scroll(app, to: album)
        album.swipeLeft()
        let delete = app.buttons[text("Удалить", "Delete")].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 5), "no swipe Delete")
        sleep(1)
        try shot("2-swiped")
        delete.tap()
        let ask = confirm(app, text("Удалить загрузку", "Delete Download"))
        try shot("3-swipe-confirm")
        XCTAssertTrue(row(app, "Fixture Album").exists, "deleted before the answer")
        ask.tap()
        XCTAssertTrue(row(app, "Fixture Album").waitForNonExistence(timeout: 5), "the album stayed")
    }

    func testRowMenu() throws {
        let app = launch()
        let album = row(app, "Fixture Album")
        scroll(app, to: album)
        album.press(forDuration: 1.2)
        XCTAssertTrue(app.buttons[text("Удалить с устройства", "Remove Download")].waitForExistence(timeout: 5), "no row menu")
        sleep(1)
        try shot("14-row-menu")
    }

    func testSwipeCancelsAQueuedEpisode() throws {
        let app = launch()
        let queued = row(app, text("В очереди", "Queued"))
        scroll(app, to: queued)
        queued.swipeLeft()
        let cancel = app.buttons[text("Отменить", "Cancel")].firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 5), "no swipe Cancel")
        sleep(1)
        try shot("4-swiped-queued")
        cancel.tap()
        XCTAssertTrue(row(app, text("В очереди", "Queued")).waitForNonExistence(timeout: 5), "still queued")
    }

    func testEditModeDeletesTheSelection() throws {
        let app = launch()
        app.buttons["downloads-edit"].tap()
        XCTAssertTrue(app.buttons[text("Выбрать все", "Select All")].waitForExistence(timeout: 5))
        sleep(1)
        try shot("5-edit-empty")
        seasonHeading(app).tap()
        let album = row(app, "Fixture Album")
        scroll(app, to: album)
        // edit mode's floating button lies over the list's foot: a row under it still
        // says it is hittable, and the tap is lost
        let bar = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", text("Удалить ", "Delete "))).firstMatch
        for _ in 0..<4 where album.frame.maxY > bar.frame.minY { app.swipeUp(velocity: .slow) }
        XCTAssertLessThanOrEqual(album.frame.maxY, bar.frame.minY, "the album's row stays under the button")
        album.tap()
        // the four episodes of the season (its heading) and the album
        let title = text("Удалить 5 загрузок", "Delete 5 Downloads")
        XCTAssertTrue(app.buttons[title].waitForExistence(timeout: 5), "the season did not select its episodes")
        sleep(1)
        try shot("6-edit-selected")
        app.swipeDown(velocity: .fast)
        app.swipeDown(velocity: .fast)
        sleep(2)
        try shot("7-edit-selected-top")
        app.buttons[title].tap()
        let ask = confirm(app, title)
        try shot("8-edit-confirm")
        ask.tap()
        XCTAssertTrue(app.buttons["downloads-edit"].waitForExistence(timeout: 5), "edit mode stayed")
        XCTAssertTrue(seasonHeading(app).waitForNonExistence(timeout: 5), "the season stayed")
        sleep(1)
        try shot("9-after-delete")
    }

    func testSelectAllDeletesEverything() throws {
        let app = launch()
        app.buttons["downloads-edit"].tap()
        app.buttons[text("Выбрать все", "Select All")].tap()
        XCTAssertTrue(app.buttons[text("Снять выбор", "Deselect All")].waitForExistence(timeout: 5))
        sleep(1)
        try shot("10-select-all")
        let delete = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", text("Удалить ", "Delete "))).firstMatch
        let title = delete.label
        delete.tap()
        confirm(app, title).tap()
        XCTAssertTrue(app.staticTexts[text("Пока ничего не сохранено", "No downloads yet")].waitForExistence(timeout: 5)
                      || app.buttons["downloads-edit"].waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.buttons["downloads-edit"].exists, "Edit on an empty list")
        XCTAssertFalse(app.buttons[text("Готово", "Done")].exists, "edit mode on an empty list")
        sleep(1)
        try shot("11-empty")
    }

    func testSeasonHeadingRemovesTheSeason() throws {
        let app = launch()
        let heading = seasonHeading(app)
        scroll(app, to: heading)
        heading.press(forDuration: 1.2)
        let title = text("Удалить сезон с устройства", "Remove Season from Device")
        let menu = app.buttons[title].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 5), "no season menu")
        sleep(1)
        try shot("12-season-menu")
        menu.tap()
        sleep(1)
        let ask = confirm(app, title)
        try shot("13-season-confirm")
        ask.tap()
        XCTAssertTrue(seasonHeading(app).waitForNonExistence(timeout: 5), "the season stayed")
    }
}
