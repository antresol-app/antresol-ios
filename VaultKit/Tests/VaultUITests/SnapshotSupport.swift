import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
import Testing
import UniformTypeIdentifiers
@testable import VaultUI

/// Component snapshots. Every call renders the view with `ImageRenderer`
/// (dark, Russian locale) and runs the machine checks, so each snapshot test
/// asserts something in a plain `swift test`. With `SNAPSHOTS=1` it also
/// writes `<repo>/docs/screenshots/app-c-<name>.png`.
@MainActor
enum SnapshotSupport {
    /// Rendered RGBA pixels plus the checks' verdicts.
    struct Report {
        var width: Int
        var height: Int
        var placeholderFraction: Double
        var topHasContent: Bool
    }

    /// The view as the snapshots draw it: dark, Russian, flat glass.
    static func render(_ view: some View, width: CGFloat, scale: CGFloat = 2,
                       sourceLocation: SourceLocation = #_sourceLocation) throws -> CGImage {
        let content = view
            .frame(width: width)
            .background(Tokens.Colors.bg)
            .environment(\.colorScheme, .dark)
            .environment(\.flatGlass, true)
            .environment(\.locale, Locale(identifier: "ru"))
        let renderer = ImageRenderer(content: content)
        renderer.scale = scale
        renderer.proposedSize = ProposedViewSize(width: width, height: nil)
        return try #require(renderer.cgImage, "ImageRenderer produced no image", sourceLocation: sourceLocation)
    }

    @discardableResult
    static func snapshot(_ name: String, _ view: some View, width: CGFloat, scale: CGFloat = 2,
                         sourceLocation: SourceLocation = #_sourceLocation) throws -> Report {
        let image = try render(view, width: width, scale: scale, sourceLocation: sourceLocation)
        let report = analyse(image)
        #expect(report.width == Int((width * scale).rounded()), "width \(report.width) != \(width) × \(scale)", sourceLocation: sourceLocation)
        #expect(report.placeholderFraction < 0.01, "\(Int(report.placeholderFraction * 100)) % placeholder yellow", sourceLocation: sourceLocation)
        #expect(report.topHasContent, "the top 20 % is only background", sourceLocation: sourceLocation)
        if ProcessInfo.processInfo.environment["SNAPSHOTS"] == "1" {
            try write(image, to: repoRoot().appending(path: "docs/screenshots/app-c-\(name).png"))
        }
        return report
    }

    /// Same checks as scripts/check-png.swift: #FFCC00 ± 8 per channel
    /// is the placeholder; "background" is the snapshot background #000000
    /// (a pixel counts as content when a channel differs by more than 16).
    static func analyse(_ image: CGImage) -> Report {
        let w = image.width, h = image.height
        let pixels = rgba(image)
        var yellow = 0
        var topContent = false
        let topRows = max(1, h / 5)
        for y in 0..<h {
            for x in 0..<w {
                let i = (y * w + x) * 4
                let r = Int(pixels[i]), g = Int(pixels[i + 1]), b = Int(pixels[i + 2])
                if abs(r - 0xFF) <= 8 && abs(g - 0xCC) <= 8 && b <= 8 { yellow += 1 }
                // CGContext rows start at the top of the image buffer
                if y < topRows && (r > 16 || g > 16 || b > 16) { topContent = true }
            }
        }
        return Report(width: w, height: h, placeholderFraction: Double(yellow) / Double(max(1, w * h)), topHasContent: topContent)
    }

    /// The image as sRGB RGBA bytes, row by row from the top.
    static func rgba(_ image: CGImage) -> [UInt8] {
        let w = image.width, h = image.height
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        pixels.withUnsafeMutableBytes { buf in
            let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        return pixels
    }

    static func write(_ image: CGImage, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { throw CocoaError(.fileWriteUnknown) }
    }

    /// The antresol-ios root: the first parent of this file that holds project.yml.
    static func repoRoot(file: String = #filePath) -> URL {
        var dir = URL(fileURLWithPath: file).deletingLastPathComponent()
        while dir.path(percentEncoded: false) != "/" {
            if FileManager.default.fileExists(atPath: dir.appending(path: "project.yml").path(percentEncoded: false)) { return dir }
            dir = dir.deletingLastPathComponent()
        }
        return dir
    }

    /// The public core checkout (web/ fixtures): $ANTRESOL (a relative one is the Makefile's, from the root of this
    /// repo, while the tests run in VaultKit), else the sibling ../antresol.
    static func coreRoot(file: String = #filePath) -> URL {
        if let env = ProcessInfo.processInfo.environment["ANTRESOL"], !env.isEmpty { return URL(fileURLWithPath: env, relativeTo: repoRoot(file: file)) }
        return repoRoot(file: file).deletingLastPathComponent().appending(path: "antresol")
    }
}
