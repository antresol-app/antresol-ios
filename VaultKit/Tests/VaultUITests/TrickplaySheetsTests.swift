import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
import VaultCore
@testable import VaultUI

/// The preview sheets' own cache: a cost limit in decoded bytes, decoded
/// up front so the cost is real.
@MainActor
@Suite struct TrickplaySheetsTests {
    private func jpeg(width: Int, height: Int) throws -> Data {
        let ctx = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                         space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        ctx.setFillColor(CGColor(gray: 0.5, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try #require(ctx.makeImage())
        let out = NSMutableData()
        let dest = try #require(CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, image, nil)
        #expect(CGImageDestinationFinalize(dest))
        return out as Data
    }

    @Test func decodesWithItsCostAndKeepsWithinTheLimit() throws {
        #expect(TrickplaySheets.costLimit == 48 << 20)
        // a 240×136 sheet of 10×10 frames
        let sheet = try #require(TrickplaySheets.decode(try jpeg(width: 2400, height: 1360)))
        #expect(sheet.width == 2400)
        #expect(TrickplaySheets.cost(sheet) >= 2400 * 1360 * 3)
        // a few sheets fit the limit, not RemoteImage's 300
        #expect(TrickplaySheets.costLimit / TrickplaySheets.cost(sheet) < 10)
        #expect(TrickplaySheets.decode(Data("not a jpeg".utf8)) == nil)
    }

    @Test func storedByClientAndPath() throws {
        let api = APIClient(resolver: AddressResolver(addresses: [URL(string: "http://127.0.0.1:1")!], probe: { _ in nil }), token: nil)
        let other = APIClient(resolver: AddressResolver(addresses: [URL(string: "http://127.0.0.1:2")!], probe: { _ in nil }), token: nil)
        let image = try #require(TrickplaySheets.decode(try jpeg(width: 24, height: 14)))
        TrickplaySheets.store(image, api, "/api/files/1/trickplay/0.jpg?v=k")
        #expect(TrickplaySheets.cached(api, "/api/files/1/trickplay/0.jpg?v=k") != nil)
        #expect(TrickplaySheets.cached(other, "/api/files/1/trickplay/0.jpg?v=k") == nil)
        #expect(TrickplaySheets.cached(api, "/api/files/1/trickplay/1.jpg?v=k") == nil)
    }
}
