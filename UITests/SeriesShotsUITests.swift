import XCTest

/// Screenshots of the series page and the player against the TV app's
///, in demo mode, Russian. Skipped unless `SHOTS_DIR` is
/// set (`TEST_RUNNER_SHOTS_DIR`). Files: `series-<phone|pad>-<n>-<what>.png`.
@MainActor
final class SeriesShotsUITests: XCTestCase {
    func testSeriesShots() throws {
        let env = ProcessInfo.processInfo.environment
        guard let dir = env["SHOTS_DIR"], !dir.isEmpty else { throw XCTSkip("SHOTS_DIR not set") }
        let kind = UIDevice.current.userInterfaceIdiom == .pad ? "pad" : "phone"
        func shot(_ name: String) throws {
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: URL(fileURLWithPath: dir).appendingPathComponent("series-\(kind)-\(name).png"))
        }
        let app = XCUIApplication()
        app.launchArguments = ["-VaultDemo", "1", "-VaultScreen", "detail-series", "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        app.launch()
        let play = app.buttons["episode-play"].firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 15))
        sleep(2)
        try shot("1-top")
        // the pill, the episode line and the season with its cards on one screen
        app.swipeUp(velocity: .slow)
        sleep(2)
        try shot("2-episodes")
        if kind == "phone" {
            let more = app.buttons["episode-more"].firstMatch
            if more.isHittable {
                more.tap()
                sleep(2)
                try shot("3-card-menu")
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap()
                sleep(1)
            }
            app.buttons["episode-play"].firstMatch.swipeRight()
            sleep(1)
            try shot("4-carousel-swiped")
        }
        // the player of the first episode, which has a next one (demo: paused, so the controls stay)
        let first = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Смотреть: серия 1")).firstMatch
        if kind == "phone" { app.buttons["episode-play"].firstMatch.swipeRight(); sleep(1) }
        if first.exists && first.isHittable { first.tap() } else { play.tap() }
        XCTAssertTrue(app.buttons["Закрыть плеер"].waitForExistence(timeout: 15))
        sleep(2)
        if !app.buttons["Закрыть плеер"].isHittable {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            sleep(1)
        }
        try shot("5-player")
    }
}
