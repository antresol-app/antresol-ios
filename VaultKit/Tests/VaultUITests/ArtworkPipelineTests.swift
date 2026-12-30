import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
import VaultCore
@testable import VaultUI

/// Artwork is decoded just large enough for the frame, never at full size,
/// and a load nobody waits for any more is cancelled.
@Suite struct ArtworkPipelineTests {
    private static func png(width: Int, height: Int) -> Data {
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.6, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let data = NSMutableData()
        let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
        CGImageDestinationFinalize(dest)
        return data as Data
    }

    private static func frame(_ w: Int, _ h: Int) -> ArtworkPipeline.PixelSize { .init(width: w, height: h) }

    @Test func fitDecodeFitsTheFrame() async throws {
        let d = try #require(await ArtworkPipeline.decode(Self.png(width: 2000, height: 1000), frame: Self.frame(256, 256), fill: false))
        #expect(d.image.width == 256 && d.image.height == 128)
    }

    /// A 2:1 picture filling a 2:3 poster of 300×450 px: its height covers 450,
    /// so it is 900×450, not the longest-side guess of 1350×675.
    @Test func fillDecodeIsExactlyTheCoveringSize() async throws {
        let d = try #require(await ArtworkPipeline.decode(Self.png(width: 2000, height: 1000), frame: Self.frame(300, 450), fill: true))
        #expect(d.image.width == 900 && d.image.height == 450)
        let wide = try #require(await ArtworkPipeline.decode(Self.png(width: 1000, height: 1500), frame: Self.frame(640, 360), fill: true))
        #expect(wide.image.width == 640 && wide.image.height == 960)
    }

    @Test func smallSourceIsNotUpscaled() async throws {
        let d = try #require(await ArtworkPipeline.decode(Self.png(width: 100, height: 150), frame: Self.frame(1024, 1024), fill: true))
        #expect(d.image.width == 100 && d.image.height == 150 && d.full)
    }

    /// The server's shrunk copy is used when it covers the frame (the frame's
    /// rounding aside) and is not taken for the source; one too small for the
    /// frame is replaced by the whole image; a small original is the source.
    @Test func theServersCopyOrTheWholeImage() async throws {
        let copy = URL(string: "http://s.test/api/images/a?w=320")!, whole = URL(string: "http://s.test/api/images/a")!
        func load(_ frame: ArtworkPipeline.PixelSize, copyBytes: Data) async -> (ArtworkPipeline.Decoded?, [URL]) {
            var asked: [URL] = []
            let request = ArtworkPipeline.Request(source: .file(whole), frame: frame, fill: true)
            let d = await ArtworkPipeline.sizedOrWhole(request, url: copy, whole: whole, step: 320) { url in
                asked.append(url)
                return url == copy ? copyBytes : Self.png(width: 2000, height: 1125)
            }
            return (d, asked)
        }
        #expect(ArtworkPipeline.serverWidth(Self.frame(320, 192), fill: true) == 320)
        #expect(ArtworkPipeline.serverWidth(Self.frame(480, 704), fill: true) == 704)
        #expect(ArtworkPipeline.serverWidth(Self.frame(480, 704), fill: false) == 480)
        // 320×180 in a frame rounded up to 320×192: good as it is
        let (fits, one) = await load(Self.frame(320, 192), copyBytes: Self.png(width: 320, height: 180))
        #expect(one == [copy])
        #expect(try #require(fits).image.width == 320 && fits?.full == false)
        // a wide picture filling a tall frame: the copy is too small
        let (tall, two) = await load(Self.frame(320, 480), copyBytes: Self.png(width: 320, height: 180))
        #expect(two == [copy, whole])
        #expect(try #require(tall).image.height == 480)
        // the server had nothing to shrink (the original is smaller than the step)
        let (small, three) = await load(Self.frame(320, 480), copyBytes: Self.png(width: 100, height: 150))
        #expect(three == [copy])
        #expect(small?.full == true)
    }

    /// Art that may be transparent (a title's logo, a channel's) is asked for
    /// whole, as the web does: the server's `?w=` copy is always a JPEG, and
    /// a logo would come back on a black box. Everything else is sized.
    @Test func transparentArtIsNeverAskedForAtAWidth() throws {
        let server = URL(string: "http://s.test:8420")!
        func urls(_ ref: String, fill: Bool, whole: Bool) throws -> (first: URL, whole: URL, step: Int?) {
            let request = ArtworkPipeline.Request(source: .file(server), frame: Self.frame(320, 96), fill: fill, whole: whole)
            return try #require(ArtworkPipeline.urls(request, ref: ref, server: server))
        }
        for ref in ["0123456789012345678901234567890123456789.png", "/api/images/local/9/logo", "/api/images/a.webp"] {
            let logo = try urls(ref, fill: false, whole: true)
            #expect(logo.first.query() == nil, "\(ref)")
            #expect(logo.first == logo.whole && logo.step == nil)
        }
        // a poster or a backdrop, whatever its file type, at the frame's step
        let poster = try urls("/api/images/local/9/poster", fill: true, whole: false)
        #expect(poster.first.absoluteString == "http://s.test:8420/api/images/local/9/poster?w=320")
        #expect(poster.whole.absoluteString == "http://s.test:8420/api/images/local/9/poster" && poster.step == 320)
        #expect(try urls("0123456789012345678901234567890123456789.png", fill: true, whole: false).first.query() == "w=320")
    }

    /// Once an answer has shown the image's own size, a step that would give
    /// the original back, or a copy too small for the frame, is not asked
    /// for again: one URL (and one cache entry) for a small original, and no
    /// copy downloaded only to be thrown away.
    @Test func aKnownOriginalIsNotAskedForAtAUselessWidth() async throws {
        let server = URL(string: "http://s.test:8420")!
        let whole = URL(string: "http://s.test:8420/api/images/a")!
        func copy(_ step: Int) -> URL { URL(string: "http://s.test:8420/api/images/a?w=\(step)")! }
        func load(_ frame: ArtworkPipeline.PixelSize, original: (Int, Int), _ sizes: ArtworkPipeline.OriginalSizes) async -> [URL] {
            var asked: [URL] = []
            let request = ArtworkPipeline.Request(source: .file(whole), frame: frame, fill: true)
            _ = await ArtworkPipeline.remote(request, ref: "a", server: server, originals: sizes) { url in
                asked.append(url)
                // the server: the copy at ?w=, or the original when it is no wider
                let step = url.query().flatMap { Int($0.dropFirst(2)) } ?? .max
                return step < original.0 ? Self.png(width: step, height: original.1 * step / original.0)
                                         : Self.png(width: original.0, height: original.1)
            }
            return asked
        }
        // a 500 px poster: the first answer (asked at 640) is the original; later frames ask for it by its own URL
        let poster = ArtworkPipeline.OriginalSizes()
        #expect(await load(Self.frame(480, 704), original: (500, 750), poster) == [copy(960)])
        #expect(await load(Self.frame(480, 704), original: (500, 750), poster) == [whole])
        #expect(await load(Self.frame(640, 960), original: (500, 750), poster) == [whole])
        // a frame a smaller copy serves is still sized
        #expect(await load(Self.frame(160, 224), original: (500, 750), poster) == [copy(240)])
        // a wide backdrop filling a tall frame: the copy is too small once, then the step that fills it at once
        let backdrop = ArtworkPipeline.OriginalSizes()
        #expect(await load(Self.frame(320, 480), original: (2000, 1125), backdrop) == [copy(480), whole])
        #expect(await load(Self.frame(320, 480), original: (2000, 1125), backdrop) == [copy(960)])
        // a larger backdrop in the same frame: a larger step fills it (960 × 540), not the 3840-pixel file
        let large = ArtworkPipeline.OriginalSizes()
        #expect(await load(Self.frame(320, 480), original: (3840, 2160), large) == [copy(480), whole])
        #expect(await load(Self.frame(320, 480), original: (3840, 2160), large) == [copy(960)])
        #expect(await load(Self.frame(640, 960), original: (3840, 2160), large) == [copy(1920)])
        // a frame no step short of the original fills: the whole image
        #expect(await load(Self.frame(960, 1440), original: (3840, 2160), large) == [whole])
        // the same backdrop in a wide frame: the copy serves
        #expect(await load(Self.frame(640, 352), original: (2000, 1125), backdrop) == [copy(640)])
        // the memory is bounded
        let few = ArtworkPipeline.OriginalSizes(limit: 2)
        for key in ["a", "b", "c"] { few[key] = Self.frame(1, 1) }
        #expect(few["a"] == nil && few["c"] == Self.frame(1, 1))
    }

    @Test func notAnImageDecodesToNil() async {
        #expect(await ArtworkPipeline.decode(Data("nope".utf8), frame: Self.frame(256, 256), fill: true) == nil)
    }

    @MainActor @Test func pixelBucketsRoundEachSideUp() {
        #expect(ArtworkPipeline.bucket(.zero, scale: 3).isEmpty)
        #expect(ArtworkPipeline.bucket(CGSize(width: 150, height: 225), scale: 3) == Self.frame(480, 704))
        #expect(ArtworkPipeline.bucket(CGSize(width: 150, height: 224), scale: 3) == Self.frame(480, 672))
    }

    /// Two views share one load; when both go away the load itself is
    /// cancelled (a cell scrolled off: the request and decode stop).
    @MainActor @Test func theLastWaiterLeavingCancelsTheLoad() async throws {
        let started = AsyncStream<Void>.makeStream()
        let ended = AsyncStream<Bool>.makeStream()
        let pipeline = ArtworkPipeline { _ in
            started.continuation.yield()
            try? await Task.sleep(for: .seconds(30))
            ended.continuation.yield(Task.isCancelled)
            return nil
        }
        let request = ArtworkPipeline.Request(source: .file(URL(fileURLWithPath: "/nonexistent.png")),
                                              frame: Self.frame(64, 64), fill: true)
        let a = Task { await pipeline.image(request) }
        var starts = started.stream.makeAsyncIterator()
        _ = await starts.next()
        let b = Task { await pipeline.image(request) }
        while pipeline.waiters(request) < 2 { await Task.yield() }
        a.cancel()
        while pipeline.waiters(request) > 1 { await Task.yield() }
        #expect(pipeline.waiters(request) == 1) // b still waits: the load goes on
        b.cancel()
        var ends = ended.stream.makeAsyncIterator()
        #expect(await ends.next() == true)
        #expect(pipeline.waiters(request) == 0)
        _ = await (a.value, b.value)
    }
}
