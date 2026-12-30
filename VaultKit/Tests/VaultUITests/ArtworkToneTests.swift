import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import VaultUI

/// The one colour of a cover behind the music player.
struct ArtworkToneTests {
    typealias RGB = (r: CGFloat, g: CGFloat, b: CGFloat)

    /// A square PNG: the left half one colour, the right half another.
    static func png(_ left: RGB, _ right: RGB) throws -> Data {
        let side = 96
        let ctx = try #require(CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                         space: CGColorSpaceCreateDeviceRGB(),
                                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        for (i, c) in [left, right].enumerated() {
            ctx.setFillColor(red: c.r, green: c.g, blue: c.b, alpha: 1)
            ctx.fill(CGRect(x: i * side / 2, y: 0, width: side / 2, height: side))
        }
        let image = try #require(ctx.makeImage())
        let data = NSMutableData()
        let out = try #require(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(out, image, nil)
        #expect(CGImageDestinationFinalize(out))
        return data as Data
    }

    @Test func blackDoesNotDullTheTone() async throws {
        let tone = try #require(await ArtworkColors.tone(try Self.png((0.55, 0.2, 0.15), (0, 0, 0))))
        #expect(tone.red > 0.45)
        #expect(tone.red > tone.green * 2)
    }

    @Test func aLightCoverIsHeldDarkEnoughForWhiteText() async throws {
        let tone = try #require(await ArtworkColors.tone(try Self.png((1, 1, 1), (0.9, 0.9, 0.8))))
        #expect(max(tone.red, tone.green, tone.blue) <= ArtworkColors.toneCeiling + 0.001)
    }

    @Test func aBlackCoverStaysBlack() async throws {
        let tone = try #require(await ArtworkColors.tone(try Self.png((0, 0, 0), (0.05, 0.05, 0.05))))
        #expect(max(tone.red, tone.green, tone.blue) < 0.1)
    }

    @Test func noImageNoTone() async {
        #expect(await ArtworkColors.tone(Data("no".utf8)) == nil)
    }
}
