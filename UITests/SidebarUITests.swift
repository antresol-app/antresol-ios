import XCTest

/// iPad's sidebar as in the TV app: «Поиск» first, the profile at the foot (then
/// not in the bar), the hero's dots centred; and the player's skip pills in the
/// corner while the controls are hidden. Screenshots go to `SHOTS_DIR`
/// (`TEST_RUNNER_SHOTS_DIR`) when it is set.
@MainActor
final class SidebarUITests: XCTestCase {
    private func launch(_ screen: String, _ extra: [String] = []) -> XCUIApplication {
        continueAfterFailure = true
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = XCUIApplication()
        app.launchArguments = ["-VaultDemo", "1", "-VaultScreen", screen, "-AppleLanguages", "(en)", "-AppleLocale", "en_US"] + extra
        app.launch()
        return app
    }

    private func shot(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["SHOTS_DIR"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
    }

    private var pad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    func testSidebar() throws {
        guard pad else { throw XCTSkip("iPad only") }
        let app = launch("home")
        let toggle = app.buttons["ToggleSidebar"].firstMatch
        XCTAssertTrue(app.staticTexts["Fixture One"].firstMatch.waitForExistence(timeout: 20))
        sleep(2)
        // the bar's avatar is «Profile: <name>», the sidebar's row the name itself
        let avatar = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Profile: '")).firstMatch
        let row = app.buttons["Админ"].firstMatch
        if !app.cells["Search"].firstMatch.exists, toggle.exists { toggle.tap(); sleep(2) }
        shot("sidebar")
        let search = app.cells.containing(NSPredicate(format: "label == 'Search'")).firstMatch
        let home = app.cells.containing(NSPredicate(format: "label == 'Home'")).firstMatch
        XCTAssertTrue(search.exists && home.exists, "no sidebar")
        XCTAssertLessThan(search.frame.maxY, home.frame.midY, "Search is not first")
        XCTAssertFalse(avatar.exists, "the avatar is in the bar as well")
        let foot = row.frame
        XCTAssertGreaterThan(foot.minY, app.frame.maxY - 120, "the profile is not at the foot")
        XCTAssertLessThan(foot.maxX, app.frame.midX)
        row.tap()
        XCTAssertTrue(app.buttons["Settings"].firstMatch.waitForExistence(timeout: 5), "no menu")
        shot("sidebar-menu")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.3)).tap()
        sleep(1)
        // closed: the tabs are on top and the avatar is back in the bar
        for _ in 0..<2 {
            app.buttons["ToggleSidebar"].firstMatch.tap()
            XCTAssertTrue(avatar.waitForExistence(timeout: 5), "no avatar in the bar")
            sleep(2)
            // the tab bar's own button has no name in the tree: it is left of the first tab
            let first = app.buttons["Home"].firstMatch.frame
            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: first.minX - 24, dy: first.midY)).tap()
            XCTAssertTrue(row.waitForExistence(timeout: 5), "no profile in the sidebar")
            sleep(2)
        }
    }

    func testSkipPillsPlace() {
        for (pill, title) in [("next", "Next Episode"), ("skip", "Skip Recap")] {
            for hidden in [true, false] {
                let app = launch("player", ["-VaultPill", pill, "-VaultCaption", "1"] + (hidden ? ["-VaultControls", "0"] : []))
                let button = app.buttons[title].firstMatch
                XCTAssertTrue(button.waitForExistence(timeout: 20), "no \(title)")
                sleep(2)
                shot("pill-\(pill)-\(hidden ? "hidden" : "shown")-\(pad ? "pad" : "phone")")
                if hidden {
                    XCTAssertLessThan(app.frame.maxY - button.frame.maxY, 100, "\(title) is not in the corner")
                } else if pill == "next" {
                    let credits = app.buttons["Watch Credits"].firstMatch.frame
                    XCTAssertFalse(credits.isEmpty)
                    for b in app.buttons.allElementsBoundByIndex where b.label.contains("10") {
                        XCTAssertFalse(b.frame.intersects(credits), "Watch Credits is over \(b.label)")
                    }
                }
                app.terminate()
            }
        }
    }
}
