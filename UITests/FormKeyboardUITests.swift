import XCTest
import UIKit

/// The forms before sign-in (demo data, no server) are laid out once: the
/// keyboard coming up, its AutoFill / QuickType bar appearing or changing,
/// and a paste leave the field where it was. A TestFlight build centred the
/// form over the space left by the keyboard, so the field jumped 147 pt on
/// focus and again (~13 pt) whenever the bar above the keys changed height.
@MainActor
final class FormKeyboardUITests: XCTestCase {
    private let secret = "paste-me-42"
    /// How far the field may move: rounding only.
    private let tolerance: CGFloat = 1

    override func setUp() {
        continueAfterFailure = false
        UIPasteboard.general.string = secret
        XCUIDevice.shared.orientation = .portrait
    }

    private func launch(_ screen: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-VaultDemo", "1", "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU", "-VaultScreen", screen]
        app.launch()
        return app
    }

    /// The field's top edge stays at `top` for `seconds`, sampled through the
    /// keyboard's animation and the bar above it settling.
    private func assertStays(_ field: XCUIElement, at top: CGFloat, for seconds: Double, _ what: String,
                             file: StaticString = #filePath, line: UInt = #line) {
        let end = Date().addingTimeInterval(seconds)
        repeat {
            let y = field.frame.minY
            XCTAssertEqual(y, top, accuracy: tolerance, "the field moved \(y - top) pt \(what)", file: file, line: line)
            usleep(150_000)
        } while Date() < end
    }

    /// A screenshot kept in the test results (before / after the keyboard).
    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func paste(_ app: XCUIApplication, into field: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        field.tap()
        let paste = app.menuItems.matching(NSPredicate(format: "label IN %@", ["Вставить", "Paste"])).firstMatch
        XCTAssertTrue(paste.waitForExistence(timeout: 5), "no «Вставить»", file: file, line: line)
        paste.tap()
    }

    /// The password: focus, the keyboard and its AutoFill bar, then a paste.
    func testPasswordFieldStaysPutThroughFocusAndPaste() {
        let app = launch("password")
        let field = app.secureTextFields["Пароль"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "no password field")
        sleep(1)
        let top = field.frame.minY
        shot("password-1-idle")

        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "the field took no focus")
        assertStays(field, at: top, for: 2, "when the keyboard came up")
        shot("password-2-focused")

        paste(app, into: field)
        XCTAssertEqual((field.value as? String)?.count, secret.count, "the field did not take the pasted password")
        assertStays(field, at: top, for: 2, "after a paste")
        shot("password-3-pasted")

        // the Sign In button stays above the keyboard on a phone
        let keyboard = app.keyboards.firstMatch.frame
        let signIn = app.buttons["Войти"].firstMatch
        XCTAssertTrue(signIn.exists)
        XCTAssertLessThanOrEqual(signIn.frame.maxY, keyboard.minY + tolerance, "«Войти» is under the keyboard")
    }

    /// Landscape, where the keyboard may cover the form: the field is shown
    /// above it (one scroll, if it was under it) and then holds still, and
    /// the rest of the form scrolls up into reach without closing the keyboard.
    func testCoveredPartScrollsIntoReachInLandscape() {
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = launch("password")
        let field = app.secureTextFields["Пароль"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "no password field")
        sleep(1)

        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "the field took no focus")
        sleep(1)
        let keyboard = app.keyboards.firstMatch.frame
        XCTAssertLessThanOrEqual(field.frame.maxY, keyboard.minY + tolerance, "the focused field is under the keyboard")
        assertStays(field, at: field.frame.minY, for: 2, "once the keyboard was up")
        shot("landscape-1-focused")
        XCTAssertGreaterThanOrEqual(app.buttons["Назад"].firstMatch.frame.minY, 0, "the bar is pushed off the top")

        let signIn = app.buttons["Войти"].firstMatch
        XCTAssertTrue(signIn.exists)
        // dragged by the profile's name, the form's title
        let title = app.staticTexts["Админ"].firstMatch
        for _ in 0..<3 where signIn.frame.maxY > keyboard.minY {
            let start = title.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -120)))
            sleep(1)
        }
        shot("landscape-2-scrolled")
        XCTAssertLessThanOrEqual(signIn.frame.maxY, keyboard.minY + tolerance, "«Войти» under the keyboard does not scroll into reach")
        XCTAssertTrue(app.keyboards.firstMatch.exists, "scrolling dismissed the keyboard")
    }

    /// The server address: focus and a paste.
    func testAddressFieldStaysPutThroughFocusAndPaste() {
        let app = launch("address")
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "no address field")
        sleep(1)
        let top = field.frame.minY
        shot("address-1-idle")

        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "the field took no focus")
        assertStays(field, at: top, for: 2, "when the keyboard came up")
        shot("address-2-focused")

        paste(app, into: field)
        XCTAssertEqual(field.value as? String, secret, "the field did not take the pasted text")
        assertStays(field, at: top, for: 2, "after a paste")
        shot("address-3-pasted")
    }
}
