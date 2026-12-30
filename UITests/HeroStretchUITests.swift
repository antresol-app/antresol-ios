import XCTest

/// Pulling a page down stretches its full-bleed picture (the TV app): no black
/// strip opens above it. Home and a title's page.
@MainActor
final class HeroStretchUITests: XCTestCase {
    func testHomeHeroStretches() throws { try check("home") }
    func testDetailHeaderStretches() throws { try check("detail-movie") }

    private func check(_ screen: String) throws {
        let app = XCUIApplication()
        app.launchArguments = ["-VaultDemo", "1", "-VaultScreen", screen, "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        sleep(4)
        // the drag spins the main run loop while it holds: a timer takes the screen then
        var shot: Data?
        let timer = Timer(timeInterval: 3, repeats: false) { _ in
            MainActor.assumeIsolated { shot = XCUIScreen.main.screenshot().pngRepresentation }
        }
        RunLoop.main.add(timer, forMode: .common)
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
        let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
        from.press(forDuration: 0.1, thenDragTo: to, withVelocity: 600, thenHoldForDuration: 5)
        timer.invalidate()
        let png = try XCTUnwrap(shot, "no screenshot while the drag held")
        let picture = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        picture.name = "pulled-\(screen)"
        picture.lifetime = .keepAlways
        add(picture)
        if let dir = ProcessInfo.processInfo.environment["SHOTS_DIR"], !dir.isEmpty {
            try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("pulled-\(screen).png"))
        }
        XCTAssertGreaterThan(try brightness(png), 12, "a black strip opened above the picture")
    }

    /// Mean brightness (0…255) of a strip just under the status bar, between the bar's title and its buttons.
    private func brightness(_ png: Data) throws -> Double {
        let image = try XCTUnwrap(UIImage(data: png)?.cgImage)
        let k = Double(image.width) / 393
        let strip = try XCTUnwrap(image.cropping(to: CGRect(x: 150 * k, y: 62 * k, width: 100 * k, height: 12 * k)))
        var px = [UInt8](repeating: 0, count: 100 * 12)
        let ctx = try XCTUnwrap(CGContext(data: &px, width: 100, height: 12, bitsPerComponent: 8, bytesPerRow: 100,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        ctx.draw(strip, in: CGRect(x: 0, y: 0, width: 100, height: 12))
        return Double(px.reduce(0) { $0 + Int($1) }) / Double(px.count)
    }
}
