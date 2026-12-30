import XCTest
import UIKit

/// «ТВ» against a running server with channels, filmed for review: the tab
/// bar with «ТВ», the numbered list, a star by swipe and by the context
/// menu, «Избранное», the guide with its now line, a programme's details,
/// the player's info, its channel strip, «Аудио и субтитры», a zap; then a
/// film's player with its audio menu (external and cleaned voices) and the
/// player chrome over a bright and a dark frame. Skipped unless
/// `TV_SERVER`, `TV_PROFILE` and `TV_PASSWORD` are set
/// (`TEST_RUNNER_…`); PNGs go to `TV_SHOTS_DIR`, named
/// `<phone|pad>-<lang>-<step>.png`. `TV_LANG=en` films it in English;
/// `TV_PARTS` (comma list of `tv,player,film,bounds,tabs,tracks,ext`) picks the parts;
/// `ext` needs a server with an external source whose «Демо» channels are
/// «Demo Bipbop Advanced», «Demo Mux», «Demo Bipbop» (public HLS test
/// streams) and a channel `TV_EXT_FAIL` (default «Новости 7») that never opens:
/// the list and the guide with them (every row whole), each Demo playing,
/// «Аудио и субтитры» from the stream, the failure, then `TV_EXT_FALLBACK`
/// (default «Новости 14»: its primary fails, a fallback plays) from the strip;
/// `tracks` opens the channel named `TV_CHANNEL` and films its «Аудио и
/// субтитры» (any number of voices: the menu scrolls), then a pick.
///   TEST_RUNNER_TV_SERVER=http://127.0.0.1:<port> TEST_RUNNER_TV_PROFILE=… TEST_RUNNER_TV_PASSWORD=… \
///   TEST_RUNNER_TV_SHOTS_DIR=/tmp/tv xcodebuild test … -only-testing:VaultUITests/LiveTVShotsUITests
@MainActor
final class LiveTVShotsUITests: XCTestCase {
    private var dir = ""
    private var lang = "ru"
    private let app = XCUIApplication()
    private var pad: Bool { UIDevice.current.userInterfaceIdiom == .pad }
    private var ru: Bool { lang == "ru" }

    private func t(_ ru: String, _ en: String) -> String { self.ru ? ru : en }

    func testLiveTV() throws {
        let env = ProcessInfo.processInfo.environment
        guard let server = env["TV_SERVER"], let profile = env["TV_PROFILE"], let password = env["TV_PASSWORD"],
              !server.isEmpty else { throw XCTSkip("TV_SERVER not set") }
        dir = env["TV_SHOTS_DIR"] ?? ""
        lang = env["TV_LANG"] ?? "ru"
        let parts = Set((env["TV_PARTS"] ?? "tv,player,film").split(separator: ",").map(String.init))
        continueAfterFailure = true
        XCUIDevice.shared.orientation = .portrait
        // signed in in English (a Russian keyboard garbles typed Latin keys), then the app in its language
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let home = app.buttons.matching(NSPredicate(format: "label IN %@", ["Home", "Главная"])).firstMatch
        for _ in 0..<30 where !app.textFields.firstMatch.exists && !home.exists { usleep(500_000) }
        if app.textFields.firstMatch.exists {
            signIn(server: server, profile: profile, password: password)
        }
        app.terminate()
        // the device's language (TV_DEVICE_LANG) may differ from the app's (the profile's, TV_LANG)
        let device = env["TV_DEVICE_LANG"] ?? lang
        app.launchArguments = device == "ru" ? ["-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"] : ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        if env["TV_BIGTYPE"] == "1" { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXL"] }
        app.launch()
        sleep(3)
        if pad && env["TV_FULLSCREEN"] == "1" { fullScreen() }
        if !dir.isEmpty, env["TV_DUMP"] == "1" {
            let sb = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            try? (app.debugDescription + "\n\n=== springboard ===\n" + sb.debugDescription)
                .write(toFile: dir + "/tree-\(pad ? "pad" : "phone").txt", atomically: true, encoding: .utf8)
        }
        shot("00-tabbar")
        if parts.contains("bounds") { bounds() }
        if parts.contains("tabs") { tabs() }
        if parts.contains("tv") { tvTab() }
        if parts.contains("player") { player() }
        if parts.contains("film") { film() }
        if parts.contains("tracks") { longTracks(channel: env["TV_CHANNEL"] ?? "") }
        if parts.contains("ext") { external(failing: env["TV_EXT_FAIL"] ?? "Новости 7") }
        if parts.contains("screens") { screens() }
        if parts.contains("portrait") { playback() }
    }

    /// The list and the guide, at rest and scrolled: no «Вернуться на» pill,
    /// no ghost of «Каналы | Телегид» under the bar, the guide's first row
    /// whole under the times, nothing under a minimised tab bar.
    private func screens() {
        openTV()
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", t("Вернуться на", "Back to"))).firstMatch.exists,
                       "«Вернуться на» is back")
        shot("list", delay: 2)
        assertInside(rows(), "channel row")
        app.swipeUp()
        shot("list-scrolled", delay: 2)
        app.swipeDown(); app.swipeDown()
        sleep(1)
        let guide = app.buttons[t("Телегид", "Guide")].firstMatch
        guard guide.waitForExistence(timeout: 5) else { return }
        guide.tap()
        if !app.buttons[t("Сейчас", "Now")].firstMatch.waitForExistence(timeout: 3) {
            app.segmentedControls.buttons[t("Телегид", "Guide")].firstMatch.tap()
        }
        shot("guide", delay: 3)
        let grid = app.scrollViews.element(boundBy: app.scrollViews.count > 1 ? 1 : 0)
        grid.swipeUp(velocity: .slow)
        shot("guide-scrolled", delay: 2)
        app.buttons[t("Каналы", "Channels")].firstMatch.tap()
        sleep(1)
    }

    // MARK: playback controls

    /// The player upright (or over the picture on iPad): the picture, the
    /// info under it and the channel list filling the rest; a tap brings the
    /// centre play / pause, a pause keeps it; after more than 10 s behind the
    /// live edge «В эфир» replaces «ПРЯМОЙ ЭФИР» and takes the picture back.
    private func playback() {
        openTV()
        let row = rows().element(boundBy: 2)
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        waitForPicture()
        sleep(3)
        shot("player-portrait", delay: 0)
        let playPause = app.buttons["live-play-pause"]
        if !playPause.exists || !playPause.isHittable {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: pad ? 0.4 : 0.15)).tap()
            sleep(1)
        }
        guard playPause.waitForExistence(timeout: 3) else { XCTFail("no play / pause on the picture"); closePlayer(); return }
        assertInside(app.buttons.matching(identifier: "live-play-pause"), "play / pause")
        shot("player-controls", delay: 0)
        playPause.tap()
        shot("player-paused", delay: 1)
        XCTAssertTrue(playPause.exists, "play / pause gone while paused")
        // more than 10 s behind the live edge
        sleep(13)
        let goLive = app.buttons["live-go-live"]
        XCTAssertTrue(goLive.waitForExistence(timeout: 5), "no «В эфир» behind the live edge")
        if goLive.exists { assertInside(app.buttons.matching(identifier: "live-go-live"), "«В эфир»") }
        shot("player-behind-live-paused", delay: 0)
        // play on: still behind (the pause was shorter than the live window)
        playPause.tap()
        sleep(3)
        if !goLive.isHittable { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: pad ? 0.4 : 0.15)).tap(); sleep(1) }
        shot("player-behind-live", delay: 0)
        XCTAssertTrue(goLive.exists, "«В эфир» gone after a short pause")
        if goLive.exists && goLive.isHittable { goLive.tap() }
        sleep(4)
        XCTAssertFalse(goLive.exists, "still behind the live edge after «В эфир»")
        shot("player-live-again", delay: 0)
        closePlayer()
    }

    // MARK: external channels

    private func row(named name: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label MATCHES %@", "^[0-9]+ · \(NSRegularExpression.escapedPattern(for: name))([.,].*)?$")).firstMatch
    }

    private func scrollTo(_ e: XCUIElement) {
        for _ in 0..<12 where !e.exists || !e.isHittable { app.swipeUp(); usleep(700_000) }
    }

    private func controlsUp() {
        let closeButton = app.buttons[t("Закрыть плеер", "Close Player")].firstMatch
        for _ in 0..<3 where !closeButton.isHittable {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap()
            sleep(1)
        }
    }

    private func external(failing: String) {
        openTV()
        // the one numbered list: the external channels after the own ones, every row whole
        let demo = row(named: "Demo Bipbop Advanced")
        scrollTo(demo)
        XCTAssertTrue(demo.exists, "no «Demo Bipbop Advanced» in the list")
        assertInside(rows(), "external channel row")
        shot("50-ext-list", delay: 2)
        // the guide: external rows with their programmes
        let guide = app.buttons[t("Телегид", "Guide")].firstMatch
        if !guide.isHittable { for _ in 0..<12 where !guide.isHittable { app.swipeDown(); usleep(400_000) } }
        if guide.waitForExistence(timeout: 5) {
            guide.tap()
            if !app.buttons[t("Сейчас", "Now")].firstMatch.waitForExistence(timeout: 3) {
                app.segmentedControls.buttons[t("Телегид", "Guide")].firstMatch.tap()
            }
            sleep(3)
            let demoRow = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "100 · ")).firstMatch
            for _ in 0..<10 where !demoRow.exists || !demoRow.isHittable { app.swipeUp(); usleep(700_000) }
            assertInside(app.buttons.matching(NSPredicate(format: "label MATCHES '^[0-9]+ · .*'")), "guide channel")
            shot("51-ext-guide", delay: 2)
            app.buttons[t("Каналы", "Channels")].firstMatch.tap()
            sleep(1)
        }
        // each Demo stream plays; Bipbop Advanced's tracks are the stream's own
        for (i, name) in ["Demo Bipbop Advanced", "Demo Mux", "Demo Bipbop"].enumerated() {
            let r = row(named: name)
            scrollTo(r)
            guard r.exists else { XCTFail("no «\(name)»"); continue }
            r.tap()
            waitForPicture()
            sleep(5)
            XCTAssertFalse(app.staticTexts[t("Канал сейчас не открывается", "This channel won’t open right now")].exists, "«\(name)» did not open")
            shot("52-ext-player-\(i)", delay: 0)
            controlsUp()
            assertInside(app.buttons.matching(NSPredicate(format: "label IN %@ OR identifier IN %@",
                                                          [t("Закрыть плеер", "Close Player")], ["live-tracks", "live-full-screen"])), "player control")
            shot("53-ext-player-chrome-\(i)", delay: 0)
            if i == 0 {
                let tracks = app.buttons["live-tracks"].firstMatch
                if tracks.waitForExistence(timeout: 5) {
                    tracks.tap()
                    shot("54-ext-tracks", delay: 1)
                    // a subtitle of the stream, by its own name
                    let sub = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "English")).element(boundBy: 1)
                    if sub.exists && sub.isHittable { sub.tap() } else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.05)).tap() }
                    sleep(4)
                    controlsUp()
                    tracks.tap()
                    shot("55-ext-tracks-picked", delay: 1)
                    app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.05)).tap()
                    sleep(1)
                }
            }
            closePlayer()
            openTV()
        }
        // a channel that does not open: the message once, then a zap out of it
        let bad = row(named: failing)
        scrollTo(bad)
        guard bad.exists else { XCTFail("no «\(failing)»"); return }
        bad.tap()
        let message = app.staticTexts[t("Канал сейчас не открывается", "This channel won’t open right now")].firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 40), "no failure message on «\(failing)»")
        shot("56-ext-failed", delay: 1)
        assertInside(app.buttons.matching(NSPredicate(format: "label IN %@", [t("Повторить", "Retry"), t("Закрыть плеер", "Close Player")])), "failure control")
        // out of it by the channel strip: `TV_EXT_FALLBACK` (a channel whose primary fails
        // and whose fallback plays) opens on its fallback
        let fallback = ProcessInfo.processInfo.environment["TV_EXT_FALLBACK"] ?? "Новости 14"
        let card = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", fallback)).firstMatch
        // over the picture (iPad) the strip comes up with a tap beside the panel
        if !card.exists || !card.isHittable { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap(); sleep(1) }
        for _ in 0..<6 where card.exists && !card.isHittable { app.swipeLeft(); sleep(1) }
        if card.waitForExistence(timeout: 5) && card.isHittable {
            card.tap()
            sleep(12)
            XCTAssertFalse(message.exists, "«\(fallback)» did not open on its fallback")
            shot("57-ext-fallback-playing", delay: 0)
        } else {
            XCTFail("no «\(fallback)» in the strip")
        }
        closePlayer()
    }

    // MARK: many voices

    /// A channel with 8 voices and 5+ subtitles: the whole menu fits or
    /// scrolls on the narrowest phone, a voice picked deep in it sticks.
    private func longTracks(channel: String) {
        openTV()
        let row = app.buttons.matching(NSPredicate(format: "label MATCHES %@", "^[0-9]+ · \(NSRegularExpression.escapedPattern(for: channel)).*")).firstMatch
        for _ in 0..<6 where !row.exists || !row.isHittable { app.swipeUp(); sleep(1) }
        XCTAssertTrue(row.waitForExistence(timeout: 10), "no channel «\(channel)»")
        shot("15-list-logo", delay: 2)
        row.tap()
        waitForPicture()
        sleep(3)
        shot("16-player-logo", delay: 0)
        let tracks = app.buttons["live-tracks"].firstMatch
        if !tracks.isHittable { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap(); sleep(1) }
        guard tracks.waitForExistence(timeout: 5) else { XCTFail("no «Аудио и субтитры»"); return }
        tracks.tap()
        shot("17-tracks-long", delay: 1)
        // many entries: «Аудио» and «Субтитры» are submenus
        let audioMenu = app.buttons["live-tracks-audio"].firstMatch
        if audioMenu.waitForExistence(timeout: 2) {
            audioMenu.tap()
            shot("17b-tracks-audio", delay: 1)
        }
        // every voice on screen, within the window
        assertInside(app.buttons.matching(NSPredicate(format: "label CONTAINS %@ OR label CONTAINS %@", "Русск", "Оригинал")), "track")
        app.swipeUp()
        shot("18-tracks-long-scrolled", delay: 1)
        let deep = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Commentary")).firstMatch
        if deep.exists && deep.isHittable { deep.tap() } else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.05)).tap() }
        sleep(3)
        if !tracks.isHittable { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap(); sleep(1) }
        tracks.tap()
        shot("19-tracks-picked", delay: 1)
        let subsMenu = app.buttons["live-tracks-subtitles"].firstMatch
        if subsMenu.waitForExistence(timeout: 2) {
            subsMenu.tap()
            shot("19a-tracks-subtitles", delay: 1)
            let uk = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Українська")).firstMatch
            if uk.exists && uk.isHittable { uk.tap() } else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.05)).tap() }
            sleep(3)
            if !tracks.isHittable { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap(); sleep(1) }
            tracks.tap()
            shot("19c-tracks-both-picked", delay: 1)
        }
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.05)).tap()
        sleep(1)
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(2)
        if !tracks.isHittable { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap(); sleep(1) }
        if tracks.isHittable {
            tracks.tap()
            shot("19b-tracks-landscape", delay: 1)
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)).tap()
            sleep(1)
        }
        XCUIDevice.shared.orientation = .portrait
        sleep(2)
        closePlayer()
        if app.buttons[t("Закрыть плеер", "Close Player")].exists { closePlayer() }
        openTV()
        let guide = app.buttons[t("Телегид", "Guide")].firstMatch
        if guide.waitForExistence(timeout: 5) {
            guide.tap()
            if !app.buttons[t("Сейчас", "Now")].firstMatch.waitForExistence(timeout: 3) {
                app.segmentedControls.buttons[t("Телегид", "Guide")].firstMatch.tap()
            }
            shot("15b-guide-logo", delay: 4)
            app.buttons[t("Каналы", "Channels")].firstMatch.tap()
            sleep(1)
        }
    }

    // MARK: nothing outside the window

    /// Every element `query` finds that shows on screen lies inside the
    /// window from side to side (a row wider than the screen pushes its
    /// edges off: ✕ and ▼ were cut on a 393-pt iPhone).
    private func assertInside(_ query: XCUIElementQuery, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        // the app's frame: on iPad windows.firstMatch can be a zero-size helper window
        let window = app.frame
        var checked = 0
        // one snapshot of the elements: a list refreshing underneath cannot pull one away mid-check
        for e in query.allElementsBoundByIndex.prefix(80) {
            guard e.exists else { continue }
            let f = e.frame
            guard !f.isEmpty, f.maxY > window.minY, f.minY < window.maxY, f.width < window.width * 3 else { continue }
            // something scrolled sideways out of view (a strip, the chips, the guide) is not «cut»
            guard f.maxX > window.minX + 1, f.minX < window.maxX - 1 else { continue }
            checked += 1
            XCTAssertGreaterThanOrEqual(f.minX, window.minX - 0.5, "\(what) «\(e.label)» starts left of the window: \(f)", file: file, line: line)
            XCTAssertLessThanOrEqual(f.maxX, window.maxX + 0.5, "\(what) «\(e.label)» ends right of the window: \(f)", file: file, line: line)
        }
        XCTAssertGreaterThan(checked, 0, "no \(what) checked", file: file, line: line)
    }

    private func bounds() {
        openTV()
        // the list: every row whole
        assertInside(rows(), "channel row")
        // the guide: the channel column and the controls
        let guide = app.buttons[t("Телегид", "Guide")].firstMatch
        if guide.waitForExistence(timeout: 5) {
            guide.tap()
            if !app.buttons[t("Сейчас", "Now")].firstMatch.waitForExistence(timeout: 3) {
                app.segmentedControls.buttons[t("Телегид", "Guide")].firstMatch.tap()
            }
            sleep(3)
            assertInside(app.buttons.matching(NSPredicate(format: "label MATCHES '^[0-9]+ · .*'")), "guide channel")
            assertInside(app.buttons.matching(NSPredicate(format: "label IN %@", [t("Раньше", "Earlier"), t("Сейчас", "Now"), t("Позже", "Later")])), "guide control")
            app.buttons[t("Каналы", "Channels")].firstMatch.tap()
            sleep(1)
        }
        // the player: every control and line of the info
        let row = rows().element(boundBy: 2)
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        waitForPicture()
        // the controls up (a tap toggles them over the picture on iPad and a phone on its side)
        let closeButton = app.buttons[t("Закрыть плеер", "Close Player")].firstMatch
        for _ in 0..<3 where !closeButton.isHittable {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap()
            sleep(1)
        }
        assertInside(app.buttons.matching(NSPredicate(format: "label IN %@ OR identifier IN %@",
                                                      [t("Закрыть плеер", "Close Player")], ["live-tracks", "live-full-screen"])), "player control")
        // the channel's info (one element); the strip under it scrolls sideways and is not checked
        assertInside(app.descendants(matching: .any).matching(identifier: "live-info"), "player info")
        shot("40-bounds-player", delay: 0)
        closePlayer()
    }

    // MARK: every section's top bar (iPhone: «Поиск» is its loupe)

    private func tabs() {
        for (name, file) in [(t("Кино", "Movies & Shows"), "30-tab-kino"), (t("ТВ", "TV"), "31-tab-tv"),
                             (t("Музыка", "Music"), "32-tab-music"), (t("Книги", "Books"), "33-tab-books")] {
            let tab = app.buttons[name].firstMatch
            guard tab.waitForExistence(timeout: 10) else { XCTFail("no «\(name)»"); continue }
            tab.tap()
            shot(file, delay: 3)
            if !pad {
                XCTAssertTrue(app.buttons[t("Поиск", "Search")].firstMatch.exists, "no search loupe in «\(name)»")
            }
        }
        if !pad {
            app.buttons[t("Поиск", "Search")].firstMatch.tap()
            shot("34-search-pushed", delay: 2)
            app.navigationBars.buttons.firstMatch.tap()
            sleep(1)
        }
    }

    // MARK: «ТВ»

    private func openTV() {
        let tv = app.buttons[t("ТВ", "TV")].firstMatch
        XCTAssertTrue(tv.waitForExistence(timeout: 15), "no «ТВ» tab")
        tv.tap()
        sleep(2)
    }

    private func rows() -> XCUIElementQuery {
        // a row says «N · name. programme…»
        app.buttons.matching(NSPredicate(format: "label MATCHES '^[0-9]+ · .*'"))
    }

    private func tvTab() {
        openTV()
        shot("01-channels", delay: 3)
        let row = rows().element(boundBy: 1)
        if row.waitForExistence(timeout: 10) {
            row.swipeLeft()
            shot("02-swipe-star", delay: 1)
            let star = app.buttons[t("Добавить в избранное", "Add to Favorites")].firstMatch
            if star.exists { star.tap() } else { app.tap() }
            sleep(1)
            let other = rows().element(boundBy: 3)
            other.press(forDuration: 1.2)
            shot("03-context-menu", delay: 1)
            let add = app.buttons[t("Добавить в избранное", "Add to Favorites")].firstMatch
            if add.exists { add.tap() } else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.05)).tap() }
            sleep(1)
            // a press that became a tap opened the channel: back to the list
            if app.buttons[t("Закрыть плеер", "Close Player")].exists { closePlayer() }
        }
        let favs = app.buttons[t("Избранное", "Favorites")].firstMatch
        if favs.waitForExistence(timeout: 5) {
            favs.tap()
            shot("04-favourites", delay: 2)
            app.buttons[t("Все", "All")].firstMatch.tap()
            sleep(1)
        }
        let guide = app.buttons[t("Телегид", "Guide")].firstMatch
        if guide.waitForExistence(timeout: 5) {
            guide.tap()
            // iPad: a segment of a fitted picker may need its own element
            let nowButton = app.buttons[t("Сейчас", "Now")].firstMatch
            if !nowButton.waitForExistence(timeout: 3) {
                let seg = app.segmentedControls.buttons[t("Телегид", "Guide")].firstMatch
                if seg.exists { seg.tap() } else { guide.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
            }
            shot("05-guide", delay: 4)
            if ProcessInfo.processInfo.environment["TV_DUMP"] == "1" {
                try? app.debugDescription.write(toFile: dir + "/tree-guide.txt", atomically: true, encoding: .utf8)
            }
            // a programme on air: the second block of the first row is usually it
            let blocks = app.buttons.matching(NSPredicate(format: "value CONTAINS %@", t("В эфире", "On Air")))
            _ = blocks.firstMatch.waitForExistence(timeout: 5)
            if let block = (0..<blocks.count).map({ blocks.element(boundBy: $0) }).first(where: { $0.isHittable }) {
                block.tap()
                shot("06-programme", delay: 2)
                let close = app.buttons[t("Закрыть", "Close")].firstMatch
                if close.exists { close.tap() } else { app.swipeDown() }
                sleep(1)
            }
            if pad {
                XCUIDevice.shared.orientation = .landscapeLeft
                shot("05b-guide-landscape", delay: 3)
                XCUIDevice.shared.orientation = .portrait
                sleep(2)
            }
            app.buttons[t("Каналы", "Channels")].firstMatch.tap()
            sleep(1)
        }
        if pad {
            XCUIDevice.shared.orientation = .landscapeLeft
            shot("01b-channels-landscape", delay: 3)
            XCUIDevice.shared.orientation = .portrait
            sleep(2)
        }
    }

    // MARK: the player

    private func player() {
        openTV()
        let row = rows().element(boundBy: 2)
        XCTAssertTrue(row.waitForExistence(timeout: 15), "no channel row")
        row.tap()
        waitForPicture()
        shot("07-player-info", delay: 0)
        sleep(6)
        shot("08-player-clean", delay: 0)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap()
        shot("09-player-strip", delay: 1)
        let tracks = app.buttons["live-tracks"].firstMatch
        if tracks.waitForExistence(timeout: 3) {
            tracks.tap()
            shot("10-tracks-menu", delay: 1)
            // another voice, then subtitles: the stream switches its renditions
            let english = app.buttons["English"].firstMatch
            if english.exists { english.tap() } else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
            sleep(2)
            if !tracks.isHittable { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap(); sleep(1) }
            tracks.tap()
            sleep(1)
            let subs = app.buttons[t("Русские", "Russian")].firstMatch
            if subs.exists { subs.tap() } else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
            sleep(3)
            if !tracks.isHittable { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap(); sleep(1) }
            tracks.tap()
            shot("10b-tracks-picked", delay: 1)
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            sleep(1)
        }
        let up = app.buttons[t("Следующий канал", "Next Channel")].firstMatch
        if !up.isHittable { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap(); sleep(1) }
        if up.exists {
            up.tap()
            for i in 0..<4 { shot(String(format: "11-zap-%02d", i), delay: 0) }
            waitForPicture()
            shot("12-after-zap", delay: 1)
        }
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(2)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap()
        shot("13-player-landscape", delay: 1)
        XCUIDevice.shared.orientation = .portrait
        sleep(2)
        closePlayer()
        shot("14-back-to-list", delay: 2)
    }

    private func closePlayer() {
        let close = app.buttons[t("Закрыть плеер", "Close Player")].firstMatch
        for _ in 0..<3 where close.exists {
            if !close.isHittable { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap(); usleep(600_000) }
            if close.exists && close.isHittable { close.tap() }
            sleep(2)
        }
    }

    // MARK: a film: its audio menu and the chrome bright / dark

    private func film() {
        let kino = app.buttons[t("Кино", "Movies & Shows")].firstMatch
        XCTAssertTrue(kino.waitForExistence(timeout: 15), "no «Кино» tab")
        kino.tap()
        sleep(2)
        let card = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Тихий дом'")).firstMatch
        for _ in 0..<8 where !card.exists || !card.isHittable { app.swipeUp(); sleep(1) }
        guard card.exists else { XCTFail("no «Тихий дом»"); return }
        card.tap()
        sleep(2)
        let watch = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ OR label BEGINSWITH %@", t("Смотреть", "Play"), t("Продолжить", "Resume"))).firstMatch
        XCTAssertTrue(watch.waitForExistence(timeout: 10), "no «Смотреть»")
        watch.tap()
        sleep(8)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)).tap()
        shot("20-film-chrome-bright", delay: 1)
        let more = app.buttons["player-more"].firstMatch
        if more.waitForExistence(timeout: 5) {
            more.tap()
            // «…» › «Аудио»
            let audio = app.buttons["player-menu-audio"].firstMatch
            if audio.waitForExistence(timeout: 3) { audio.tap() }
            shot("21-film-audio-menu", delay: 1)
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15)).tap()
            sleep(1)
        }
        // paused: the chrome holds over the frame (bright picture, dark letterbox)
        let pause = app.buttons[t("Пауза", "Pause")].firstMatch
        if !pause.isHittable { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15)).tap(); sleep(1) }
        if pause.exists { pause.tap() }
        shot("22-film-paused", delay: 2)
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(3)
        if !app.buttons["player-more"].firstMatch.isHittable { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15)).tap() }
        shot("23-film-landscape", delay: 1)
        XCUIDevice.shared.orientation = .portrait
        sleep(2)
        closePlayer()
    }

    // MARK: helpers

    /// iPadOS windowed apps: Settings › Multitasking & Gestures › Full Screen Apps,
    /// so the app fills the screen as most people run it.
    private func fullScreen() {
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        settings.launch()
        sleep(2)
        let row = settings.buttons.matching(NSPredicate(format: "label CONTAINS 'Multitasking'")).firstMatch
        let cell = settings.cells.matching(NSPredicate(format: "label CONTAINS 'Multitasking'")).firstMatch
        if row.waitForExistence(timeout: 3) { row.tap() } else if cell.exists { cell.tap() } else {
            for _ in 0..<4 where !row.exists { settings.swipeUp() }
            if row.exists { row.tap() }
        }
        sleep(2)
        let full = settings.buttons["com.apple.settings.multitaskingAndGestures.fullScreenApps"].firstMatch
        if full.waitForExistence(timeout: 3) { full.tap() }
        sleep(1)
        settings.terminate()
        app.activate()
        sleep(2)
    }

    private func signIn(server: String, profile: String, password: String) {
        let who = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", profile)).firstMatch
        let address = app.textFields.firstMatch
        if address.waitForExistence(timeout: 10) {
            address.tap()
            address.typeText(server)
            for _ in 0..<3 where !who.exists {
                let connect = app.buttons.matching(NSPredicate(format: "label IN %@", ["Connect", "Подключиться"])).firstMatch
                if connect.exists { connect.tap() }
                _ = who.waitForExistence(timeout: 10)
            }
        }
        XCTAssertTrue(who.waitForExistence(timeout: 20), "no profile «\(profile)»")
        who.tap()
        let field = app.secureTextFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "no password field")
        field.tap()
        field.typeText(password)
        app.buttons.matching(NSPredicate(format: "label IN %@", ["Sign In", "Войти"])).firstMatch.tap()
        sleep(4)
    }

    /// «Канал запускается…» went away (or 30 s passed).
    private func waitForPicture() {
        let starting = app.staticTexts[t("Канал запускается…", "Starting the channel…")].firstMatch
        for _ in 0..<60 {
            if !starting.exists { break }
            usleep(500_000)
        }
        sleep(2)
    }

    private func shot(_ name: String, delay: UInt32 = 2) {
        if delay > 0 { sleep(delay) }
        guard !dir.isEmpty else { return }
        let kind = pad ? "pad" : "phone\(Int(app.windows.firstMatch.frame.width))"
        let prefix = ProcessInfo.processInfo.environment["TV_PREFIX"].map { $0 + "-" } ?? ""
        let big = ProcessInfo.processInfo.environment["TV_BIGTYPE"] == "1" ? "-big" : ""
        try? XCUIScreen.main.screenshot().pngRepresentation
            .write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(prefix)\(kind)\(big)-\(lang)-\(name).png"))
    }
}
