import UIKit
import XCTest

/// The film player covers the whole screen: the status bar and home
/// indicator bands are the player's own black, never the page under the
/// cover (a clip to the safe-area rectangle let it show through). With
/// `SHOTS_DIR` set (`TEST_RUNNER_SHOTS_DIR`) the player is also shot
/// upright and on its side, paused and playing, controls shown and hidden,
/// and mid-swipe.
@MainActor
final class PlayerSafeAreaUITests: XCTestCase {
    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-VaultDemo", "1", "-VaultScreen", "player", "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        XCTAssertTrue(app.buttons["Закрыть плеер"].firstMatch.waitForExistence(timeout: 20), "the player did not open")
        return app
    }

    /// The app's frame, not `windows.firstMatch`: on an iPad that can be a zero-size helper
    /// window, which put every pixel at the left edge and let any scrubber pass as low.
    private func screenFrame(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) -> CGRect {
        let frame = app.frame
        XCTAssertGreaterThan(min(frame.width, frame.height), 300, "no screen size: \(frame)", file: file, line: line)
        return frame
    }

    /// The screen's pixel at a point (in points) as 0...255 channels.
    private func rgb(_ image: UIImage, x: CGFloat, y: CGFloat) -> [Int] {
        guard let cg = image.cgImage,
              let one = cg.cropping(to: CGRect(x: x * image.scale, y: y * image.scale, width: 1, height: 1)) else { return [255, 255, 255] }
        var px = [UInt8](repeating: 0, count: 4)
        let ctx = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        ctx?.draw(one, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return px.prefix(3).map(Int.init)
    }

    private func assertBlack(_ image: UIImage, _ points: [(CGFloat, CGFloat)], _ what: String) {
        for (x, y) in points {
            let c = rgb(image, x: x, y: y)
            XCTAssertTrue(c.allSatisfy { $0 < 40 }, "\(what): the pixel at (\(Int(x)), \(Int(y))) is \(c), not the player's black")
        }
    }

    func testPlayerCoversTheStatusBarAndHomeIndicatorBands() {
        let app = launch()
        sleep(2)
        let shot = XCUIScreen.main.screenshot().image
        let screen = screenFrame(app)
        let w = screen.width, h = screen.height
        // above the clock and the island; beside the home indicator, over where the page's bar sits
        assertBlack(shot, [0.3, 0.5, 0.7].flatMap { x in [2, 4].map { (w * x, CGFloat($0)) } }, "top band")
        assertBlack(shot, [0.15, 0.85].flatMap { x in [20, 28].map { (w * x, h - CGFloat($0)) } }, "bottom band")
    }

    /// A film opened right after the password was typed: the scrubber is at the bottom,
    /// not above the room the keyboard had taken. A guard of the layout only: the stale room
    /// seen in click-testing did not come back under XCUITest, so this passes without the
    /// player's `.ignoresSafeArea(.keyboard)` too (tried 29.12, Return and «Войти»).
    func testScrubberIsAtTheBottomRightAfterThePassword() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchArguments = ["-VaultDemo", "1", "-VaultScreen", "password", "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        app.launch()
        let field = app.secureTextFields["Пароль"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 20), "no password field")
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "no keyboard")
        // «Войти» under the finger, the keyboard still up as the form goes
        field.typeText("secret-1")
        app.buttons["Войти"].firstMatch.tap()
        let play = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Смотреть' OR label BEGINSWITH 'Продолжить'")).firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 20), "the home page did not open")
        play.tap()
        let scrubber = app.descendants(matching: .any)["Позиция"].firstMatch
        XCTAssertTrue(scrubber.waitForExistence(timeout: 20), "the player did not open")
        let screen = screenFrame(app)
        for _ in 0..<10 {
            XCTAssertGreaterThan(scrubber.frame.midY, screen.height * 0.75, "the scrubber hangs in the middle of the screen")
            usleep(200_000)
        }
    }

    // MARK: shots

    private var dir: String { ProcessInfo.processInfo.environment["SHOTS_DIR"] ?? "" }

    private func shot(_ name: String) {
        let png = XCUIScreen.main.screenshot().pngRepresentation
        try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
    }

    /// Plays the 2 s clip, optionally hides the controls with a tap on the picture, and shoots at once.
    private func playing(_ app: XCUIApplication, controls: Bool, _ name: String) {
        app.buttons["Смотреть"].firstMatch.tap()
        if !controls { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap() }
        shot(name)
    }

    func testShotsUpright() throws {
        try XCTSkipIf(dir.isEmpty, "SHOTS_DIR not set")
        let app = launch()
        sleep(2)
        shot("portrait-paused-controls")
        playing(app, controls: true, "portrait-playing-controls")
        app.terminate()
        let again = launch()
        sleep(2)
        playing(again, controls: false, "portrait-playing-hidden")
        again.terminate()
    }

    func testShotsOnItsSide() throws {
        try XCTSkipIf(dir.isEmpty, "SHOTS_DIR not set")
        let app = launch()
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(3)
        shot("landscape-paused-controls")
        playing(app, controls: true, "landscape-playing-controls")
        app.terminate()
        let again = launch()
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(3)
        playing(again, controls: false, "landscape-playing-hidden")
        again.terminate()
    }

    /// The screen while a swipe down is held on the player (the finger stays down for 4 s).
    private func screenDuringSwipe(_ app: XCUIApplication) -> UIImage? {
        final class Box: @unchecked Sendable { var screenshot: XCUIScreenshot? }
        let box = Box()
        let taken = expectation(description: "screen during the swipe")
        DispatchQueue.global().asyncAfter(deadline: .now() + 2.5) {
            box.screenshot = XCUIScreen.main.screenshot()
            taken.fulfill()
        }
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.34)),
                   withVelocity: .slow, thenHoldForDuration: 4)
        wait(for: [taken], timeout: 5)
        guard let screenshot = box.screenshot else { return nil }
        if !dir.isEmpty { try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("portrait-mid-swipe.png")) }
        return screenshot.image
    }

    /// A finger held mid-swipe: the player is the whole screen's card, smaller and
    /// rounded, not the safe area's rectangle (its top edge would be 60 pt lower).
    func testSwipeCardIsTheWholeScreen() throws {
        let app = launch()
        sleep(2)
        let shot = try XCTUnwrap(screenDuringSwipe(app))
        let screen = screenFrame(app)
        let w = screen.width
        // just under the card's top, which came down with the finger (0.14 of the height) and
        // shrank: 0.16 to 0.17 on a phone and an iPad, where a clip to the safe area would
        // start 24 pt or more lower; the page's hero shows above it
        assertBlack(shot, [(w * 0.5, screen.height * 0.182)], "swipe card")
        XCTAssertFalse(rgb(shot, x: w * 0.5, y: 100).allSatisfy { $0 < 40 }, "the app does not show above the card")
        sleep(1)
        app.terminate()
    }
}
