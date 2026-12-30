import XCTest

/// The downloads round (the ↓ popover of a series page, the art and the short
/// «Подготовка копии · 45 %» in «Загрузки», the episode menu's header, the offline home), in demo
/// mode with `-VaultSeasonSaving 1` (a save in every state). Skipped unless `SHOTS_DIR` is set
/// (`TEST_RUNNER_SHOTS_DIR`); `SHOTS_ORIENT=landscape` turns an iPad on its side, `SHOTS_LANG=en`
/// shoots in English. Files: `<phone|pad-portrait|pad-landscape>-<what>.png`.
@MainActor
final class DownloadsPolishShotsUITests: XCTestCase {
    private var dir = ""
    private var kind = ""
    private var english = false

    override func setUpWithError() throws {
        let env = ProcessInfo.processInfo.environment
        guard let dir = env["SHOTS_DIR"], !dir.isEmpty else { throw XCTSkip("SHOTS_DIR not set") }
        self.dir = dir
        english = env["SHOTS_LANG"] == "en"
        if UIDevice.current.userInterfaceIdiom == .pad {
            let landscape = env["SHOTS_ORIENT"] == "landscape"
            XCUIDevice.shared.orientation = landscape ? .landscapeLeft : .portrait
            kind = landscape ? "pad-landscape" : "pad-portrait"
        } else {
            kind = "phone"
        }
    }

    private func launch(_ screen: String, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        let language = english ? ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"] : ["-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        app.launchArguments = ["-VaultDemo", "1", "-VaultScreen", screen] + language + extra
        // The profile's stored language outranks -AppleLanguages; the Debug override wins.
        app.launchEnvironment["VAULT_UI_LANGUAGE"] = english ? "en" : "ru"
        app.launch()
        return app
    }

    private func shot(_ name: String) throws {
        let suffix = english ? "-en" : ""
        let image = XCUIScreen.main.screenshot().image
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        let png = UIGraphicsImageRenderer(size: image.size, format: format).pngData { _ in image.draw(at: .zero) }
        try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(kind)-\(name)\(suffix).png"))
    }

    /// The ↓ with saves under way: the list (prepared, downloading, queued), the switch, «Отменить все загрузки».
    func testTitleDownloadsPopover() throws {
        let app = launch("detail-series", extra: ["-VaultSeasonSaving", "1"])
        let bar = app.buttons["title-downloads"]
        XCTAssertTrue(bar.waitForExistence(timeout: 15))
        sleep(2)
        try shot("dl-series-page")
        bar.tap()
        let all = app.buttons[english ? "Cancel All Downloads" : "Отменить все загрузки"]
        XCTAssertTrue(all.waitForExistence(timeout: 5), "no «Отменить все загрузки»")
        XCTAssertTrue(app.switches.firstMatch.exists, "no smart downloads switch")
        sleep(2)
        try shot("dl-popover-active")
    }

    /// The ↓ with nothing under way: «Скачать сезон 1» and the switch (it is always reachable).
    func testTitleDownloadsPopoverIdle() throws {
        let app = launch("detail-series")
        let bar = app.buttons["title-downloads"]
        XCTAssertTrue(bar.waitForExistence(timeout: 15))
        bar.tap()
        XCTAssertTrue(app.switches.firstMatch.waitForExistence(timeout: 5), "no smart downloads switch")
        sleep(2)
        try shot("dl-popover-idle")
    }

    /// «Загрузки»: the art of every row while it downloads, «Подготовка копии · 45 %».
    func testDownloadsList() throws {
        let app = launch("downloads", extra: ["-VaultSeasonSaving", "1"])
        XCTAssertTrue(app.navigationBars.firstMatch.waitForExistence(timeout: 15))
        sleep(3)
        try shot("dl-downloads-list")
        app.swipeUp(velocity: .slow)
        sleep(2)
        try shot("dl-downloads-list-2")
    }

    /// Episode 2's «…» while its copy is prepared: the header says it in a few words.
    func testEpisodeMenuWhilePreparing() throws {
        let app = launch("detail-series", extra: ["-VaultSeasonSaving", "1"])
        // the row opens at it
        let second = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", english ? "Play episode 2" : "Смотреть: серия 2")).firstMatch
        XCTAssertTrue(second.waitForExistence(timeout: 15))
        var tries = 0
        while !second.isHittable && tries < 4 { app.swipeUp(velocity: .slow); tries += 1 }
        let more = app.buttons.matching(identifier: "episode-more").element(boundBy: 1)
        XCTAssertTrue(more.waitForExistence(timeout: 5))
        more.tap()
        sleep(2)
        try shot("dl-episode-menu-preparing")
    }

    /// The offline home with nothing saved: one centred empty state.
    func testOfflineEmpty() throws {
        let app = launch("offline-home", extra: ["-VaultNoSaved", "1"])
        XCTAssertTrue(app.buttons[english ? "Try Again" : "Повторить"].firstMatch.waitForExistence(timeout: 15))
        sleep(2)
        try shot("offline-empty")
    }

    /// The offline home with saved items: «Загрузки» with the thin status row on top.
    func testOfflineWithDownloads() throws {
        let app = launch("offline-home")
        XCTAssertTrue(app.buttons[english ? "Try Again" : "Повторить"].firstMatch.waitForExistence(timeout: 15))
        sleep(3)
        try shot("offline-saved")
    }
}
