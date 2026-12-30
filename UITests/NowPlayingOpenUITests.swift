import XCTest

/// A tap on the mini player opens «Сейчас играет» full screen (Apple
/// Music): the card ends under the status bar, from the album, the
/// music home and the home tab. With `SHOTS_DIR` set each step saves a
/// series of frames there.
@MainActor
final class NowPlayingOpenUITests: XCTestCase {
    private func launch(_ screen: String = "album-playing") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-VaultDemo", "1", "-AppleLanguages", "(ru)", "-VaultScreen", screen, "-VaultMini", "1"]
        app.launch()
        return app
    }

    private var shotsDir: URL? {
        guard let dir = ProcessInfo.processInfo.environment["SHOTS_DIR"], !dir.isEmpty else { return nil }
        return URL(fileURLWithPath: dir)
    }

    private func frames(_ name: String, count: Int = 6) {
        guard let dir = shotsDir else { return }
        for i in 0..<count {
            let png = XCUIScreen.main.screenshot().pngRepresentation
            try? png.write(to: dir.appendingPathComponent("p1-\(name)-\(i).png"))
            usleep(150_000)
        }
    }

    private func miniPlayer(_ app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Fixture Artist'")).firstMatch
    }

    /// Opens the player from where the app is, checks it fills the screen
    /// (the title row sits mid-screen, not under the bottom edge), closes it
    /// with a swipe down.
    private func openAndCheck(_ app: XCUIApplication, _ name: String) {
        let mini = miniPlayer(app)
        XCTAssertTrue(mini.waitForExistence(timeout: 15), "no mini player (\(name))")
        mini.tap()
        frames(name)
        let more = app.buttons["now-playing-more"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 5), "Now Playing did not open (\(name))")
        sleep(1)
        let screen = app.frame.height
        XCTAssertLessThan(more.frame.midY, screen * 0.7, "Now Playing stopped part way (\(name)): title row at \(more.frame.midY) of \(screen)")
        XCTAssertGreaterThan(more.frame.midY, screen * 0.3, "Now Playing above its place (\(name))")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.8)), withVelocity: .slow, thenHoldForDuration: 0)
        XCTAssertTrue(more.waitForNonExistence(timeout: 5), "Now Playing did not close (\(name))")
        sleep(1)
    }

    func testMiniPlayerOpensFullScreenEverywhere() {
        let app = launch()
        openAndCheck(app, "album")
        // twice in a row from the same page
        openAndCheck(app, "album-again")
        // the album scrolled
        app.swipeUp()
        sleep(1)
        openAndCheck(app, "album-scrolled")
        // music home (back from the album)
        app.navigationBars.buttons.firstMatch.tap()
        sleep(1)
        openAndCheck(app, "music-home")
        // «Избранное» (a playlist page), the home page and a film's page
        let favorites = launch("favorites")
        openAndCheck(favorites, "playlist")
        let home = launch("home")
        openAndCheck(home, "home")
        let film = launch("detail-movie")
        openAndCheck(film, "film")
    }
}
