import XCTest

/// The voice-overs of a download. Settings → «Загрузки» → «Озвучки» and its
/// page; the ↓ list's «Озвучки» row and its checklist; the sheet of «Спрашивать каждый раз»
/// (`-VaultAudioMode ask`); the offline player's audio menu over a copy with two named voice-overs
/// (`-VaultMultiAudio 1`, silent). Skipped unless `SHOTS_DIR` is set (`TEST_RUNNER_SHOTS_DIR`).
/// Files: `<phone|pad-portrait>-audio-<what>.png`.
@MainActor
final class AudioPickShotsUITests: XCTestCase {
    private var dir = ""
    private var kind = ""
    private var english = false

    override func setUpWithError() throws {
        let env = ProcessInfo.processInfo.environment
        guard let dir = env["SHOTS_DIR"], !dir.isEmpty else { throw XCTSkip("SHOTS_DIR not set") }
        self.dir = dir
        english = env["SHOTS_LANG"] == "en"
        if UIDevice.current.userInterfaceIdiom == .pad {
            XCUIDevice.shared.orientation = .landscapeLeft
            kind = "pad"
        } else {
            kind = "phone"
        }
    }

    private func launch(_ screen: String, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        let language = english ? ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"] : ["-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        app.launchArguments = ["-VaultDemo", "1", "-VaultScreen", screen] + language + extra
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
        try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(kind)-audio-\(name)\(suffix).png"))
    }

    func testSettings() throws {
        let app = launch("settings")
        let row = app.buttons["settings-download-audio"]
        XCTAssertTrue(row.waitForExistence(timeout: 15), "no «Озвучки» row")
        sleep(1)
        try shot("settings")
        row.tap()
        XCTAssertTrue(app.buttons["audio-mode-ask"].waitForExistence(timeout: 5))
        sleep(1)
        try shot("settings-page")
    }

    func testTitleMenu() throws {
        let app = launch("detail-series", extra: ["-VaultSeasonSaving", "1"])
        let bar = app.buttons["title-downloads"]
        XCTAssertTrue(bar.waitForExistence(timeout: 15))
        bar.tap()
        let row = app.buttons["title-audio"]
        XCTAssertTrue(row.waitForExistence(timeout: 8), "no «Озвучки» in the ↓ list")
        sleep(2)
        try shot("menu")
        row.tap()
        XCTAssertTrue(app.buttons["audio-track-1"].waitForExistence(timeout: 5))
        sleep(1)
        try shot("checklist")
        app.buttons["audio-track-1"].tap()
        sleep(1)
        try shot("checklist-override")
        app.buttons["audio-back"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        sleep(1)
        try shot("menu-override")
    }

    func testAskSheet() throws {
        let app = launch("video-quality", extra: ["-VaultAudioMode", "ask"])
        XCTAssertTrue(app.buttons["ask-download"].waitForExistence(timeout: 15), "no ask sheet")
        sleep(2)
        try shot("ask")
    }

    func testOfflinePlayerAudioMenu() throws {
        let app = launch("player-tracks", extra: ["-VaultMultiAudio", "1"])
        let more = app.buttons["player-more"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 15))
        sleep(2)
        more.tap()
        let audio = app.buttons["player-menu-audio"].firstMatch
        XCTAssertTrue(audio.waitForExistence(timeout: 5), "no «Аудио» row in «…»")
        audio.tap()
        // the copy's tracks by their voice-overs' names (uiso/name), not «Русский»
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Северный ветер'")).firstMatch.waitForExistence(timeout: 5),
                      "the copy's track names are missing")
        sleep(1)
        try shot("player-menu")
    }
}
