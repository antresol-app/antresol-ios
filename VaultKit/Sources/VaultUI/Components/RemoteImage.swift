import ImageIO
import SwiftUI
import VaultCore

extension EnvironmentValues {
    /// The signed-in client, for views that load server resources.
    @Entry public var apiClient: APIClient? = nil
}

/// An image from the API (`poster`, `backdrop`, …), resolved with the web's
/// rules and loaded through `APIClient.data(from:)`: Bearer only for the
/// server, the credential-less session for TMDB and other hosts. The server's
/// own image is asked for at the width the view covers (`?w=`), except art
/// that may be transparent (`transparent`: a title's logo, a channel's): the
/// server's smaller copy is always a JPEG, which has no transparency, so
/// that art is asked for whole, as the web does. Responses land in the
/// server session's URLCache (100 MB on disk), so there is no second disk
/// cache here.
///
/// The view measures itself and decodes the image off the main actor with
/// ImageIO, downsampled to the pixels it covers (`displayScale × frame`), into
/// a memory cache bounded by decoded bytes (`ArtworkPipeline`).
public struct RemoteImage<Placeholder: View>: View {
    var ref: String?
    /// A saved file instead of a server ref (a downloaded cover).
    var file: URL?
    var contentMode: ContentMode
    /// Art that may be transparent (a logo): never the server's `?w=` copy.
    var transparent = false
    var placeholder: Placeholder
    @Environment(\.apiClient) private var api
    @Environment(\.displayScale) private var scale
    @State private var size: CGSize = .zero
    @State private var loaded: (source: ArtworkPipeline.Source, image: Image)?

    public init(ref: String?, contentMode: ContentMode = .fill, transparent: Bool = false,
                @ViewBuilder placeholder: () -> Placeholder) {
        self.ref = ref
        self.contentMode = contentMode
        self.transparent = transparent
        self.placeholder = placeholder()
    }

    init(file: URL?, contentMode: ContentMode = .fill, @ViewBuilder placeholder: () -> Placeholder) {
        self.file = file
        self.contentMode = contentMode
        self.placeholder = placeholder()
    }

    private var source: ArtworkPipeline.Source? {
        if let file { return .file(file) }
        guard let api, let ref, !ref.isEmpty else { return nil }
        return .remote(api, ref)
    }

    private var request: ArtworkPipeline.Request? {
        source.map { ArtworkPipeline.Request(source: $0, frame: ArtworkPipeline.bucket(size, scale: scale), fill: contentMode == .fill,
                                                 whole: transparent) }
    }

    public var body: some View {
        ZStack {
            // a view the system re-creates (the tab bar's mini player when it
            // collapses or expands) starts with no state: a cached decode of
            // this ref shows in the first frame instead of the placeholder
            if let image = (loaded?.source == source ? loaded?.image : nil) ?? request.flatMap({ ArtworkPipeline.shared.cached($0, anySize: true) }) {
                image.resizable().aspectRatio(contentMode: contentMode)
            } else {
                placeholder
            }
        }
        .onGeometryChange(for: CGSize.self, of: \.size) { size = $0 }
        .task(id: request) {
            guard let request, !request.frame.isEmpty, let image = await ArtworkPipeline.shared.image(request) else { return }
            loaded = (request.source, image)
        }
    }
}

/// Downloads, downsamples and caches artwork.
/// - Decode: an ImageIO thumbnail off the main actor, just large enough to
///   cover the view's frame in pixels (fill) or to fit it (fit).
/// - Memory: one `NSCache` bounded by decoded bytes, keyed by source and
///   content mode; it keeps the largest decode, so a smaller view reuses it.
/// - Concurrent requests for the same source and frame share one load; when
///   every view waiting for it goes away (a cell scrolled off), the load is
///   cancelled, URLSession request and decode included.
final class ArtworkPipeline {
    static let shared = ArtworkPipeline()

    /// Where the bytes come from: the server (through the client's sessions) or a saved file.
    nonisolated enum Source: Hashable, Sendable {
        case remote(APIClient, String)
        case file(URL)

        static func == (a: Source, b: Source) -> Bool {
            switch (a, b) {
            case let (.remote(x, r), .remote(y, s)): x === y && r == s
            case let (.file(u), .file(v)): u == v
            default: false
            }
        }
        func hash(into h: inout Hasher) {
            switch self {
            case let .remote(api, ref): h.combine(ObjectIdentifier(api)); h.combine(ref)
            case let .file(url): h.combine(url)
            }
        }
        var key: String {
            switch self {
            case let .remote(api, ref): "\(api.cacheID)|\(ref)"
            case let .file(url): "file|\(url.path)"
            }
        }
    }

    /// The frame's size in pixels, each side rounded up to `step`.
    nonisolated struct PixelSize: Hashable, Sendable {
        var width: Int
        var height: Int
        var isEmpty: Bool { width <= 0 || height <= 0 }
    }

    nonisolated struct Request: Hashable, Sendable {
        let source: Source
        let frame: PixelSize
        let fill: Bool
        /// Never the server's smaller copy (a JPEG): art that may be transparent.
        var whole = false
        var key: NSString { "\(fill ? "fill" : "fit")|\(source.key)" as NSString }
    }

    private final class Entry {
        let image: Image
        let width: Int, height: Int
        /// The source's own size: nothing larger exists.
        let full: Bool
        /// The frame it was loaded for.
        let frame: PixelSize
        init(_ image: Image, _ decoded: Decoded, frame: PixelSize) {
            self.image = image
            width = decoded.image.width
            height = decoded.image.height
            full = decoded.full
            self.frame = frame
        }
        /// Big enough for this frame (fill: covers it; fit: reaches one
        /// side), or loaded for a frame at least this large.
        func serves(_ r: Request) -> Bool {
            if full || (r.frame.width <= frame.width && r.frame.height <= frame.height) { return true }
            return r.fill ? width >= r.frame.width && height >= r.frame.height
                          : width >= r.frame.width || height >= r.frame.height
        }
    }

    /// A load shared by every view waiting for the same request.
    private final class Flight {
        let task: Task<Decoded?, Never>
        var waiters = 0
        init(_ task: Task<Decoded?, Never>) { self.task = task }
    }

    private let memory: NSCache<NSString, Entry>
    private var inFlight: [Request: Flight] = [:]
    private let load: @Sendable (Request) async -> Decoded?

    init(costLimit: Int = 128 * 1024 * 1024, load: @escaping @Sendable (Request) async -> Decoded? = ArtworkPipeline.fetch) {
        memory = NSCache()
        memory.totalCostLimit = costLimit
        self.load = load
    }

    /// The frame in pixels, each side rounded up to 32 px: a few points of
    /// layout change don't reload, and a decode overshoots by under 32 px.
    nonisolated static let step = 32
    static func bucket(_ size: CGSize, scale: CGFloat) -> PixelSize {
        func side(_ v: CGFloat) -> Int {
            let px = v * max(scale, 1)
            guard px.isFinite, px > 0 else { return 0 }
            return (Int(px.rounded(.up)) + step - 1) / step * step
        }
        return PixelSize(width: side(size.width), height: side(size.height))
    }

    /// A decoded image without I/O: one that serves the request, or any size
    /// when `anySize` (the first frame of a re-created view).
    func cached(_ request: Request, anySize: Bool) -> Image? {
        guard let entry = memory.object(forKey: request.key) else { return nil }
        return anySize || entry.serves(request) ? entry.image : nil
    }

    /// Waiting in flight, by request (tests).
    func waiters(_ request: Request) -> Int { inFlight[request]?.waiters ?? 0 }

    func image(_ request: Request) async -> Image? {
        if let hit = cached(request, anySize: false) { return hit }
        let flight: Flight
        if let running = inFlight[request] {
            flight = running
        } else {
            let load = self.load
            flight = Flight(Task { await load(request) })
            inFlight[request] = flight
        }
        flight.waiters += 1
        let left = CancelFlag()
        let decoded = await withTaskCancellationHandler {
            await flight.task.value
        } onCancel: {
            left.set()
            Task { @MainActor in self.leave(request, flight, cancelled: true) }
        }
        if !left.isSet { leave(request, flight, cancelled: false) }
        guard let decoded else {
            // joined a load the others had just abandoned: start a fresh one
            if flight.task.isCancelled, !Task.isCancelled { return await image(request) }
            return nil
        }
        let image = Image(decorative: decoded.image, scale: 1)
        if memory.object(forKey: request.key)?.serves(request) != true {
            memory.setObject(Entry(image, decoded, frame: request.frame), forKey: request.key, cost: decoded.cost)
        }
        return image
    }

    /// One waiter is done; the last one to give up cancels the load.
    private func leave(_ request: Request, _ flight: Flight, cancelled: Bool) {
        flight.waiters -= 1
        guard flight.waiters <= 0, inFlight[request] === flight else { return }
        inFlight[request] = nil
        if cancelled { flight.task.cancel() }
    }

    nonisolated private final class CancelFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        func set() { lock.withLock { value = true } }
        var isSet: Bool { lock.withLock { value } }
    }

    nonisolated struct Decoded: @unchecked Sendable {
        let image: CGImage
        /// Decoded at the source's own size.
        var full = false
        /// The source's width and height in pixels (as stored, before any EXIF turn).
        var sourceWidth = 0
        var sourceHeight = 0
        /// The source is smaller than the frame needs, by more than the
        /// frame's rounding (`step`).
        var short = false
        var cost: Int { image.bytesPerRow * image.height }
    }

    /// The width asked of the server for a frame: its width when the image
    /// fits inside; its longer side when the image fills it (enough for any
    /// picture no wider than the frame is tall).
    nonisolated static func serverWidth(_ frame: PixelSize, fill: Bool) -> Int {
        fill ? max(frame.width, frame.height) : frame.width
    }

    /// The URLs of a server image for a request: the one asked first (the
    /// server's copy at the frame's width step) and the whole image. Art
    /// that may be transparent has only the whole one: the server writes
    /// every smaller copy as a JPEG, which would put a logo on a black box.
    /// So has an image whose own size is known (`original`) when the step
    /// would give the original back (it is no wider: one URL then, not one
    /// per step). When the copy at the frame's step would be too small for
    /// the frame (a wide picture filling a tall one) the first URL is the
    /// smallest larger step whose copy does fill it; the whole image only
    /// when no step short of the original does.
    nonisolated static func urls(_ request: Request, ref: String, server: URL,
                                 original: PixelSize? = nil) -> (first: URL, whole: URL, step: Int?)? {
        guard let whole = imageURL(server: server, ref: ref) else { return nil }
        guard !request.whole else { return (whole, whole, nil) }
        let width = serverWidth(request.frame, fill: request.fill)
        let step = imageWidthStep(width)
        if let original, !original.isEmpty, let step {
            // the server keeps the picture's shape: a copy is as wide as its step
            func short(_ step: Int) -> Bool {
                let height = Int((Double(original.height) * Double(step) / Double(original.width)).rounded())
                return isShort(width: step, height: height, frame: request.frame, fill: request.fill)
            }
            if step >= original.width { return (whole, whole, nil) }
            if short(step) {
                guard let larger = imageWidths.first(where: { $0 > step && $0 < original.width && !short($0) }),
                      let url = imageURL(server: server, ref: ref, width: larger) else { return (whole, whole, nil) }
                return (url, whole, larger)
            }
        }
        return (imageURL(server: server, ref: ref, width: width) ?? whole, whole, step)
    }

    /// The own sizes of the server's images, learnt from its answers (an
    /// answer narrower than the step asked for is the original; so is the
    /// whole image). Bounded: forgotten all at once past `limit` images.
    nonisolated final class OriginalSizes: @unchecked Sendable {
        private let lock = NSLock()
        private var sizes: [String: PixelSize] = [:]
        private let limit: Int
        init(limit: Int = 4096) { self.limit = limit }
        subscript(key: String) -> PixelSize? {
            get { lock.withLock { sizes[key] } }
            set {
                lock.withLock {
                    if sizes.count >= limit, sizes[key] == nil { sizes.removeAll(keepingCapacity: true) }
                    sizes[key] = newValue
                }
            }
        }
    }

    nonisolated static let originals = OriginalSizes()

    /// A `width` × `height` picture is too small for the frame, by more
    /// than the frame's rounding (`step` px a side).
    nonisolated static func isShort(width: Int, height: Int, frame: PixelSize, fill: Bool) -> Bool {
        guard width > 0, height > 0 else { return false }
        let sx = Double(max(1, frame.width - step + 1)) / Double(width), sy = Double(max(1, frame.height - step + 1)) / Double(height)
        return (fill ? max(sx, sy) : min(sx, sy)) > 1
    }

    nonisolated static func fetch(_ request: Request) async -> Decoded? {
        switch request.source {
        case let .remote(api, ref):
            return await remote(request, ref: ref, server: await api.resolver.ready(), originals: originals) { url in
                try? await api.data(from: url).0
            }
        case let .file(url):
            guard let data = await read(url), !Task.isCancelled else { return nil }
            return await decode(data, frame: request.frame, fill: request.fill)
        }
    }

    /// A server image for the request, by the URLs of `urls`; what the
    /// answer shows of the image's own size is kept for the next request.
    nonisolated static func remote(_ request: Request, ref: String, server: URL, originals: OriginalSizes,
                                   data: (URL) async -> Data?) async -> Decoded? {
        let key = request.source.key
        guard let urls = urls(request, ref: ref, server: server, original: originals[key]) else { return nil }
        return await sizedOrWhole(request, url: urls.first, whole: urls.whole, step: urls.step, original: { originals[key] = $0 }, data: data)
    }

    /// Decodes the image at `url`. When that is the server's copy shrunk to
    /// `step` px (not the source itself) it is never `full`, and if it turns
    /// out too small for the frame (a wide picture filling a tall frame) the
    /// `whole` image is loaded instead. `original` is told the image's own
    /// size whenever an answer was the image itself.
    nonisolated static func sizedOrWhole(_ request: Request, url: URL, whole: URL?, step: Int?,
                                         original: (PixelSize) -> Void = { _ in },
                                         data: (URL) async -> Data?) async -> Decoded? {
        guard let bytes = await data(url), !Task.isCancelled,
              var decoded = await decode(bytes, frame: request.frame, fill: request.fill) else { return nil }
        guard let whole, whole != url, let step, decoded.sourceWidth >= step else {
            original(PixelSize(width: decoded.sourceWidth, height: decoded.sourceHeight))
            return decoded
        }
        if decoded.short, let bytes = await data(whole), !Task.isCancelled,
           let larger = await decode(bytes, frame: request.frame, fill: request.fill) {
            original(PixelSize(width: larger.sourceWidth, height: larger.sourceHeight))
            return larger
        }
        decoded.full = false
        return decoded
    }

    @concurrent
    nonisolated static func read(_ url: URL) async -> Data? {
        try? Data(contentsOf: url)
    }

    /// The ImageIO thumbnail just large enough for the frame: fill scales by
    /// max(frame / image) per side so the image covers it, fit by min so it
    /// fits; never larger than the source.
    @concurrent
    nonisolated static func decode(_ data: Data, frame: PixelSize, fill: Bool) async -> Decoded? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        var w = props?[kCGImagePropertyPixelWidth] as? Int ?? 0, h = props?[kCGImagePropertyPixelHeight] as? Int ?? 0
        // EXIF orientations 5-8 turn the picture a quarter: the thumbnail's sides swap
        if (props?[kCGImagePropertyOrientation] as? Int ?? 1) >= 5 { swap(&w, &h) }
        let sourceWidth = props?[kCGImagePropertyPixelWidth] as? Int ?? 0
        let sourceHeight = props?[kCGImagePropertyPixelHeight] as? Int ?? 0
        let long = max(w, h)
        var target = max(frame.width, frame.height)
        var short = false
        if w > 0, h > 0 {
            func scale(_ fw: Int, _ fh: Int) -> Double {
                let sx = Double(fw) / Double(w), sy = Double(fh) / Double(h)
                return fill ? max(sx, sy) : min(sx, sy)
            }
            target = Int((Double(long) * scale(frame.width, frame.height)).rounded(.up))
            target = min(target, long)
            short = isShort(width: w, height: h, frame: frame, fill: fill)
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, target),
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return Decoded(image: image, full: long > 0 && target >= long, sourceWidth: sourceWidth, sourceHeight: sourceHeight, short: short)
    }
}
