import Foundation
import ImageIO
import Observation
import SwiftUI
import VaultCore

/// An open comic or manga volume (web ComicReader.tsx): the paging, the page
/// images (the screen's, plus three ahead), and the choices remembered per
/// series. Opening a volume is not reading it: positions are reported once
/// the reader left the opening page, then on every page.
@MainActor @Observable
public final class ComicReaderModel {
    /// A page image as loaded.
    public enum PageImage {
        case loaded(Image, CGSize)
        case failed
    }

    public let fileId: Int64
    /// The series the remembered choices belong to.
    public let seriesId: Int64
    public let nextId: Int64
    /// «Фикстурная манга · Том 1».
    public let title: String
    public private(set) var paging: ComicPaging
    /// Page sizes from the server (placeholders keep their shape until loaded).
    public let sizes: [ComicPageSize]
    public private(set) var images: [Int: PageImage] = [:]
    /// «Разворот» chosen.
    public private(set) var spreadPreferred: Bool
    /// A wide screen (iPad, Mac): a spread is possible.
    public var wide = false {
        didSet { if wide != oldValue { applySpread() } }
    }

    /// The reader's area in pixels (the view sets it): a page is decoded at
    /// the size it is drawn there (`pixelLimit`). Nil: at its own size.
    @ObservationIgnored var stagePixels: ArtworkPipeline.PixelSize? {
        didSet { if stagePixels != oldValue { sharpenWhenSettled() } }
    }
    /// A window being dragged changes the area many times a second: the
    /// pages are decoded again once it has kept one size this long.
    @ObservationIgnored var sharpenDelay: Duration = .milliseconds(200)
    @ObservationIgnored private var sharpenTask: Task<Void, Never>?
    /// The screen's scale (the view sets it): the ribbon's column in pixels.
    @ObservationIgnored var displayScale: CGFloat = 3
    /// The zoom of the screen's pages («Постранично»; the stage sets it when
    /// a pinch or a double tap ends): they are decoded again, sharper.
    @ObservationIgnored var zoom: CGFloat = 1 {
        didSet { if zoom != oldValue { sharpen() } }
    }
    /// How a loaded page was decoded.
    private struct Decode {
        /// The file's size in pixels.
        var width: Int, height: Int
        /// The decoded bitmap's bytes, and the page's own file kept for a sharper decode.
        var cost: Int
        /// The longer side it was decoded for (`pixelLimit`; the file's own
        /// when `full`). The bitmap's own may come out a pixel short of it.
        var asked: Int
        /// At the file's own size: nothing sharper exists.
        var full: Bool
    }
    @ObservationIgnored private var decodes: [Int: Decode] = [:]
    /// The file's bytes of each page that may be decoded again sharper (not
    /// the ones at their own size): a sharper decode does not download the
    /// page a second time. Counted in the page's cost, dropped with it.
    @ObservationIgnored private var bytes: [Int: Data] = [:]
    /// The most the decoded pages off screen may take, in bytes: past it the
    /// ones farthest from the screen go first (the screen's own always stay).
    @ObservationIgnored var costLimit = ComicReaderModel.costLimit(physicalMemory: ProcessInfo.processInfo.physicalMemory)

    /// A sixteenth of the device's memory, 256 MB at most: 192 MB on a 3 GB
    /// phone, well under what the system lets one app hold.
    nonisolated static func costLimit(physicalMemory: UInt64) -> Int {
        Int(min(physicalMemory / 16, 256 * 1024 * 1024))
    }
    /// The bytes of the decoded pages held now.
    var decodedCost: Int { decodes.values.reduce(0) { $0 + $1.cost } }

    /// A position the reader moved to (the reader model saves it).
    @ObservationIgnored var onMove: (ReadingPosition) -> Void = { _ in }
    /// A page turn by the reader (the panels hide).
    @ObservationIgnored var onTurn: () -> Void = {}
    /// A page request failed: the app reacts (401, the remote-passwordless
    /// 403, offline).
    @ObservationIgnored var onError: (Error) -> Void = { _ in }
    /// A page that failed for a passing reason (offline, a 5xx, a timeout) is
    /// asked for again after this long, up to `maxAttempts` times in all.
    @ObservationIgnored var retryDelay: Duration = .seconds(2)
    static let maxAttempts = 3
    /// Failed attempts per page (cleared when the page loads or leaves the window).
    @ObservationIgnored private(set) var attempts: [Int: Int] = [:]

    @ObservationIgnored private let source: BookSource
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let opened: Int
    @ObservationIgnored private var moved = false
    @ObservationIgnored private var loading: [Int: Task<Void, Never>] = [:]
    @ObservationIgnored private var preloadTask: Task<Void, Never>?
    /// The preload waits for the screen to settle (slider scrubbing).
    @ObservationIgnored var preloadDelay: Duration = .milliseconds(200)

    public init(book: BookDetail, pages: ComicPages, source: BookSource, defaults: UserDefaults) {
        fileId = book.readFileId
        seriesId = book.seriesId > 0 ? book.seriesId : book.card.id
        nextId = book.nextId
        let volume = book.card.subtitle.isEmpty ? book.card.title : book.card.subtitle
        title = [book.series?.name ?? "", volume].filter { !$0.isEmpty }.joined(separator: " · ")
        sizes = pages.sizes
        self.source = source
        self.defaults = defaults
        let direction = ComicPaging.initialDirection(seriesId: seriesId, volumeDirection: book.direction.isEmpty ? pages.direction : book.direction,
                                                     defaults: defaults)
        let mode = ComicPaging.initialMode(seriesId: seriesId, defaults: defaults)
        spreadPreferred = ComicPaging.spreadPreferred(defaults: defaults)
        var p = ComicPaging(count: pages.count, direction: direction, mode: mode)
        p.page = p.startPage(progress: book.progress)
        paging = p
        opened = p.page
    }

    /// «Следующий том ›» is offered: the last page is on screen (or the ribbon's end).
    public var showsNext: Bool { nextId > 0 && paging.atEnd }

    public var position: ReadingPosition { ReadingPosition(locator: paging.locator, fraction: paging.fraction) }

    // MARK: turning

    /// Shows the screen starting at `page`.
    public func go(to page: Int) {
        let p = paging.snapped(page)
        guard p != paging.page else { return }
        // the new page is drawn fit (the stage resets its zoom when it sees the turn, after this load began)
        zoom = 1
        paging.page = p
        pageChanged()
    }

    public func tap(_ zone: ReaderTapZone) {
        guard let p = paging.pageFor(tap: zone) else { return }
        turned(to: p)
    }

    /// ← (-1) / → (+1).
    public func arrow(_ direction: Int) {
        guard let p = paging.pageFor(arrow: direction) else { return }
        turned(to: p)
    }

    public func swipe(_ dx: Double) {
        guard let p = paging.pageFor(swipe: dx) else { return }
        turned(to: p)
    }

    /// Space / PageDown (+1), PageUp (-1).
    public func turn(by delta: Int) {
        guard let p = paging.step(delta) else { return }
        turned(to: p)
    }

    /// The page slider (1…count, right to left for manga).
    public func slide(to value: Int) {
        go(to: paging.page(sliderValue: value))
    }

    /// The ribbon scrolled: the page at the top of the screen.
    public func ribbonShown(page: Int) {
        guard paging.mode == .ribbon, page != paging.page, page >= 0, page < paging.count else { return }
        paging.page = page
        pageChanged()
    }

    private func turned(to page: Int) {
        go(to: page)
        onTurn()
    }

    private func pageChanged() {
        preloadHeld = false
        if paging.page != opened { moved = true }
        if moved { onMove(position) }
        need(paging.shown)
        schedulePreload()
    }

    // MARK: choices

    public func setDirection(_ direction: ComicDirection) {
        paging.direction = direction
        ComicPaging.remember(direction, seriesId: seriesId, defaults: defaults)
    }

    public func setMode(_ mode: ComicMode) {
        paging.mode = mode
        ComicPaging.remember(mode, seriesId: seriesId, defaults: defaults)
        applySpread()
        // the ribbon draws a page at its column's width, the stage fits it to the screen
        sharpen()
    }

    public func setSpread(_ two: Bool) {
        spreadPreferred = two
        ComicPaging.rememberSpread(two, defaults: defaults)
        applySpread()
    }

    private func applySpread() {
        paging.spread = spreadPreferred && wide && paging.mode == .paged
        paging.page = paging.snapped(paging.page)
        need(paging.shown)
    }

    // MARK: images

    /// Loads the screen's pages and, once it settles, the three after it.
    public func start() {
        need(paging.shown)
        schedulePreload()
    }

    /// Loads these pages (once each) and drops images far from the screen.
    public func need(_ pages: [Int]) {
        for i in pages where i >= 0 && i < paging.count && images[i] == nil && loading[i] == nil {
            load(i, after: .zero)
        }
        evict()
    }

    /// The reader closed: page requests, retries and the preload stop, and
    /// none start again.
    public func close() {
        closed = true
        sharpenTask?.cancel()
        sharpenTask = nil
        preloadTask?.cancel()
        preloadTask = nil
        for task in loading.values { task.cancel() }
        loading = [:]
    }

    @ObservationIgnored private var closed = false
    /// After a memory warning nothing is preloaded until the reader turns the page.
    @ObservationIgnored private var preloadHeld = false

    /// The system is short of memory: every page that is not on screen goes
    /// (the decoded ones, the requests under way, the preload), and nothing
    /// is preloaded again until the page turns.
    public func memoryWarning() {
        preloadHeld = true
        preloadTask?.cancel()
        preloadTask = nil
        let shown = Set(paging.shown)
        for key in images.keys where !shown.contains(key) {
            images[key] = nil
            decodes[key] = nil
            bytes[key] = nil
        }
        for (key, task) in loading where !shown.contains(key) {
            task.cancel()
            loading[key] = nil
        }
    }

    /// The ribbon's column in pixels on this screen (2700 at 3x, 900 on a 1x Mac display).
    var ribbonWidth: Int { Int((Tokens.Control.pageWidth * displayScale).rounded(.up)) }

    /// How page `i` is drawn now: the screen's pages at the zoom, the others fit.
    private func draw(_ i: Int) -> PageDraw {
        paging.mode == .ribbon ? .ribbon(width: ribbonWidth)
            : .paged(zoom: paging.shown.contains(i) ? Double(zoom) : 1, spread: paging.spread)
    }

    /// `sharpen()` once the reader's area has kept its size for `sharpenDelay`.
    private func sharpenWhenSettled() {
        sharpenTask?.cancel()
        guard !closed, !decodes.isEmpty else { return }
        let delay = sharpenDelay
        sharpenTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard let self, !Task.isCancelled else { return }
            self.sharpen()
        }
    }

    /// Decodes again the loaded pages that are drawn larger than they were
    /// decoded for (the window grew, the page was zoomed, the ribbon was
    /// chosen). The bitmap on screen stays until the sharper one is ready.
    private func sharpen() {
        for i in decodes.keys.sorted() { sharpen(i) }
    }

    private func sharpen(_ i: Int) {
        guard !closed, let d = decodes[i], loading[i] == nil else { return }
        let wanted = Self.pixelLimit(width: d.width, height: d.height, stage: stagePixels, draw: draw(i))
        if Self.needsSharper(asked: d.asked, full: d.full, wanted: wanted) { load(i, after: .zero) }
    }

    /// Whether a page decoded for `asked` pixels is decoded again for
    /// `wanted` (nil: its own size). Against what was asked for, not the
    /// bitmap's size: a thumbnail a pixel short of its limit would otherwise
    /// be decoded again for the same limit without end.
    nonisolated static func needsSharper(asked: Int, full: Bool, wanted: Int?) -> Bool {
        guard !full else { return false }
        return wanted.map { $0 > asked } ?? true
    }

    private func load(_ i: Int, after delay: Duration) {
        guard !closed else { return }
        let source = self.source, fileId = self.fileId, stage = stagePixels, draw = draw(i), held = bytes[i]
        loading[i] = Task { [weak self] in
            if delay > .zero { try? await Task.sleep(for: delay) }
            guard !Task.isCancelled, let closed = self?.closed, !closed else { return }
            let result: Result<ArtworkPipeline.Decoded?, Error>
            var data = held
            do {
                // a sharper decode of a page that is held: its bytes are at hand
                let page = if let held { held } else { try await source.comicPage(fileId: fileId, n: i) }
                data = page
                result = .success(await Self.decode(page, stage: stage, draw: draw))
            } catch {
                result = .failure(error)
            }
            guard let self, !Task.isCancelled else { return }
            self.loading[i] = nil
            self.loaded(i, result, data: data, stage: stage, draw: draw)
        }
    }

    private func loaded(_ i: Int, _ result: Result<ArtworkPipeline.Decoded?, Error>, data: Data?, stage: ArtworkPipeline.PixelSize?,
                        draw: PageDraw) {
        // a sharper decode that did not come: the page on screen stays as it is
        let shown = decodes[i] != nil
        switch result {
        case .success(let decoded):
            if let decoded {
                let cg = decoded.image
                attempts[i] = nil
                let long = max(cg.width, cg.height)
                let asked = Self.pixelLimit(width: decoded.sourceWidth, height: decoded.sourceHeight, stage: stage, draw: draw) ?? long
                // at its own size nothing sharper will be asked for: the file's bytes go
                bytes[i] = decoded.full ? nil : data
                decodes[i] = Decode(width: decoded.sourceWidth, height: decoded.sourceHeight,
                                    cost: decoded.cost + (bytes[i]?.count ?? 0), asked: max(asked, long), full: decoded.full)
                images[i] = .loaded(Image(decorative: cg, scale: 1), CGSize(width: cg.width, height: cg.height))
                // the window grew or the page was zoomed while this one was decoded
                sharpen(i)
                evict()
            } else if !shown {
                // not an image: asking again cannot help
                images[i] = .failed
            }
        case .failure(let error):
            if error is CancellationError { return }
            onError(error)
            guard !shown else { return }
            images[i] = .failed
            let n = (attempts[i] ?? 0) + 1
            attempts[i] = n
            if Self.transient(error) && n < Self.maxAttempts {
                load(i, after: retryDelay)
            }
        }
    }

    /// Errors that may pass by themselves (the network, the server busy).
    static func transient(_ error: Error) -> Bool {
        switch error as? APIError {
        case .offline?, .tooMany?: return true
        case .server(let status, _)?: return status == 0 || status >= 500
        case nil: return error is URLError
        default: return false
        }
    }

    /// A failed page again (a tap on «Не удалось открыть страницу N»).
    public func retry(_ page: Int) {
        guard case .failed? = images[page] else { return }
        loading[page]?.cancel()
        loading[page] = nil
        attempts[page] = nil
        images[page] = nil
        decodes[page] = nil
        bytes[page] = nil
        need([page])
    }

    private func schedulePreload() {
        preloadTask?.cancel()
        guard !closed else { return }
        let delay = preloadDelay
        preloadTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard let self, !Task.isCancelled, !self.preloadHeld else { return }
            self.need(self.preloadable())
        }
    }

    /// The pages ahead worth loading now: the nearest first, each only if it
    /// would stay once decoded. One that `evict` would drop at once (the
    /// pages nearer the screen already fill the limit) is not downloaded and
    /// decoded on every page turn.
    private func preloadable() -> [Int] {
        let shown = Set(paging.shown), mid = (paging.page + paging.lastShown) / 2
        // what a page not decoded yet will take: the pages held, on average (nothing held: unknown, it is tried)
        let typical = decodes.isEmpty ? 0 : decodedCost / decodes.count
        var planned: [Int: Int] = [:]
        var pages: [Int] = []
        for i in paging.preloadPages.sorted(by: { abs($0 - mid) < abs($1 - mid) }) where i >= 0 && i < paging.count {
            if decodes[i] != nil || loading[i] != nil {
                pages.append(i)
                continue
            }
            // the same order as `evict`: nearer stays; of two as far, the one ahead
            func outranks(_ k: Int) -> Bool { shown.contains(k) || (abs(k - mid), -k) < (abs(i - mid), -i) }
            var cost = typical
            for (k, d) in decodes where outranks(k) { cost += d.cost }
            for (k, c) in planned where outranks(k) { cost += c }
            guard cost <= costLimit else { continue }
            planned[i] = typical
            pages.append(i)
        }
        return pages
    }

    /// Keeps the images around the screen (a few behind, the preload
    /// ahead), and of those no more decoded bytes than `costLimit`: the
    /// farthest from the screen go first, the screen's own never.
    private func evict() {
        let low = paging.page - 4, high = paging.lastShown + ComicPaging.preload + 4
        for key in images.keys where key < low || key > high {
            images[key] = nil
            decodes[key] = nil
            bytes[key] = nil
        }
        var cost = decodedCost
        if cost > costLimit {
            let shown = Set(paging.shown), mid = (paging.page + paging.lastShown) / 2
            // farthest first; of two as far, the one behind
            let spare = decodes.keys.filter { !shown.contains($0) }.sorted { (abs($0 - mid), $1) > (abs($1 - mid), $0) }
            for key in spare where cost > costLimit {
                cost -= decodes[key]?.cost ?? 0
                images[key] = nil
                decodes[key] = nil
                bytes[key] = nil
            }
        }
        for (key, task) in loading where key < low || key > high {
            task.cancel()
            loading[key] = nil
        }
        for key in attempts.keys where key < low || key > high {
            attempts[key] = nil
        }
    }

    /// The page's shape: the loaded image's, else the server's size, else 2:3.
    public func ratio(_ page: Int) -> CGFloat {
        if case .loaded(_, let size)? = images[page], size.height > 0 { return size.width / size.height }
        if page < sizes.count, let r = sizes[page].ratio { return r }
        return sizes.first?.ratio ?? 2.0 / 3.0
    }

    /// How a page is drawn in the reader's area.
    nonisolated enum PageDraw: Equatable, Sendable {
        /// «Постранично»: fit to the area (half of its width in a spread), then zoomed.
        case paged(zoom: Double, spread: Bool = false)
        /// «Лента»: as wide as the column, of this many pixels at most.
        case ribbon(width: Int)
    }

    /// Decoded sizes go up in steps of this many pixels, so a window
    /// dragged a little wider does not decode the page again.
    nonisolated static let sizeStep = 256

    /// Whether the reader's area turns with the device (iPhone, iPad): a
    /// Mac window does not.
    nonisolated static var stageTurns: Bool {
        #if os(macOS)
        false
        #else
        true
        #endif
    }

    /// The longest side, in pixels, a `width` × `height` page is decoded at
    /// for a reader area of `stage` pixels; nil: its own size. What it is
    /// drawn at: fit to the area and zoomed («Постранично»), or as wide as
    /// the ribbon's column («Лента»), rounded up to `sizeStep`. Where the
    /// area `turns` with the device the fit is for either orientation of it
    /// (a turned phone decodes nothing again); in a Mac window it is the
    /// fit itself, to half of the width for a page of a spread.
    nonisolated static func pixelLimit(width: Int, height: Int, stage: ArtworkPipeline.PixelSize?, draw: PageDraw,
                                       turns: Bool = stageTurns) -> Int? {
        guard let stage, !stage.isEmpty, width > 0, height > 0 else { return nil }
        let long = max(width, height), area = max(stage.width, stage.height)
        let scale: Double = switch draw {
        case .paged(let zoom, let spread):
            (turns ? Double(area) / Double(long)
                : min(Double(stage.width) / (spread ? 2 : 1) / Double(width), Double(stage.height) / Double(height)))
                * min(max(zoom, 1), Double(ComicStage.maxZoom))
        case .ribbon(let column): Double(min(column, area)) / Double(width)
        }
        guard scale < 1 else { return nil }
        let limit = (Int((Double(long) * scale).rounded(.up)) + sizeStep - 1) / sizeStep * sizeStep
        return limit < long ? limit : nil
    }

    /// The page decoded here, off the main actor (left to the first draw, a
    /// scan's decode landed on the page turn's frame), at the size the
    /// reader draws it (`pixelLimit`). Nil: not an image.
    @concurrent
    nonisolated static func decode(_ data: Data, stage: ArtworkPipeline.PixelSize?, draw: PageDraw) async -> ArtworkPipeline.Decoded? {
        guard let src = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
        let w = props?[kCGImagePropertyPixelWidth] as? Int ?? 0, h = props?[kCGImagePropertyPixelHeight] as? Int ?? 0
        if let limit = pixelLimit(width: w, height: h, stage: stage, draw: draw) {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: limit,
            ]
            guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary) else { return nil }
            return ArtworkPipeline.Decoded(image: cg, full: false, sourceWidth: w, sourceHeight: h)
        }
        guard let cg = CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else { return nil }
        return ArtworkPipeline.Decoded(image: cg, full: true, sourceWidth: w, sourceHeight: h)
    }
}
