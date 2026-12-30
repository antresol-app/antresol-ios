import XCTest

/// What App Review sees (demo data, no server): the profile menu has no
/// way into the server's web UI and no library import; «О приложении» (in
/// «Настройки») links «Политика конфиденциальности»; the first screen explains the app.
@MainActor
final class StoreReadinessUITests: XCTestCase {
    private func launch(_ screen: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-VaultDemo", "1", "-AppleLanguages", "(ru)", "-VaultScreen", screen]
        app.launch()
        return app
    }

    func testMenuHasNoWayIntoTheWebUI() {
        let app = launch("menu")
        // the avatar's native menu opens only to a tap
        let avatar = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Профиль: '")).firstMatch
        XCTAssertTrue(avatar.waitForExistence(timeout: 10), "no avatar button")
        avatar.tap()
        XCTAssertTrue(app.buttons["Сменить профиль"].waitForExistence(timeout: 10), "profile menu did not open")
        XCTAssertFalse(app.buttons["Открыть Antresol в браузере"].exists)
        XCTAssertFalse(app.buttons["Управление"].exists)
        XCTAssertFalse(app.buttons["Перенести медиатеку на свой сервер"].exists)
        app.buttons["Настройки"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Настройки"].firstMatch.waitForExistence(timeout: 5), "settings sheet did not appear")
        // the last row of the list, which builds its rows as they scroll in
        let about = app.buttons["settings-about"].firstMatch
        for _ in 0..<4 where !(about.exists && about.isHittable) { app.swipeUp() }
        XCTAssertTrue(about.waitForExistence(timeout: 5), "no «О приложении» row")
        about.tap()
        XCTAssertTrue(app.staticTexts["Данные и обложки"].waitForExistence(timeout: 5), "«О приложении» did not open")
        XCTAssertTrue(app.buttons["Политика конфиденциальности"].exists, "the policy is not linked from «О приложении»")
    }

    /// The first screen says what the app needs and links the policy before sign-in.
    func testAddressScreenExplainsAndLinksThePolicy() {
        let app = launch("address")
        XCTAssertTrue(app.textFields.firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Antresol — плеер'")).firstMatch.exists)
        XCTAssertTrue(app.buttons["Политика конфиденциальности"].exists)
        XCTAssertTrue(app.buttons["Как установить сервер"].exists)
    }
}
