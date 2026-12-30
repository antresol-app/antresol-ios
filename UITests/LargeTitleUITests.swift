import XCTest
import UIKit

/// A tab's large title (the page's own first row, `TabTitle`) is there in
/// pixels, not only in the accessibility tree: an opaque navigation bar
/// background drawn over it left «ТВ» an empty black band on iPhone (the
/// title's frame was there, its text was not). The test reads the screenshot
/// under the title's frame and wants light text pixels in it.
/// `TITLE_SHOTS_DIR` keeps the PNGs.
@MainActor
final class LargeTitleUITests: XCTestCase {
    private let app = XCUIApplication()

    private func launch(_ screen: String) {
        app.launchArguments = ["-VaultDemo", "1", "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU", "-VaultScreen", screen]
        app.launch()
    }

    /// The share of light pixels (text on the dark background) inside `frame`.
    private func lightShare(in frame: CGRect, of shot: XCUIScreenshot) -> Double {
        guard let cg = shot.image.cgImage else { return 0 }
        let scale = CGFloat(cg.width) / shot.image.size.width
        let rect = CGRect(x: frame.minX * scale, y: frame.minY * scale, width: frame.width * scale, height: frame.height * scale)
            .integral.intersection(CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        guard !rect.isEmpty, let crop = cg.cropping(to: rect) else { return 0 }
        let w = crop.width, h = crop.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return 0 }
        ctx.draw(crop, in: CGRect(x: 0, y: 0, width: w, height: h))
        var light = 0
        for i in stride(from: 0, to: px.count, by: 4) where (Int(px[i]) + Int(px[i + 1]) + Int(px[i + 2])) / 3 > 160 { light += 1 }
        return Double(light) / Double(w * h)
    }

    private func save(_ shot: XCUIScreenshot, _ name: String) {
        let kind = UIDevice.current.userInterfaceIdiom == .pad ? "pad" : "phone"
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = "\(kind)-\(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
        if let dir = ProcessInfo.processInfo.environment["TITLE_SHOTS_DIR"], !dir.isEmpty {
            try? shot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(kind)-\(name).png"))
        }
    }

    private func assertTitleDrawn(_ screen: String, _ title: String, file: StaticString = #filePath, line: UInt = #line) {
        launch(screen)
        let text = app.staticTexts[title].firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 10), "no «\(title)» on the page", file: file, line: line)
        sleep(2)
        // the page draws the only title: a second, small one in the bar floated over the posters
        XCTAssertFalse(app.navigationBars.staticTexts[title].exists, "«\(title)» is in the bar as well", file: file, line: line)
        let shot = XCUIScreen.main.screenshot()
        save(shot, screen)
        let share = lightShare(in: text.frame, of: shot)
        XCTAssertGreaterThan(share, 0.05, "«\(title)» is in the tree at \(text.frame) but not drawn (light share \(share))",
                             file: file, line: line)
    }

    func testTVLargeTitleIsDrawn() { assertTitleDrawn("tv", "ТВ") }
    func testMoviesLargeTitleIsDrawn() { assertTitleDrawn("movies", "Кино") }
}
