import XCTest

/// The tab bar and toolbar of the signed-in app on iPhone (demo data, no
/// server): «Поиск» (the loupe in the top bar on iPhone, where the five
/// sections fill the tab bar; a tab on iPad) shows the search field, the
/// avatar opens the profile menu.
@MainActor
final class ToolbarUITests: XCTestCase {
    private func launch(_ screen: String = "home") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-VaultDemo", "1", "-AppleLanguages", "(ru)", "-VaultScreen", screen]
        app.launch()
        return app
    }

    /// A tab of the tab bar: a TabBar button, or (the floating bar of an iPad on this OS, which
    /// is no `tabBars` element) the button of that name.
    private func tabItem(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        let inBar = app.tabBars.buttons[name].firstMatch
        if inBar.waitForExistence(timeout: 3) { return inBar }
        return app.buttons.matching(NSPredicate(format: "label == %@", name)).firstMatch
    }

    /// «Поиск»: on iPhone the loupe of the top bar and no tab of that name
    /// (a sixth tab pushed «Книги» and «Поиск» under «Ещё»); on iPad the tab.
    private func searchButton(_ app: XCUIApplication) -> XCUIElement {
        if UIDevice.current.userInterfaceIdiom == .pad { return tabItem(app, "Поиск") }
        return app.buttons.matching(NSPredicate(format: "label == 'Поиск' AND identifier == 'magnifyingglass'")).firstMatch
    }

    func testSearchTabShowsSearch() {
        let app = launch()
        let search = searchButton(app)
        XCTAssertTrue(search.waitForExistence(timeout: 10), "no «Поиск» button")
        if UIDevice.current.userInterfaceIdiom != .pad {
            XCTAssertFalse(app.tabBars.buttons["Поиск"].exists, "«Поиск» is a tab again: the bar has room for five")
            XCTAssertFalse(app.tabBars.buttons["Ещё"].exists, "a section went under «Ещё»")
        }
        search.tap()
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 5), "«Поиск» did not show its field")
    }

    func testAvatarOpensProfileMenu() {
        let app = launch()
        let avatar = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Профиль: '")).firstMatch
        XCTAssertTrue(avatar.waitForExistence(timeout: 10))
        avatar.tap()
        XCTAssertTrue(app.buttons["Сменить профиль"].waitForExistence(timeout: 5), "profile menu did not open")
    }

    /// Both still work after visiting another tab (every tab has its own toolbar).
    func testToolbarAfterSwitchingTabs() {
        let app = launch()
        let music = tabItem(app, "Музыка")
        XCTAssertTrue(music.waitForExistence(timeout: 10))
        music.tap()
        tabItem(app, "Главная").tap()
        let avatar = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Профиль: '")).firstMatch
        avatar.tap()
        XCTAssertTrue(app.buttons["Сменить профиль"].waitForExistence(timeout: 5), "profile menu did not open")
        // outside the popover: the tap only dismisses it
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)).tap()
        XCTAssertTrue(app.buttons["Сменить профиль"].waitForNonExistence(timeout: 5))
        searchButton(app).tap()
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 5), "«Поиск» did not show its field")
    }

    /// A menu row that opens a sheet: the sheet appears although the popover
    /// is still closing; «Настройки» pushes «Адрес вне дома».
    func testProfileMenuOpensAddressSheet() {
        let app = launch()
        let avatar = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Профиль: '")).firstMatch
        XCTAssertTrue(avatar.waitForExistence(timeout: 10))
        avatar.tap()
        let row = app.buttons["Настройки"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssertTrue(app.staticTexts["Настройки"].firstMatch.waitForExistence(timeout: 5), "settings sheet did not appear")
        // near the end of the list, which builds its rows as they scroll in
        let address = app.buttons["settings-address"].firstMatch
        for _ in 0..<4 where !(address.exists && address.isHittable) { app.swipeUp() }
        XCTAssertTrue(address.waitForExistence(timeout: 5), "no «Адрес вне дома» row")
        address.tap()
        XCTAssertTrue(app.staticTexts["Адрес вне дома"].waitForExistence(timeout: 5), "address page did not appear")
    }

    // MARK: iPad, portrait: the bar's end holds two items beside the tab bar

    private func launchSaving(_ screen: String) -> XCUIApplication {
        let app = XCUIApplication()
        // `-VaultSaving 3`: three saves under way, so the downloads count shows
        app.launchArguments = ["-VaultDemo", "1", "-AppleLanguages", "(ru)", "-VaultScreen", screen, "-VaultSaving", "3"]
        app.launch()
        return app
    }

    /// The downloads count and the avatar, hittable, and nothing folded into «•••».
    private func assertBarComplete(_ app: XCUIApplication, _ tab: String, file: StaticString = #filePath, line: UInt = #line) {
        let downloads = app.buttons["Загрузки"].firstMatch
        let avatar = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Профиль: '")).firstMatch
        XCTAssertTrue(downloads.waitForExistence(timeout: 15), "«\(tab)»: no downloads button", file: file, line: line)
        XCTAssertTrue(downloads.isHittable, "«\(tab)»: the downloads button is not hittable", file: file, line: line)
        XCTAssertTrue(avatar.exists && avatar.isHittable, "«\(tab)»: the avatar is not in the bar", file: file, line: line)
        XCTAssertFalse(app.navigationBars.buttons["Ещё"].exists, "«\(tab)»: the bar folded its items into «•••»", file: file, line: line)
        XCTAssertFalse(app.buttons["More"].exists, "«\(tab)»: the bar folded its items into «•••»", file: file, line: line)
    }

    /// «Кино» with a save running: downloads, avatar and ⇅ all shown (⇅ in the page's
    /// title row; as a third item at the bar's end it pushed the first two into «•••»).
    func testKinoToolbarShowsEverythingWhileSaving() throws {
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("the tab bar shares the top bar on iPad only") }
        XCUIDevice.shared.orientation = .portrait
        let app = launchSaving("movies")
        assertBarComplete(app, "Кино")
        let sort = app.buttons["Сортировка"].firstMatch
        XCTAssertTrue(sort.waitForExistence(timeout: 10), "no ⇅ on «Кино»")
        XCTAssertTrue(sort.isHittable)
        if let dir = ProcessInfo.processInfo.environment["SHOTS_DIR"], !dir.isEmpty {
            try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("ipad-kino-saving.png"))
        }
        // the menu opens from its place in the title row
        sort.tap()
        // a menu item of the popover: «Показать» (the picker's label may carry its value)
        let show = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Показать'")).firstMatch
        XCTAssertTrue(show.waitForExistence(timeout: 5), "⇅ did not open its menu")
    }

    /// The other tabs keep both items too.
    func testOtherTabsKeepBothItemsWhileSaving() throws {
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("the tab bar shares the top bar on iPad only") }
        XCUIDevice.shared.orientation = .portrait
        let app = launchSaving("movies")
        for tab in ["Музыка", "Книги", "ТВ"] {
            let button = tabItem(app, tab)
            XCTAssertTrue(button.waitForExistence(timeout: 10), "no «\(tab)» tab")
            button.tap()
            assertBarComplete(app, tab)
        }
    }
}
