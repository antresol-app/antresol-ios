import CoreGraphics
import SwiftUI
import Testing
@testable import VaultUI

/// Where a glyph sits in the glass circle over the video, measured on the
/// rendered pixels (flat glass: the circle is a #2C2C2E disc, the glyph white).
@MainActor
@Suite struct MediaCircleButtonTests {
    /// The glyph's ink box centre minus the circle's centre, in points (x right, y down).
    private func inkOffset(_ symbol: String) throws -> CGSize {
        let scale: CGFloat = 4
        let image = try SnapshotSupport.render(MediaCircleButton(systemImage: symbol, label: "x") {}, width: 80, scale: scale)
        let w = image.width, h = image.height
        let px = SnapshotSupport.rgba(image)
        func box(_ keep: (Int) -> Bool) -> CGRect {
            var minX = w, maxX = -1, minY = h, maxY = -1
            for y in 0..<h {
                for x in 0..<w where keep(Int(px[(y * w + x) * 4])) {
                    minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
                }
            }
            return CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
        }
        let circle = box { $0 > 20 }
        let glyph = box { $0 > 150 }
        #expect(abs(circle.width / scale - Tokens.Control.minHit) < 1, "the circle is \(circle.width / scale) pt wide")
        return CGSize(width: (glyph.midX - circle.midX) / scale, height: (glyph.midY - circle.midY) / scale)
    }

    /// PiP, ✕ and «…» sit with their ink box on the circle's centre, as in the TV app.
    @Test(arguments: ["pip.enter", "pip.exit", "xmark", "ellipsis"])
    func boxCentredGlyphs(_ symbol: String) throws {
        let d = try inkOffset(symbol)
        #expect(abs(d.width) <= 0.5 && abs(d.height) <= 0.5, "\(symbol) is \(d.width), \(d.height) pt off the circle's centre")
    }

    /// A symbol with a measured optical offset gets it (the button applies `OpticalCenter`).
    @Test func lopsidedGlyphIsMovedByItsOffset() throws {
        let want = OpticalCenter.offset("captions.bubble")
        #expect(want != .zero)
        let d = try inkOffset("captions.bubble")
        // the bubble's ink box is within a quarter point of its layout box: the move shows as the offset
        #expect(abs(d.width - want.width) <= 0.75 && abs(d.height - want.height) <= 0.75, "bubble at \(d), offset \(want)")
    }
}
