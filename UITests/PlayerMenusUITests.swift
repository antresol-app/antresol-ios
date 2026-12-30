import XCTest

/// The video player's «…» holds the subtitle and audio tracks (the Apple TV
/// app), and «Ещё» in «Сейчас играет» opens. With `SHOTS_DIR` set
/// (`TEST_RUNNER_SHOTS_DIR`) each open menu is saved as a PNG there.
@MainActor
final class PlayerMenusUITests: XCTestCase {
    private func launch(_ screen: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-VaultDemo", "1", "-AppleLanguages", "(ru)", "-VaultScreen", screen]
        app.launch()
        return app
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["SHOTS_DIR"], !dir.isEmpty else { return }
        sleep(1)
        let png = XCUIScreen.main.screenshot().pngRepresentation
        try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("app-\(name)-phone.png"))
    }

    func testPlayerMoreHoldsSubtitlesAndAudio() {
        let app = launch("player-tracks")
        let more = app.buttons["player-more"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 15))
        more.tap()
        // the top level is a row per category (the TV app), each a submenu
        let subtitles = app.buttons["player-menu-subtitles"].firstMatch
        let audio = app.buttons["player-menu-audio"].firstMatch
        XCTAssertTrue(subtitles.waitForExistence(timeout: 5), "no «Субтитры» row in «…»")
        XCTAssertTrue(audio.exists, "no «Аудио» row in «…»")
        XCTAssertLessThan(subtitles.frame.minY, audio.frame.minY, "«Субтитры» comes first")
        shot(app, "player-menu-more")
        // the demo clip's tracks are named in the interface language (Russian here)
        subtitles.tap()
        XCTAssertTrue(app.buttons["Английский"].waitForExistence(timeout: 5), "no subtitle rows in «Субтитры»")
        shot(app, "player-menu-subtitles")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15)).tap()
        XCTAssertTrue(more.waitForExistence(timeout: 5))
        if !more.isHittable { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap() }
        more.tap()
        XCTAssertTrue(audio.waitForExistence(timeout: 5))
        audio.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Английский · '")).firstMatch.waitForExistence(timeout: 5),
                      "no audio rows in «Аудио»")
        shot(app, "player-menu-audio")
    }

    /// On a phone held upright the open volume fits the top bar (it takes the
    /// PiP/AirPlay capsule's place) and a tap on the picture closes it.
    func testPlayerVolumeFitsAndClosesOnTap() {
        let app = launch("player")
        let open = app.buttons["Показать громкость"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 15))
        let speaker = open.frame
        open.tap()
        let close = app.buttons["Скрыть громкость"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        // the speaker never moves: the track opens to its left over the row
        // (the element's frame is the whole glass capsule, so compare its
        // trailing edge and its height, which are the speaker's)
        for _ in 0..<4 {
            XCTAssertEqual(close.frame.maxX, speaker.maxX, accuracy: 1, "the speaker moved as the volume opened")
            XCTAssertEqual(close.frame.midY, speaker.midY, accuracy: 1, "the speaker moved as the volume opened")
        }
        let window = app.windows.firstMatch.frame
        XCTAssertLessThanOrEqual(close.frame.maxX, window.maxX, "the volume runs off the screen")
        XCTAssertGreaterThanOrEqual(app.buttons["Закрыть плеер"].firstMatch.frame.minX, window.minX, "✕ runs off the screen")
        shot(app, "player-volume")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap()
        XCTAssertTrue(open.waitForExistence(timeout: 5), "a tap on the picture left the volume open")
        XCTAssertEqual(open.frame.maxX, speaker.maxX, accuracy: 1, "the speaker moved as the volume closed")
    }

    func testNowPlayingMoreMenuOpens() {
        let app = launch("now-playing")
        let more = app.buttons["now-playing-more"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 15))
        more.tap()
        // «Перейти к альбому» with the album's name under it (Apple Music)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Перейти к альбому'")).firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["В плейлист"].exists, "no quick actions on top")
        shot(app, "now-playing-menu")
    }
}

extension PlayerMenusUITests {
    /// A swipe down on the cover collapses «Сейчас играет» (the grabber's
    /// button is the proof it was open).
    func testNowPlayingSwipeDownDismisses() {
        let app = launch("now-playing")
        let more = app.buttons["now-playing-more"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 15))
        // the card is in the tree while it still slides in, and a finger put down then is ignored
        sleep(2)
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
        let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.8)) // a finger never goes straight down
        from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0)
        XCTAssertTrue(more.waitForNonExistence(timeout: 5), "swipe down did not dismiss Now Playing")
    }

    func testNowPlayingSwipeDownDismissesWithLyricsOpen() {
        let app = launch("now-playing")
        XCTAssertTrue(app.buttons["now-playing-more"].firstMatch.waitForExistence(timeout: 15))
        let lyrics = app.buttons["Текст песни"].firstMatch
        XCTAssertTrue(lyrics.waitForExistence(timeout: 5))
        lyrics.tap()
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12))
        let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
        from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0)
        XCTAssertTrue(app.buttons["now-playing-more"].firstMatch.waitForNonExistence(timeout: 5), "swipe down did not dismiss with lyrics")
    }

    /// The lyrics own the drag in their area: pulled down past their top,
    /// they close the player too.
    func testPullingTheLyricsDownDismisses() {
        let app = launch("now-playing")
        XCTAssertTrue(app.buttons["now-playing-more"].firstMatch.waitForExistence(timeout: 15))
        let lyrics = app.buttons["Текст песни"].firstMatch
        XCTAssertTrue(lyrics.waitForExistence(timeout: 5))
        lyrics.tap()
        sleep(1)
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
        let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
        // the first pull brings a followed line back to the top, the next goes past it
        for _ in 0..<3 where app.buttons["now-playing-more"].firstMatch.exists {
            from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0)
            sleep(1)
        }
        XCTAssertTrue(app.buttons["now-playing-more"].firstMatch.waitForNonExistence(timeout: 5), "pulling the lyrics down did not dismiss")
    }

    func testNowPlayingSwipeDownFromGrabberDismisses() {
        let app = launch("now-playing")
        XCTAssertTrue(app.buttons["now-playing-more"].firstMatch.waitForExistence(timeout: 15))
        let grabber = app.buttons["Свернуть"].firstMatch
        XCTAssertTrue(grabber.exists)
        grabber.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.7)), withVelocity: .slow, thenHoldForDuration: 0)
        XCTAssertTrue(app.buttons["now-playing-more"].firstMatch.waitForNonExistence(timeout: 5), "swipe from the grabber did not dismiss")
    }

    /// The mini player follows Music: play and next above the tab bar, play
    /// alone once a scroll collapses the tab bar beside it.
    func testMiniPlayerCollapsesWithTheTabBar() {
        let app = XCUIApplication()
        app.launchArguments = ["-VaultDemo", "1", "-VaultScreen", "album-playing", "-AppleLanguages", "(ru)"]
        app.launch()
        let play = app.buttons["Играть"].firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["Следующий трек"].exists)
        XCTAssertFalse(app.buttons["Предыдущий трек"].exists)
        shot(app, "mini-player")
        app.swipeUp()
        XCTAssertTrue(play.waitForExistence(timeout: 5))
        let collapsed = NSPredicate(format: "exists == false")
        expectation(for: collapsed, evaluatedWith: app.buttons["Следующий трек"])
        waitForExpectations(timeout: 5)
        shot(app, "mini-player-inline")
    }
}
