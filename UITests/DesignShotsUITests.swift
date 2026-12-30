import XCTest

/// Demo-mode design screenshots, portrait and (iPad) landscape. Skipped unless
/// `SHOTS_DIR` is set (`TEST_RUNNER_SHOTS_DIR`); `SHOTS_SCREENS` is a
/// space-separated route list (DemoMode.routes), `SHOTS_PREFIX` names the set:
///   TEST_RUNNER_SHOTS_DIR=/tmp/shots TEST_RUNNER_SHOTS_SCREENS="home album" \
///   xcodebuild test … -only-testing:VaultUITests/DesignShotsUITests
/// `SHOTS_ARGS` replaces the English launch arguments (e.g. a Dynamic Type
/// size: `-UIPreferredContentSizeCategoryName UICTContentSizeCategoryAccessibilityXXXL`,
/// Russian when it names no language); `SHOTS_TAP` taps the first button whose
/// label contains it before the shot; `SHOTS_SWIPE=left|right` swipes the
/// upper third (the Home hero) before it; `SHOTS_PAD_PORTRAIT_ONLY=1` skips landscape.
/// Files: `<prefix>-<phone|pad>[-landscape]-<route>.png`.
@MainActor
final class DesignShotsUITests: XCTestCase {
    func testDesignShots() throws {
        let env = ProcessInfo.processInfo.environment
        guard let dir = env["SHOTS_DIR"], !dir.isEmpty else { throw XCTSkip("SHOTS_DIR not set") }
        let screens = (env["SHOTS_SCREENS"] ?? "home").split(separator: " ").map(String.init)
        let prefix = env["SHOTS_PREFIX"] ?? "shot"
        let pad = UIDevice.current.userInterfaceIdiom == .pad
        let extra = env["SHOTS_ARGS"].map { $0.split(separator: " ").map(String.init) }
            ?? ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        let orientations: [(UIDeviceOrientation, String)] = pad
            ? (env["SHOTS_PAD_PORTRAIT_ONLY"] == "1" ? [(.portrait, "pad")] : [(.portrait, "pad"), (.landscapeLeft, "pad-landscape")])
            : [(.portrait, "phone")]
        for (orientation, kind) in orientations {
            XCUIDevice.shared.orientation = orientation
            for screen in screens {
                let app = XCUIApplication()
                app.launchArguments = ["-VaultDemo", "1", "-VaultScreen", screen] + extra
                app.launch()
                sleep(UInt32(env["SHOTS_DELAY"] ?? "3") ?? 3)
                if let tap = env["SHOTS_TAP"], !tap.isEmpty {
                    let button = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", tap)).firstMatch
                    if button.exists { button.tap(); sleep(2) }
                }
                if let swipe = env["SHOTS_SWIPE"], !swipe.isEmpty {
                    let a = app.coordinate(withNormalizedOffset: CGVector(dx: swipe == "right" ? 0.15 : 0.85, dy: 0.3))
                    let b = app.coordinate(withNormalizedOffset: CGVector(dx: swipe == "right" ? 0.85 : 0.15, dy: 0.3))
                    a.press(forDuration: 0.05, thenDragTo: b)
                    sleep(2)
                }
                let png = XCUIScreen.main.screenshot().pngRepresentation
                try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(prefix)-\(kind)-\(screen).png"))
                app.terminate()
            }
        }
        XCUIDevice.shared.orientation = .portrait
    }
}
