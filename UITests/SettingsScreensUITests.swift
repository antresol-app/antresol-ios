import XCTest

/// The settings screens, in Russian and English (demo mode): «Настройки» with
/// its pages («Адрес вне дома», «О приложении»), the profile menu, «На этом
/// устройстве», the quality sheet, «Войти на телевизоре» and the sign-in screens. Each is looked at for texts and controls
/// that overlap or run off the window (the layout check reads the accessibility
/// tree, so it follows the simulator's text size: `xcrun simctl ui <udid>
/// content_size …`). With `SHOTS_DIR` (`TEST_RUNNER_SHOTS_DIR`) every screen is
/// also saved as `<SHOTS_DIR>/<screen>.png`; `SHOTS_LANG` (`ru` / `en`) then
/// picks the language, without it both are checked (pictures in `<SHOTS_DIR>/<lang>/`).
@MainActor
final class SettingsScreensUITests: XCTestCase {
    private var shotsDir = ""
    private var pinnedLanguage: String?
    private var lang = "ru"

    override func setUp() {
        continueAfterFailure = true
        let env = ProcessInfo.processInfo.environment
        shotsDir = env["SHOTS_DIR"] ?? ""
        pinnedLanguage = env["SHOTS_LANG"]
    }

    private func t(_ ru: String, _ en: String) -> String { lang == "ru" ? ru : en }

    private func launch(_ screen: String, _ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        let locale = lang == "ru" ? "ru_RU" : "en_US"
        app.launchArguments = ["-VaultDemo", "1", "-VaultScreen", screen, "-AppleLanguages", "(\(lang))", "-AppleLocale", locale] + extra
        app.launch()
        return app
    }

    /// Looks at the screen: the layout check always, the picture when asked for.
    private func look(_ app: XCUIApplication, _ name: String, settle: UInt32 = 1) {
        sleep(settle)
        if !shotsDir.isEmpty {
            let dir = pinnedLanguage == nil ? "\(shotsDir)/\(lang)" : shotsDir
            let png = XCUIScreen.main.screenshot().pngRepresentation
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
        }
        for problem in layoutProblems(app) { XCTFail("\(lang) \(name): \(problem)") }
    }

    /// Texts and controls that overlap (neither holds the other) or stick out of the window sideways.
    private func layoutProblems(_ app: XCUIApplication) -> [String] {
        guard let root = try? app.snapshot() else { return ["no accessibility tree"] }
        let window = root.frame
        // The tab bar, the navigation bar and the sheet's top (its close button, its title, content scrolled under
        // them) float over the page and overlap by design; the page below them is what is checked.
        var leaves: [(label: String, frame: CGRect)] = []
        func walk(_ s: XCUIElementSnapshot, inBar: Bool) {
            let kinds: [XCUIElement.ElementType] = [.staticText, .button, .switch, .textField, .secureTextField, .searchField, .link]
            let bar = inBar || [.tabBar, .navigationBar, .toolbar].contains(s.elementType)
            if !bar, kinds.contains(s.elementType), !s.frame.isEmpty, s.frame.width > 1, s.frame.height > 1, s.frame.minY >= 130 {
                let name = s.label.isEmpty ? s.identifier : s.label
                if !name.isEmpty { leaves.append((String(name.prefix(40)), s.frame)) }
            }
            for c in s.children { walk(c, inBar: bar) }
        }
        // the system keyboard is a window of its own, and its keys' touch areas overlap by design
        func isKeyboard(_ s: XCUIElementSnapshot) -> Bool { s.elementType == .keyboard || s.children.contains(where: isKeyboard) }
        for c in root.children where !isKeyboard(c) { walk(c, inBar: false) }
        var out: [String] = []
        for (i, a) in leaves.enumerated() {
            if a.frame.minX < window.minX - 1 || a.frame.maxX > window.maxX + 1 {
                out.append("«\(a.label)» runs off the window sideways (\(Int(a.frame.minX))…\(Int(a.frame.maxX)) of \(Int(window.width)))")
            }
            for b in leaves[(i + 1)...] {
                let inter = a.frame.intersection(b.frame)
                guard !inter.isNull, inter.width > 4, inter.height > 4 else { continue }
                let slack: CGFloat = 2
                if a.frame.insetBy(dx: -slack, dy: -slack).contains(b.frame) || b.frame.insetBy(dx: -slack, dy: -slack).contains(a.frame) { continue }
                out.append("«\(a.label)» and «\(b.label)» overlap by \(Int(inter.width))x\(Int(inter.height))")
            }
        }
        return out
    }

    private func swipeUp(_ app: XCUIApplication) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15)))
    }

    private func eachLanguage(_ body: () -> Void) {
        for l in pinnedLanguage.map({ [$0] }) ?? ["ru", "en"] {
            lang = l
            body()
        }
    }

    // MARK: screens

    func testSettingsAndItsPages() {
        eachLanguage {
            let app = launch("settings")
            XCTAssertTrue(app.staticTexts[t("Настройки", "Settings")].firstMatch.waitForExistence(timeout: 20), "settings sheet did not appear")
            look(app, "settings", settle: 2)
            // the language is one row with a menu: Automatic, Russian, English
            let language = app.descendants(matching: .any)["settings-language"].firstMatch
            if language.waitForExistence(timeout: 5) {
                language.tap()
                for title in ["Русский", "English", t("Автоматически", "Automatic")] {
                    XCTAssertTrue(app.buttons[title].firstMatch.waitForExistence(timeout: 5), "no «\(title)» in the language menu")
                }
                look(app, "settings-language-menu", settle: 1)
                // the current choice again: nothing is saved
                app.buttons[t("Автоматически", "Automatic")].firstMatch.tap()
                sleep(1)
            } else {
                XCTFail("no language row")
            }
            swipeUp(app)
            look(app, "settings-end")
            let address = app.buttons["settings-address"].firstMatch
            XCTAssertTrue(address.waitForExistence(timeout: 5), "no «Адрес вне дома» row")
            address.tap()
            look(app, "settings-address", settle: 2)
            let field = app.textFields.firstMatch
            if field.waitForExistence(timeout: 3) {
                field.tap()
                field.typeText("http://example.com")
                look(app, "settings-address-insecure")
            }
            app.terminate()

            let again = launch("settings")
            XCTAssertTrue(again.staticTexts[t("Настройки", "Settings")].firstMatch.waitForExistence(timeout: 20), "settings sheet did not appear")
            swipeUp(again)
            let about = again.buttons["settings-about"].firstMatch
            XCTAssertTrue(about.waitForExistence(timeout: 5), "no «О приложении» row")
            about.tap()
            look(again, "settings-about", settle: 2)
            swipeUp(again)
            look(again, "settings-about-end")
            again.terminate()
        }
    }

    /// «Кэш» in Настройки: the row with its size, «Очистить кэш?» and the size after it (`-VaultCache 1`: the demo keeps
    /// its answers, so the row has something to count).
    func testCacheRowAndClear() {
        eachLanguage {
            let app = launch("settings", ["-VaultCache", "1"])
            XCTAssertTrue(app.staticTexts[t("Настройки", "Settings")].firstMatch.waitForExistence(timeout: 20), "settings sheet did not appear")
            let clear = app.buttons["settings-clear-cache"].firstMatch
            for _ in 0..<4 where !(clear.exists && clear.isHittable) { swipeUp(app) }
            XCTAssertTrue(clear.waitForExistence(timeout: 5), "no «Очистить кэш» row")
            look(app, "settings-cache", settle: 2)
            clear.tap()
            // the dialog's button (an action sheet on iPhone, a popover on iPad), not the row
            let confirm = app.buttons.matching(NSPredicate(format: "label == %@ AND identifier != %@",
                                                           t("Очистить кэш", "Clear Cache"), "settings-clear-cache")).firstMatch
            XCTAssertTrue(confirm.waitForExistence(timeout: 5), "no «Очистить кэш?» confirmation")
            look(app, "settings-cache-confirm", settle: 1)
            confirm.tap()
            look(app, "settings-cache-cleared", settle: 2)
            app.terminate()
        }
    }

    func testProfileMenuAndItsSheets() {
        eachLanguage {
            var app = launch("menu")
            // the avatar's native menu opens to a tap
            let avatar = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", t("Профиль: ", "Profile: "))).firstMatch
            XCTAssertTrue(avatar.waitForExistence(timeout: 15), "no avatar button")
            avatar.tap()
            XCTAssertTrue(app.buttons[t("Настройки", "Settings")].firstMatch.waitForExistence(timeout: 5), "no profile menu")
            look(app, "menu", settle: 2)
            app.buttons[t("Войти на телевизоре", "Sign In on a TV")].firstMatch.tap()
            look(app, "pair-tv", settle: 3)
            app.terminate()

            app = launch("downloads")
            look(app, "downloads", settle: 4)
            app.terminate()

            app = launch("video-quality")
            look(app, "video-quality", settle: 2)
            app.terminate()
        }
    }

    /// The avatar's native menu with the longest name a profile gets (64 bytes: 30 Cyrillic letters).
    func testProfileMenuLongName() {
        eachLanguage {
            let app = launch("menu", ["-VaultName", "Александра Константинопольская"])
            let avatar = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", t("Профиль: ", "Profile: "))).firstMatch
            XCTAssertTrue(avatar.waitForExistence(timeout: 15), "no avatar button")
            avatar.tap()
            XCTAssertTrue(app.buttons[t("Сменить профиль", "Switch Profile")].firstMatch.waitForExistence(timeout: 5), "no profile menu")
            look(app, "menu-long-name", settle: 2)
            app.terminate()
        }
    }

    func testSignInScreens() {
        eachLanguage {
            for screen in ["address", "profiles", "password"] {
                let app = launch(screen)
                look(app, screen, settle: 4)
                app.terminate()
            }
        }
    }
}
