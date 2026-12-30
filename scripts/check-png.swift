// Machine checks for every app screenshot, the same as SnapshotSupport in
// VaultUITests:
//   - the width matches (`--width N`, in pixels; skipped when not given),
//   - under 1 % of pixels are the placeholder yellow (#FFCC00 ± 8 per channel),
//   - the top 20 % has a pixel that is not the black background.
//
//   swift scripts/check-png.swift <png> [--width N]
import CoreGraphics
import Foundation
import ImageIO

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("check-png: \(message)\n".utf8))
    exit(1)
}

var args = Array(CommandLine.arguments.dropFirst())
var expectedWidth: Int?
if let i = args.firstIndex(of: "--width"), i + 1 < args.count {
    expectedWidth = Int(args[i + 1])
    args.removeSubrange(i...(i + 1))
}
guard let path = args.first else { fail("usage: check-png.swift <png> [--width N]") }

guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
      let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
else { fail("\(path): not a readable image") }

let w = image.width, h = image.height
if let expectedWidth, w != expectedWidth { fail("\(path): width \(w), want \(expectedWidth)") }
guard w > 0, h > 0 else { fail("\(path): empty image") }

var pixels = [UInt8](repeating: 0, count: w * h * 4)
pixels.withUnsafeMutableBytes { buf in
    let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
}

var yellow = 0
var topContent = false
let topRows = max(1, h / 5)
for y in 0..<h {
    for x in 0..<w {
        let i = (y * w + x) * 4
        let r = Int(pixels[i]), g = Int(pixels[i + 1]), b = Int(pixels[i + 2])
        if abs(r - 0xFF) <= 8 && abs(g - 0xCC) <= 8 && b <= 8 { yellow += 1 }
        if y < topRows && (r > 16 || g > 16 || b > 16) { topContent = true }
    }
}
let fraction = Double(yellow) / Double(w * h)
if fraction >= 0.01 { fail("\(path): \(Int(fraction * 100)) % placeholder yellow") }
if !topContent { fail("\(path): the top 20 % is only background") }
print("check-png: \(path) ok (\(w)×\(h))")
