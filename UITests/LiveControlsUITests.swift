import XCTest
import UIKit

/// The live player's controls behave as the film player's (VideoPlayerView):
/// up when the channel comes, gone 3 s later while it plays, a tap brings
/// them back and a second tap takes them away, an open «Аудио и субтитры»
/// or a pause keeps them up. On a phone on its side and held upright.
/// Needs a stream that plays for minutes (the bundled 2-second clip ends and
/// starts again, which holds the controls): `LIVE_STREAM`
/// (`TEST_RUNNER_LIVE_STREAM`, e.g. a local HLS); skipped without it. With
/// `SHOTS_DIR` set each step is saved there as `live-<step>.png`.
@MainActor
final class LiveControlsUITests: XCTestCase {
    private let app = XCUIApplication()
    /// VideoPlayerView.hideAfter (3 s) and room for the fade and a slow simulator.
    private let hideWait: TimeInterval = 3 + 3

    private var controls: XCUIElement { app.buttons["live-full-screen"] }

    private func launch() throws {
        let env = ProcessInfo.processInfo.environment
        guard let stream = env["LIVE_STREAM"], !stream.isEmpty else { throw XCTSkip("LIVE_STREAM not set") }
        app.launchArguments = ["-VaultDemo", "1", "-VaultScreen", "live", "-VaultLiveStream", stream,
                               "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        app.launch()
    }

    private func shot(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["SHOTS_DIR"], !dir.isEmpty else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation
            .write(to: URL(fileURLWithPath: dir).appendingPathComponent("live-\(name).png"))
    }

    private func waitGone(_ e: XCUIElement, timeout: TimeInterval) -> Bool {
        let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: e)
        return XCTWaiter().wait(for: [gone], timeout: timeout) == .completed
    }

    /// A tap on the picture away from every control.
    private func tapPicture(upright: Bool) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.62, dy: upright ? 0.17 : 0.4)).tap()
    }

    /// A tap beside the open «Аудио и субтитры» (it only closes the menu).
    private func tapBesideMenu(upright: Bool) {
        app.coordinate(withNormalizedOffset: upright ? CGVector(dx: 0.1, dy: 0.22) : CGVector(dx: 0.3, dy: 0.5)).tap()
    }

    private func run(upright: Bool) {
        let o = upright ? "portrait" : "landscape"
        XCTAssertTrue(controls.waitForExistence(timeout: 20), "\(o): no controls when the channel came")
        shot("\(o)-shown")
        if !upright {
            // one trailing column: the star at the channel row's end right
            // above «exit full screen», both under the top row's last button
            let star = app.buttons["live-favorite"].firstMatch
            XCTAssertTrue(star.exists, "\(o): no star")
            XCTAssertEqual(star.frame.midX, controls.frame.midX, accuracy: 1, "\(o): the star is off the exit button's column")
            XCTAssertLessThan(star.frame.maxY, controls.frame.minY + 1, "\(o): the star is not above the exit button")
        }
        XCTAssertTrue(waitGone(controls, timeout: hideWait), "\(o): the controls did not hide while playing")
        shot("\(o)-hidden")
        tapPicture(upright: upright)
        XCTAssertTrue(controls.waitForExistence(timeout: 3), "\(o): a tap did not bring the controls back")
        tapPicture(upright: upright)
        XCTAssertTrue(waitGone(controls, timeout: 2), "\(o): a second tap did not hide them")
        // an open menu keeps them up
        tapPicture(upright: upright)
        XCTAssertTrue(controls.waitForExistence(timeout: 3))
        app.buttons["live-tracks"].firstMatch.tap()
        sleep(UInt32(hideWait))
        shot("\(o)-menu-open")
        XCTAssertTrue(controls.exists, "\(o): the controls hid under an open menu")
        // the tap that closes the menu only closes it; the controls then go as usual
        tapBesideMenu(upright: upright)
        XCTAssertTrue(controls.waitForExistence(timeout: 2), "\(o): closing the menu took the controls away")
        shot("\(o)-menu-closed")
        // iOS may tell the menu went away late or never: the film player's
        // hold lets go 10 s after it opened at the latest, then the 3 s run
        XCTAssertTrue(waitGone(controls, timeout: 10 + hideWait - 6), "\(o): the controls stayed after the menu closed")
        // a pause keeps them up
        tapPicture(upright: upright)
        let pause = app.buttons["live-play-pause"].firstMatch
        XCTAssertTrue(pause.waitForExistence(timeout: 3))
        pause.tap()
        sleep(UInt32(hideWait))
        XCTAssertTrue(controls.exists, "\(o): the controls hid while paused")
        shot("\(o)-paused")
        pause.tap()
        XCTAssertTrue(waitGone(controls, timeout: hideWait), "\(o): the controls stayed after play")
    }

    func testControlsHideAsInTheFilmPlayer() throws {
        try launch()
        XCUIDevice.shared.orientation = .landscapeLeft
        run(upright: false)
        XCUIDevice.shared.orientation = .portrait
        sleep(1)
        run(upright: true)
    }
}
