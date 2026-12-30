import SwiftUI
import ImageIO

/// Dominant colours of a cover for the player's backdrop: the artwork is
/// shrunk to a tiny grid and the most colourful cells are picked, so a grey
/// cover still gives grey and a vivid one a rich field.
enum ArtworkColors {
    /// The width of the image the colours are taken from (`imageURL`'s smallest step).
    static let sampleWidth = 160

    /// The brightest a tone gets: white text stays readable over it.
    nonisolated static let toneCeiling = 0.6
    /// A mean washes out: the tone keeps this much more of its hue.
    nonisolated static let toneSaturation = 1.3

    /// A cover's one colour (the music player's field).
    nonisolated struct Tone: Equatable, Sendable {
        var red, green, blue: Double
        var color: Color { Color(red: red, green: green, blue: blue) }
    }

    private typealias Cell = (r: Double, g: Double, b: Double)

    /// Up to `count` distinct colours, most vivid first; empty when the data is
    /// no image. Decoded off the main actor.
    @concurrent static func dominant(_ data: Data, count: Int = 4) async -> [Color] {
        let cells = cells(data)
        var picked: [Cell] = []
        for c in cells.sorted(by: { score($0) > score($1) }) {
            let far = picked.allSatisfy { abs($0.r - c.r) + abs($0.g - c.g) + abs($0.b - c.b) > 0.45 }
            if far { picked.append(c) }
            if picked.count == count { break }
        }
        if picked.isEmpty, let c = cells.first { picked = [c] }
        return picked.map { Color(red: $0.r, green: $0.g, blue: $0.b) }
    }

    /// The cover's mean colour as Apple Music washes its player with it: near
    /// black counts for nothing (it would dull the rest), vivid cells count
    /// for more, and a light cover is held down. Nil when the data is no image.
    @concurrent static func tone(_ data: Data) async -> Tone? {
        let cells = cells(data)
        guard !cells.isEmpty else { return nil }
        let lit = cells.filter { max($0.r, $0.g, $0.b) > 0.15 }
        var r = 0.0, g = 0.0, b = 0.0, total = 0.0
        for c in lit.isEmpty ? cells : lit {
            let weight = 0.2 + saturation(c)
            r += c.r * weight
            g += c.g * weight
            b += c.b * weight
            total += weight
        }
        r /= total
        g /= total
        b /= total
        let top = max(r, g, b)
        let scale = min(1, toneCeiling / max(top, toneCeiling))
        let richer = { (c: Double) in max(0, top - (top - c) * toneSaturation) * scale }
        return Tone(red: richer(r), green: richer(g), blue: richer(b))
    }

    private nonisolated static func saturation(_ c: Cell) -> Double {
        let mx = max(c.r, c.g, c.b)
        return mx == 0 ? 0 : (mx - min(c.r, c.g, c.b)) / mx
    }

    private nonisolated static func score(_ c: Cell) -> Double { saturation(c) * (0.3 + max(c.r, c.g, c.b)) }

    /// The artwork shrunk to at most 24 cells a side; empty when the data is no image.
    private nonisolated static func cells(_ data: Data) -> [Cell] {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceThumbnailMaxPixelSize: 24,
                  kCGImageSourceCreateThumbnailWithTransform: true,
              ] as CFDictionary) else { return [] }
        let w = image.width, h = image.height
        guard w > 0, h > 0 else { return [] }
        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return [] }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return (0..<(w * h)).map { i in (Double(px[i * 4]) / 255, Double(px[i * 4 + 1]) / 255, Double(px[i * 4 + 2]) / 255) }
    }
}
