import XCTest
import UIKit

/// The password sheet (demo data, no server): a password copied elsewhere
/// pastes into the field. The grey box drawn as the field is the text input
/// all over — a TestFlight build had a 21 pt text line in a 50 pt box, and a
/// tap or a long press on the rest of the box neither focused the field nor
/// showed «Вставить».
@MainActor
final class PasswordPasteUITests: XCTestCase {
    private let secret = "paste-me-42"

    override func setUp() {
        continueAfterFailure = false
        UIPasteboard.general.string = secret
    }

    private func launch() -> (XCUIApplication, XCUIElement) {
        let app = XCUIApplication()
        app.launchArguments = ["-VaultDemo", "1", "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU", "-VaultScreen", "password"]
        app.launch()
        let field = app.secureTextFields["Пароль"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "no password field")
        return (app, field)
    }

    private func focus(_ field: XCUIElement, in app: XCUIApplication) {
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "the field took no focus")
        // let the keyboard finish coming up
        sleep(1)
    }

    /// «Вставить» shows and pastes the pasteboard's text (bullets, one per character).
    private func pasteAndCheck(_ app: XCUIApplication, _ field: XCUIElement, _ how: String,
                               file: StaticString = #filePath, line: UInt = #line) {
        let paste = app.menuItems.matching(NSPredicate(format: "label IN %@", ["Вставить", "Paste"])).firstMatch
        XCTAssertTrue(paste.waitForExistence(timeout: 5), "no «Вставить» after \(how)", file: file, line: line)
        paste.tap()
        XCTAssertEqual((field.value as? String)?.count, secret.count, "the field did not take the pasted password", file: file, line: line)
    }

    /// A point of the 50 pt box `dy` points above or below the text line's
    /// middle (7 pt inside the box's edge): off a 21 pt text line, so an
    /// input only as tall as its line misses it.
    private func offTheLine(_ field: XCUIElement, dx: CGFloat, dy: CGFloat) -> XCUICoordinate {
        field.coordinate(withNormalizedOffset: CGVector(dx: dx, dy: 0.5)).withOffset(CGVector(dx: 0, dy: dy))
    }

    /// The field is the whole box, not the text line in it (HIG: 44 pt hit target).
    func testFieldIsTheWholeBox() {
        let (_, field) = launch()
        XCTAssertGreaterThanOrEqual(field.frame.height, 44, "the text input is smaller than its box: \(field.frame)")
    }

    /// Tap to focus, tap again: the edit menu offers «Вставить».
    func testTapAgainPastes() {
        let (app, field) = launch()
        focus(field, in: app)
        field.tap()
        pasteAndCheck(app, field, "a second tap on the focused field")
    }

    /// A long press on the field before it has focus.
    func testLongPressPastes() {
        let (app, field) = launch()
        field.press(forDuration: 1.2)
        pasteAndCheck(app, field, "a long press on the field")
    }

    /// A long press near the box's top edge, off the text line.
    func testLongPressOffTheTextLinePastes() {
        let (app, field) = launch()
        focus(field, in: app)
        offTheLine(field, dx: 0.04, dy: -18).press(forDuration: 1.2)
        pasteAndCheck(app, field, "a long press near the box's top edge")
    }

    /// A tap at the bottom of the box focuses the field.
    func testTapOffTheTextLineFocuses() {
        let (app, field) = launch()
        offTheLine(field, dx: 0.5, dy: 18).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "a tap at the bottom of the box did not focus the field")
    }
}
