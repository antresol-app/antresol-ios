import Foundation
import ImageIO
import Synchronization
import Testing
import VaultCore
@testable import VaultUI

private func decode<T: Decodable>(_ type: T.Type, _ name: String) throws -> T {
    try APIClient.decoder.decode(T.self, from: FakeServer.capture(name))
}

/// The books screens' words and the PDF, manga and DJVU branches of the reader.
@MainActor
@Suite(.serialized) struct BooksModelTests {
    // MARK: book page

    @Test func bookPrimaryLabel() throws {
        var book = try decode(BookDetail.self, "book")
        book.progress = nil
        #expect(BookText.primaryLabel(book) == "Читать")
        book.progress = BookProgress(fraction: 0.34, locator: "page:4")
        #expect(BookText.primaryLabel(book) == "Продолжить · 34\u{00A0}%")
        // just opened: at least 1 %
        book.progress = BookProgress(fraction: 0.001, locator: "page:1")
        #expect(BookText.primaryLabel(book) == "Продолжить · 1\u{00A0}%")
        // read: «Читать» again
        book.progress = BookProgress(fraction: 1, locator: "page:3", finished: true)
        #expect(BookText.primaryLabel(book) == "Читать")
        #expect(BookText.markLabel(finished: true) == "Отметить как непрочитанное")
        #expect(BookText.markLabel(finished: false) == "Отметить как прочитанное")
    }

    @Test func bookLines() throws {
        var book = try decode(BookDetail.self, "book")
        book.lang = "ru"
        #expect(BookText.metaLine(book) == "PDF · 1,1 КБ · русский")
        book.series = BookSeries(name: "Классика", index: 2)
        #expect(BookText.seriesLine(book) == "Классика · книга 2")
        book.series = BookSeries(name: "Классика", index: 0)
        #expect(BookText.seriesLine(book) == "Классика")
    }

    // MARK: books home and lists

    @Test func booksHomeLinksAndEmpty() throws {
        #expect(BooksHomeText.links.map(\.title) == ["Все книги", "Аудиокниги", "Манга и комиксы"])
        #expect(BooksHomeText.links.map(\.route) == [.books(kind: "book"), .books(kind: "audiobook"), .books(kind: "comic")])
        #expect(BooksHomeText.seeAll("recent") == .books(kind: "book"))
        #expect(BooksHomeText.seeAll("comics") == .books(kind: "comic"))
        #expect(BooksHomeText.seeAll("reading") == nil)
        #expect(L10n.booksEmpty == "Здесь появятся ваши книги")
        #expect(BooksHomeText.emptyMessage(isKid: true) == "Попросите взрослого добавить книги.")
        let home = try decode(BooksHome.self, "books-home")
        #expect(home.shelves.map(\.title) == ["Читаю сейчас", "Хочу прочитать", "Недавно добавленные", "Аудиокниги", "Манга и комиксы", "Прочитано"])
        // a volume on «Читаю сейчас» opens its series
        let volume = try #require(home.shelves[0].cards.first { $0.kind == "comic_volume" })
        #expect(Route.of(volume) == .comicSeries(try #require(volume.seriesId)))
    }

    @Test func booksListTitlesAndSorts() {
        #expect(BooksListText.title(kind: "book") == "Все книги")
        #expect(BooksListText.title(kind: "audiobook") == "Аудиокниги")
        #expect(BooksListText.title(kind: "comic") == "Манга и комиксы")
        #expect(BookSort.allCases.map(BooksListText.sortLabel) == ["Недавние", "Название", "Автор"])
    }

    // MARK: comic series

    @Test func comicSeriesContinue() {
        func volume(_ id: Int64, _ n: Int, progress: Double) -> VolumeCard {
            VolumeCard(card: Card(id: id, kind: "comic_volume", title: "Манга", subtitle: "Том \(n)", progress: progress), pages: 180)
        }
        let series = BookDetail(card: Card(id: 1, kind: "comic", title: "Манга"), kind: "comic", direction: "rtl")
        var b = series
        b.volumes = [volume(2, 1, progress: 1), volume(3, 2, progress: 1), volume(4, 3, progress: 0.4), volume(5, 4, progress: 0)]
        #expect(ComicSeriesText.primaryLabel(b) == "Продолжить · Том 3")
        #expect(ComicSeriesText.nextVolume(b.volumes)?.volume.id == 4)
        // after the last finished one
        b.volumes = [volume(2, 1, progress: 1), volume(3, 2, progress: 0)]
        #expect(ComicSeriesText.primaryLabel(b) == "Продолжить · Том 2")
        b.volumes = [volume(2, 1, progress: 0), volume(3, 2, progress: 0)]
        #expect(ComicSeriesText.primaryLabel(b) == "Читать")
        b.volumes = []
        #expect(ComicSeriesText.primaryLabel(b) == nil)
        #expect(ComicSeriesText.volumeMeta(volume(2, 1, progress: 1)) == "Прочитано")
        #expect(ComicSeriesText.volumeMeta(volume(2, 1, progress: 0.34)) == "34\u{00A0}%")
        #expect(ComicSeriesText.volumeMeta(volume(2, 1, progress: 0)) == "180 страниц")
        #expect(ComicSeriesText.eyebrow(series) == "Манга")
        var comic = series
        comic.direction = "ltr"
        #expect(ComicSeriesText.eyebrow(comic) == "Комикс")
        #expect(ComicSeriesText.meta(b) == "0 томов")
    }

    // MARK: reader branches

    final class Recorder {
        var positions: [ReadingPosition] = []
        var actions: [AppAction] = []
        var errors: [Error] = []
    }

    private func reader(_ book: BookDetail, source: any BookSource = FakeBookSource(), recorder: Recorder,
                        defaults: UserDefaults = UserDefaults(suiteName: UUID().uuidString)!) -> ReaderModel {
        var services = ReaderServices(loadBook: { book }, record: { pos, _ in recorder.positions.append(pos) }, send: { true },
                                      source: source, defaults: defaults)
        services.perform = { recorder.actions.append($0) }
        services.consume = { recorder.errors.append($0) }
        services.debounce = .milliseconds(20)
        services.chromeDelay = .milliseconds(50)
        return ReaderModel(bookId: book.card.id, services: services)
    }

    private func until(_ condition: () -> Bool) async {
        await eventually { condition() }
    }

    /// «Формат не поддерживается» and «not here» send no one to the web.
    @Test func unsupportedBooksStayInTheApp() async throws {
        let djvu = BookDetail(card: Card(id: 31, kind: "book", title: "Сканы"), kind: "book",
                              files: [BookFile(id: 32, format: "DJVU", size: 1)], readFileId: 32)
        let rec = Recorder()
        let r = reader(djvu, recorder: rec)
        await r.load()
        #expect(r.status == .unsupported(.init(title: "Формат не поддерживается в приложении", text: "DJVU")))
        #expect(rec.actions.isEmpty)
        let none = BookDetail(card: Card(id: 33, kind: "book", title: "Пусто"), kind: "book")
        let r2 = reader(none, recorder: rec)
        await r2.load()
        #expect(r2.status == .unsupported(.init(title: L10n.bookNotHere, text: L10n.bookNotHereHint)))
        #expect(!L10n.bookNotHereHint.lowercased().contains("браузер"))
    }

    @Test func pdfSavesPagesAfterTheReaderMoves() async throws {
        let book = try decode(BookDetail.self, "book")
        let bytes = Data("%PDF-1.4".utf8)
        let rec = Recorder()
        let r = reader(book, source: FakeBookSource(books: [book.readFileId: bytes]), recorder: rec)
        await r.load()
        #expect(r.engine == .pdf)
        // the document is a file on disk, not bytes kept in the model
        let file = try #require(r.pdfFile)
        #expect(file.temporary)
        #expect(try Data(contentsOf: file.url) == bytes)
        #expect(r.downloadProgress == nil)
        #expect(r.status == .loading)
        // the saved `page:2` is where the document opens
        #expect(r.pdfStartPage(total: 3) == 2)
        r.pdfOpened(total: 3)
        #expect(r.status == .ready)
        r.pdfShown(page: 2, total: 3, atEnd: false)
        #expect(r.chapter == "Страница 2 из 3")
        try? await Task.sleep(for: .milliseconds(80))
        // opening is not reading
        #expect(rec.positions.isEmpty)
        r.pdfShown(page: 3, total: 3, atEnd: true)
        await until { !rec.positions.isEmpty }
        #expect(rec.positions == [ReadingPosition(locator: "page:3", fraction: 1)])
        #expect(r.fraction == 1)
        // closing deletes the temporary copy
        r.close()
        #expect(!FileManager.default.fileExists(atPath: file.url.path(percentEncoded: false)))
    }

    /// The shell on a PDF: the outline is «Содержание», the scrubber and the
    /// contents jump by page, bookmarks are `page:N`, search goes to PDFKit.
    @Test func pdfShellJumpsAndBookmarks() async throws {
        let book = try decode(BookDetail.self, "book")
        let r = reader(book, source: FakeBookSource(books: [book.readFileId: Data("%PDF-1.4".utf8)]), recorder: Recorder())
        await r.load()
        let pdf = FakePDFControl()
        r.pdfControl = pdf
        r.pdfOpened(total: 10)
        #expect(r.toc == pdf.outline())
        r.pdfShown(page: 2, total: 10, atEnd: false)
        #expect(r.chromeState.pageText == "2 из 10")
        #expect(r.chromeTheme == .original)
        r.scrub(to: 1)
        r.scrub(to: 0.5)
        r.go(to: "page:7")
        #expect(pdf.pages == [10, 6, 7])
        #expect(r.scrubLabel(0.5) == "6 из 10")
        #expect(r.currentLocator == "page:2")
        r.toggleBookmark()
        #expect(r.isBookmarked)
        #expect(r.bookmarks.items.first?.label == "Страница 2")
        r.pdfShown(page: 3, total: 10, atEnd: false)
        #expect(!r.isBookmarked)
        r.go(toBookmark: r.bookmarks.items[0])
        #expect(pdf.pages.last == 2)
        r.search("кот")
        // PDFKit searches in the background: busy until its end
        #expect(r.searchState == .busy)
        #expect(r.searchResults.count == 1)
        pdf.finishSearch?([], true)
        #expect(r.searchState == .done(query: "кот"))
        r.pick(r.searchResults[0])
        #expect(pdf.shown == [0])
        r.close()
    }

    @Test func pdfStartPageClamped() async throws {
        var book = try decode(BookDetail.self, "book")
        book.progress = BookProgress(fraction: 0.9, locator: "page:40")
        let r = reader(book, source: FakeBookSource(books: [book.readFileId: Data("%PDF".utf8)]), recorder: Recorder())
        await r.load()
        #expect(r.pdfStartPage(total: 3) == 3)
        book.progress = nil
        let r2 = reader(book, source: FakeBookSource(books: [book.readFileId: Data("%PDF".utf8)]), recorder: Recorder())
        await r2.load()
        #expect(r2.pdfStartPage(total: 3) == 1)
    }

    @Test func loadingKeepsTheWayOut() async throws {
        let book = try decode(BookDetail.self, "book")
        let rec = Recorder()
        let r = reader(book, source: FakeBookSource(books: [book.readFileId: Data("%PDF".utf8)], delay: .milliseconds(400)), recorder: rec)
        var closed = false
        r.onClose = { closed = true }
        let loading = Task { await r.load() }
        await until { r.engine == .pdf }
        // the download runs: the top bar with «‹ Книги» is up, its tools are not
        #expect(r.status == .loading)
        #expect(r.panels == .book)
        #expect(r.chromeVisible)
        #expect(!r.chromeState.toolsEnabled)
        #expect(r.chromeState.pdf)
        r.hideChrome()
        #expect(r.chromeVisible)
        r.close()
        #expect(closed)
        await loading.value
        // the copy that arrived after the close is gone, and nothing is shown
        #expect(r.pdfFile == nil)
        #expect(rec.errors.isEmpty)
        // a comic still loading shows the same bar; a failure has its own «Назад»
        let failing = reader(try volume(), source: { var s = comicSource(); s.comicError = .server(status: 502, message: nil); return s }(), recorder: Recorder())
        #expect(failing.panels == .book)
        await failing.load()
        #expect(failing.panels == .none)
        let ok = reader(try volume(), source: comicSource(), recorder: Recorder())
        await ok.load()
        #expect(ok.panels == .comic)
        #expect(ok.toolsEnabled)
    }

    /// Comic pages that fail with the given errors first.
    final class FlakyPages: BookSource {
        let errors: Mutex<[APIError]>
        let page: Data
        /// The pages asked for, in order.
        let asked = Mutex<[Int]>([])

        init(errors: [APIError]) throws {
            self.errors = Mutex(errors)
            page = try Data(contentsOf: try #require(DemoData.directory?.appending(path: "comics/page-0.jpg")))
        }

        func data(fileId: Int64) async throws -> Data { throw APIError.notFound(nil) }
        func comicPages(fileId: Int64) async throws -> ComicPages { ComicPages(count: 10, direction: "rtl") }
        func comicPage(fileId: Int64, n: Int) async throws -> Data {
            asked.withLock { $0.append(n) }
            if let e = errors.withLock({ $0.isEmpty ? nil : $0.removeFirst() }) { throw e }
            return page
        }
    }

    @Test func comicPageErrorsReachTheApp() async throws {
        let rec = Recorder()
        let r = reader(try volume(), source: try FlakyPages(errors: [.unauthorized(nil)]), recorder: rec)
        await r.load()
        let comic = try #require(r.comic)
        comic.retryDelay = .milliseconds(20)
        comic.need([4])
        await until { comic.images[4] != nil }
        guard case .failed? = comic.images[4] else {
            Issue.record("page 5 should fail")
            return
        }
        #expect(rec.errors.count == 1)
        #expect(rec.errors.first as? APIError == .unauthorized(nil))
        // not a passing error: no second request on its own
        try? await Task.sleep(for: .milliseconds(100))
        guard case .failed? = comic.images[4] else {
            Issue.record("a 401 is not retried by itself")
            return
        }
        // «Не удалось открыть страницу 5» tapped
        comic.retry(4)
        await until { if case .loaded? = comic.images[4] { true } else { false } }
        guard case .loaded? = comic.images[4] else {
            Issue.record("the retry should load the page")
            return
        }
    }

    @Test func comicPageIsDecodedAtTheSizeTheReaderDrawsIt() async throws {
        typealias Px = ArtworkPipeline.PixelSize
        let phone = Px(width: 1206, height: 2622)
        func limit(_ w: Int, _ h: Int, _ stage: Px?, zoom: Double = 1) -> Int? {
            ComicReaderModel.pixelLimit(width: w, height: h, stage: stage, draw: .paged(zoom: zoom), turns: true)
        }
        // a Mac window does not turn: the fit itself, not the fit to its longer side
        func fit(_ w: Int, _ h: Int, _ stage: Px, zoom: Double = 1, spread: Bool = false) -> Int? {
            ComicReaderModel.pixelLimit(width: w, height: h, stage: stage, draw: .paged(zoom: zoom, spread: spread), turns: false)
        }
        let window = Px(width: 2400, height: 1440)
        // a portrait page in a landscape window is as tall as the window (the turning rule gives its width)
        #expect(limit(4000, 6000, window) == 2560)
        #expect(fit(4000, 6000, window) == 1536)
        // a page of a spread has half of the width; a wide page is bound by it
        #expect(fit(6000, 4000, window) == 2304)
        #expect(fit(6000, 4000, window, spread: true) == 1280)
        #expect(fit(4000, 6000, window, zoom: 2) == 3072)
        #expect(fit(1000, 1400, window) == nil)
        // a page no larger than the screen: its own size
        #expect(limit(1200, 1800, phone) == nil)
        // a scan larger than the screen: the screen's long side (in either orientation), up to the next step
        #expect(limit(4000, 6000, phone) == 2816)
        #expect(limit(4000, 6000, Px(width: 2622, height: 1206)) == 2816)
        // zoomed: that much sharper, until the file's own size is reached
        #expect(limit(4000, 6000, phone, zoom: 2) == 5376)
        #expect(limit(4000, 6000, phone, zoom: 2.5) == nil)
        #expect(limit(10000, 15000, phone, zoom: 4) == 10496)
        // never past the reader's largest zoom
        #expect(limit(10000, 15000, phone, zoom: 9) == 10496)
        // the ribbon: the width of its column, whatever the page's height
        #expect(ComicReaderModel.pixelLimit(width: 800, height: 40000, stage: phone, draw: .ribbon(width: 2700)) == nil)
        // on a 1x display its column is 900 pixels: a 2700-pixel scan is decoded for that, not at its own size
        #expect(ComicReaderModel.pixelLimit(width: 2700, height: 4000, stage: window, draw: .ribbon(width: 900)) == 1536)
        let strip = try #require(ComicReaderModel.pixelLimit(width: 6000, height: 300000, stage: phone, draw: .ribbon(width: 2700)))
        #expect((131100...131100 + ComicReaderModel.sizeStep).contains(strip))
        // no area known yet, or no size in the file
        #expect(limit(10000, 15000, nil) == nil)
        #expect(limit(0, 0, phone) == nil)

        let page = try Data(contentsOf: try #require(DemoData.directory?.appending(path: "comics/page-0.jpg")))
        let whole = try #require(await ComicReaderModel.decode(page, stage: nil, draw: .paged(zoom: 1)))
        #expect(whole.full)
        #expect(whole.sourceWidth == whole.image.width && whole.sourceHeight == whole.image.height)
        // an area smaller than the page (400 × 600): one step of it
        let small = try #require(await ComicReaderModel.decode(page, stage: Px(width: 100, height: 150), draw: .paged(zoom: 1)))
        #expect(!small.full)
        #expect(max(small.image.width, small.image.height) == ComicReaderModel.sizeStep)
        #expect(small.sourceWidth == whole.image.width && small.sourceHeight == whole.image.height)
        // the page keeps its shape
        #expect(abs(Double(small.image.width) / Double(small.image.height) - Double(whole.image.width) / Double(whole.image.height)) < 0.02)
        #expect(await ComicReaderModel.decode(Data("not an image".utf8), stage: phone, draw: .paged(zoom: 1)) == nil)
    }

    /// The decoded size of a loaded page (its longer side), nil while not loaded.
    private func long(_ comic: ComicReaderModel, _ page: Int) -> Int? {
        if case .loaded(_, let size)? = comic.images[page] { Int(max(size.width, size.height)) } else { nil }
    }

    /// The window grows, or the page is zoomed: the page is decoded again,
    /// sharper, and the one on screen is never taken away meanwhile.
    @Test func comicPageIsDecodedAgainSharperAndNeverBlank() async throws {
        typealias Px = ArtworkPipeline.PixelSize
        let r = reader(try volume(), source: try FlakyPages(errors: []), recorder: Recorder())
        await r.load()
        let comic = try #require(r.comic)
        comic.preloadDelay = .milliseconds(1)
        comic.sharpenDelay = .milliseconds(1)
        // a small window: the 400 × 600 page at one step
        comic.stagePixels = Px(width: 100, height: 150)
        comic.start()
        let shown = try #require(comic.paging.shown.first)
        await until { long(comic, shown) != nil }
        #expect(long(comic, shown) == 256)
        // a neighbour ahead is loaded for the same window
        let ahead = try #require(comic.paging.preloadPages.first)
        await until { long(comic, ahead) != nil }
        // zoomed: the screen's page a step sharper, at once on screen as it was; the neighbour untouched
        comic.zoom = 2.5
        #expect(long(comic, shown) == 256, "the page on screen went blank")
        await until { long(comic, shown) == 512 }
        #expect(long(comic, shown) == 512)
        #expect(long(comic, ahead) == 256)
        // back to fit: nothing is decoded again
        comic.zoom = 1
        try await Task.sleep(for: .milliseconds(100))
        #expect(long(comic, shown) == 512)
        // the window grows twice before the neighbour's sharper decode lands: the last size wins
        comic.stagePixels = Px(width: 150, height: 300)
        #expect(long(comic, ahead) == 256, "a loaded page went blank")
        comic.stagePixels = Px(width: 400, height: 640)
        #expect(long(comic, shown) == 512, "the page on screen went blank")
        await until { long(comic, shown) == 600 && long(comic, ahead) == 600 }
        #expect(long(comic, shown) == 600)
        #expect(long(comic, ahead) == 600)
        // a smaller window: nothing is decoded again
        comic.stagePixels = Px(width: 100, height: 150)
        try await Task.sleep(for: .milliseconds(100))
        #expect(long(comic, shown) == 600)
        comic.close()
    }

    /// The decoded pages kept around the screen are bounded by their bytes:
    /// past the limit the farthest go, the screen's own stay.
    @Test func comicDecodedPagesAreBoundedByCost() async throws {
        let r = reader(try volume(), source: try FlakyPages(errors: []), recorder: Recorder())
        await r.load()
        let comic = try #require(r.comic)
        comic.preloadDelay = .milliseconds(1)
        comic.start()
        let shown = try #require(comic.paging.shown.first)
        let ahead = comic.paging.preloadPages
        await until { ahead.allSatisfy { long(comic, $0) != nil } && long(comic, shown) != nil }
        let one = comic.decodedCost / (ahead.count + 1)
        #expect(one > 0)
        // room for the screen's page and one more
        comic.costLimit = one * 2
        comic.need([])
        #expect(comic.decodedCost <= one * 2)
        #expect(long(comic, shown) != nil)
        // the nearest neighbour is the one kept
        let nearest = try #require(ahead.min { abs($0 - shown) < abs($1 - shown) })
        #expect(long(comic, nearest) != nil)
        #expect(ahead.filter { long(comic, $0) != nil } == [nearest])
        // the screen's page alone stays even when it is over the limit
        comic.costLimit = 1
        comic.need([])
        #expect(long(comic, shown) != nil)
        #expect(ahead.allSatisfy { long(comic, $0) == nil })
        comic.close()
    }

    /// The bound follows the device's memory, and a page that would not
    /// stay under it is not downloaded and decoded by the preload at all.
    @Test func comicPreloadSkipsWhatTheBoundWouldDrop() async throws {
        let mb = 1024 * 1024
        #expect(ComicReaderModel.costLimit(physicalMemory: UInt64(3072 * mb)) == 192 * mb)
        #expect(ComicReaderModel.costLimit(physicalMemory: UInt64(4096 * mb)) == 256 * mb)
        #expect(ComicReaderModel.costLimit(physicalMemory: UInt64(16384 * mb)) == 256 * mb)

        let source = try FlakyPages(errors: [])
        let r = reader(try volume(), source: source, recorder: Recorder())
        await r.load()
        let comic = try #require(r.comic)
        comic.preloadDelay = .milliseconds(1)
        // the screen's page first: what a page takes is known from it
        let shown = try #require(comic.paging.shown.first)
        comic.need([shown])
        await until { long(comic, shown) != nil }
        let one = comic.decodedCost
        #expect(one > 0)
        // room for the screen's page and one more
        comic.costLimit = one * 2
        let ahead = comic.paging.preloadPages
        let nearest = try #require(ahead.min { abs($0 - shown) < abs($1 - shown) })
        comic.start()
        await until { long(comic, nearest) != nil }
        try await Task.sleep(for: .milliseconds(100))
        #expect(ahead.filter { long(comic, $0) != nil } == [nearest])
        // the others were never asked for
        #expect(source.asked.withLock { Set($0) } == [shown, nearest])
        comic.close()
    }

    /// A memory warning: every page off screen goes, the screen's stays,
    /// and nothing is loaded again until the page turns.
    @Test func comicDropsOffScreenPagesOnAMemoryWarning() async throws {
        let source = try FlakyPages(errors: [])
        let r = reader(try volume(), source: source, recorder: Recorder())
        await r.load()
        let comic = try #require(r.comic)
        comic.preloadDelay = .milliseconds(1)
        comic.start()
        let shown = try #require(comic.paging.shown.first)
        let ahead = comic.paging.preloadPages
        await until { ahead.allSatisfy { long(comic, $0) != nil } && long(comic, shown) != nil }
        let before = source.asked.withLock { $0.count }
        comic.memoryWarning()
        #expect(long(comic, shown) != nil)
        #expect(ahead.allSatisfy { long(comic, $0) == nil })
        try await Task.sleep(for: .milliseconds(100))
        #expect(source.asked.withLock { $0.count } == before)
        #expect(ahead.allSatisfy { long(comic, $0) == nil })
        // the reader turns the page: the pages ahead are loaded again
        comic.turn(by: 1)
        let next = comic.paging.preloadPages
        await until { next.allSatisfy { long(comic, $0) != nil } }
        #expect(next.allSatisfy { long(comic, $0) != nil })
        comic.close()
    }

    /// A page is decoded again only for a larger size than it was decoded
    /// for. An odd-sized page's thumbnail may come out a pixel short of the
    /// size asked: that is not a reason to decode it again, ever.
    @Test func comicSharperDecodeIsAskedForOnce() async throws {
        typealias Px = ArtworkPipeline.PixelSize
        #expect(!ComicReaderModel.needsSharper(asked: 512, full: false, wanted: 512))
        #expect(ComicReaderModel.needsSharper(asked: 512, full: false, wanted: 768))
        #expect(ComicReaderModel.needsSharper(asked: 512, full: false, wanted: nil))
        #expect(!ComicReaderModel.needsSharper(asked: 512, full: true, wanted: nil))
        // odd-sized pages: the thumbnail never exceeds the limit, and is within a pixel of it
        for (w, h) in [(1001, 1503), (997, 1499), (1503, 1001), (333, 2999)] {
            let space = CGColorSpaceCreateDeviceRGB()
            let context = try #require(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                                 bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            context.setFillColor(red: 0.3, green: 0.5, blue: 0.7, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: w, height: h))
            let data = NSMutableData()
            let destination = try #require(CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil))
            CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
            #expect(CGImageDestinationFinalize(destination))
            let stage = Px(width: 200, height: 300)
            let limit = try #require(ComicReaderModel.pixelLimit(width: w, height: h, stage: stage, draw: .paged(zoom: 1)))
            let decoded = try #require(await ComicReaderModel.decode(data as Data, stage: stage, draw: .paged(zoom: 1)))
            let long = max(decoded.image.width, decoded.image.height)
            #expect(long <= limit && long >= limit - 1, "\(w)×\(h): \(long) for \(limit)")
        }
        // in the reader: one request for the page, however long it stays on screen
        let source = try FlakyPages(errors: [])
        let r = reader(try volume(), source: source, recorder: Recorder())
        await r.load()
        let comic = try #require(r.comic)
        comic.stagePixels = Px(width: 100, height: 150)
        let shown = try #require(comic.paging.shown.first)
        comic.need([shown])
        await until { long(comic, shown) != nil }
        try await Task.sleep(for: .milliseconds(150))
        #expect(source.asked.withLock { $0 } == [shown])
        comic.close()
    }

    @Test func comicTransientPageErrorRetries() async throws {
        let rec = Recorder()
        let r = reader(try volume(), source: try FlakyPages(errors: [.offline, .server(status: 503, message: nil)]), recorder: rec)
        await r.load()
        let comic = try #require(r.comic)
        comic.retryDelay = .milliseconds(20)
        comic.need([4])
        await until { if case .loaded? = comic.images[4] { true } else { false } }
        guard case .loaded? = comic.images[4] else {
            Issue.record("the page should load on the third try")
            return
        }
        // the app heard about the offline error (its banner), then the 503
        #expect(rec.errors.compactMap { $0 as? APIError } == [.offline, .server(status: 503, message: nil)])
        #expect(comic.attempts[4] == nil)
    }

    /// A PDF whose first download fails, then hangs until cancelled.
    final class HangingFile: BookSource {
        let calls = Calls()
        let cancelled = Mutex(false)

        func data(fileId: Int64) async throws -> Data { throw APIError.notFound(nil) }
        func file(fileId: Int64, progress: @escaping @Sendable (Double) -> Void) async throws -> BookFileCopy {
            if calls.next() == 1 { throw APIError.offline }
            do {
                try await Task.sleep(for: .seconds(30))
            } catch {
                cancelled.withLock { $0 = true }
                throw error
            }
            throw APIError.notFound(nil)
        }
        func comicPages(fileId: Int64) async throws -> ComicPages { ComicPages(count: 0, direction: "ltr") }
        func comicPage(fileId: Int64, n: Int) async throws -> Data { Data() }
    }

    @Test func retryDownloadIsCancelledOnClose() async throws {
        let book = try decode(BookDetail.self, "book")
        let source = HangingFile()
        let rec = Recorder()
        let r = reader(book, source: source, recorder: rec)
        await r.load()
        #expect(r.canRetry)
        // «Повторить», then «‹ Книги» while the new download runs
        r.retry()
        await until { source.calls.count == 2 }
        r.close()
        await until { source.cancelled.withLock { $0 } }
        #expect(source.cancelled.withLock { $0 })
        // the cancellation is not an error for the app
        #expect(rec.errors.count == 1)
    }

    /// Comic pages counted; the first request of each page fails while offline.
    final class CountingPages: BookSource {
        let calls = Calls()
        func data(fileId: Int64) async throws -> Data { throw APIError.notFound(nil) }
        func comicPages(fileId: Int64) async throws -> ComicPages { ComicPages(count: 10, direction: "rtl") }
        func comicPage(fileId: Int64, n: Int) async throws -> Data {
            _ = calls.next()
            throw APIError.offline
        }
    }

    @Test func comicPageFetchStopsOnClose() async throws {
        let source = CountingPages()
        let r = reader(try volume(), source: source, recorder: Recorder())
        await r.load()
        let comic = try #require(r.comic)
        comic.retryDelay = .milliseconds(100)
        comic.preloadDelay = .milliseconds(100)
        comic.need([4])
        await until { comic.images[4] != nil }
        #expect(source.calls.count == 1)
        // closed while the retry and the preload wait: neither asks again
        r.close()
        try? await Task.sleep(for: .milliseconds(300))
        #expect(source.calls.count == 1)
    }

    @Test func pdfBrokenShowsMessage() async throws {
        let book = try decode(BookDetail.self, "book")
        let r = reader(book, source: FakeBookSource(books: [book.readFileId: Data("x".utf8)]), recorder: Recorder())
        await r.load()
        r.pdfFailed()
        #expect(r.status == .failed(L10n.pdfBroken))
        #expect(r.failureTitle == "Не удалось открыть документ")
    }

    private func comicSource(count: Int = 10) -> FakeBookSource {
        let pages = ComicPages(count: count, direction: "rtl", sizes: [])
        return FakeBookSource(comics: [14: pages], page: Data())
    }

    private func volume(locator: String? = "page:5", finished: Bool = false, nextId: Int64 = 0) throws -> BookDetail {
        var v = try decode(BookDetail.self, "comic-volume")
        v.readFileId = 14
        v.nextId = nextId
        v.progress = locator.map { BookProgress(fraction: 0.5, locator: $0, finished: finished) }
        return v
    }

    @Test func comicOpensAtSavedPageAndSavesMoves() async throws {
        let rec = Recorder()
        let r = reader(try volume(), source: comicSource(), recorder: rec)
        await r.load()
        #expect(r.engine == .comic)
        #expect(r.status == .ready)
        let comic = try #require(r.comic)
        #expect(comic.paging.page == 4)
        #expect(comic.paging.direction == .rtl)
        #expect(comic.paging.label == "5 / 10")
        try? await Task.sleep(for: .milliseconds(60))
        #expect(rec.positions.isEmpty)
        // manga: a tap on the left third goes forward; ← too (the Mac's step(-1))
        comic.tap(.left)
        #expect(comic.paging.page == 5)
        r.step(-1)
        #expect(comic.paging.page == 6)
        await until { rec.positions.last?.locator == "page:7" }
        #expect(rec.positions.last == ReadingPosition(locator: "page:7", fraction: 0.7))
        // the slider runs right to left
        comic.slide(to: 10)
        #expect(comic.paging.page == 0)
    }

    @Test func comicFinishedReopensAtFirstPage() async throws {
        let r = reader(try volume(locator: "page:10", finished: true), source: comicSource(), recorder: Recorder())
        await r.load()
        #expect(r.comic?.paging.page == 0)
    }

    @Test func comicNextVolumeOnLastPage() async throws {
        let rec = Recorder()
        let r = reader(try volume(locator: "page:9", nextId: 99), source: comicSource(), recorder: rec)
        await r.load()
        let comic = try #require(r.comic)
        #expect(!comic.showsNext)
        comic.tap(.left)
        #expect(comic.paging.atEnd)
        #expect(comic.showsNext)
        r.openNextVolume()
        // the last page is recorded before the next volume opens
        await until { !rec.positions.isEmpty }
        #expect(rec.positions.last?.locator == "page:10")
        #expect(rec.actions == [.read(bookId: 99)])
    }

    @Test func comicErrors() async throws {
        var noFile = try volume()
        noFile.readFileId = 0
        let r1 = reader(noFile, source: comicSource(), recorder: Recorder())
        await r1.load()
        #expect(r1.status == .failed("У тома нет файла."))
        #expect(r1.failureTitle == "Не удалось открыть том")

        let r2 = reader(try volume(), source: comicSource(count: 0), recorder: Recorder())
        await r2.load()
        #expect(r2.status == .failed("В томе нет страниц."))

        var failing = comicSource()
        failing.comicError = .server(status: 502, message: nil)
        let r3 = reader(try volume(), source: failing, recorder: Recorder())
        await r3.load()
        #expect(r3.status == .failed("Не удалось открыть том"))
        #expect(r3.canRetry)
    }

    @Test func comicDirectionChoiceIsRemembered() async throws {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let r = reader(try volume(), source: comicSource(), recorder: Recorder(), defaults: defaults)
        await r.load()
        let comic = try #require(r.comic)
        comic.setDirection(.ltr)
        #expect(comic.paging.direction == .ltr)
        #expect(defaults.string(forKey: "vault.comic.dir.\(comic.seriesId)") == "ltr")
        comic.tap(.right)
        #expect(comic.paging.page == 5)
        comic.setMode(.ribbon)
        #expect(defaults.string(forKey: "vault.comic.view.\(comic.seriesId)") == "ribbon")
        // a spread needs a wide screen and the paged mode
        comic.setMode(.paged)
        comic.setSpread(true)
        #expect(!comic.paging.spread)
        comic.wide = true
        #expect(comic.paging.spread)
    }

    // MARK: marks

    @Test func markReadDiscardsPendingProgress() async throws {
        let server = FakeServer()
        server.route("POST /api/items/15/watched", status: 204, body: Data())
        let dir = FileManager.default.temporaryDirectory.appending(path: "vault-books-\(UUID().uuidString)")
        let m = AppModel(defaults: UserDefaults(suiteName: UUID().uuidString)!, tokens: MemoryTokenStore(),
                         session: FakeServer.session(), plainSession: FakeServer.session(), supportDirectory: dir)
        await m.connect(address: server.base)
        let admin = try #require(m.profiles.first { $0.hasPassword })
        await m.signIn(admin, password: "fixture-admin", deviceName: "iPhone")
        let sync = try #require(m.progressSync())
        let userId = try #require(m.account?.userId)
        await sync.record(PendingProgress(itemId: 15, userId: userId, at: Date(), locator: "page:2", fraction: 0.3))
        try await m.setRead(bookId: 15, read: true)
        #expect(await sync.pending().isEmpty)
        #expect(server.requests.contains { $0.method == "POST" && $0.path == "/api/items/15/watched" })
    }

    @Test func demoBookRoutes() {
        for r in ["books-home", "book-detail", "comic-series", "reader-pdf", "reader-comic"] {
            #expect(DemoMode.routes.contains(r))
        }
        #expect(DemoData.firstBook(format: "EPUB") != nil)
        #expect(DemoData.firstBook(format: "PDF") != nil)
        #expect(DemoData.firstComicSeries() != nil)
    }
}

/// A call counter shared with a `Sendable` source.
final class Calls: Sendable {
    private let value = Mutex(0)
    func next() -> Int { value.withLock { $0 += 1; return $0 } }
    var count: Int { value.withLock { $0 } }
}

@MainActor
final class FakePDFControl: PDFControl {
    var pages: [Int] = []
    var shown: [Int] = []
    func next() {}
    func previous() {}
    func zoomIn() {}
    func zoomOut() {}
    func fitWidth() {}
    func go(toPage page: Int) { pages.append(page) }
    func outline() -> [ReaderTocEntry] { [ReaderTocEntry(label: "One", href: "page:1", depth: 0)] }
    var finishSearch: (@MainActor ([ReaderSearchHit], Bool) -> Void)?
    func search(_ query: String, onHits: @escaping @MainActor ([ReaderSearchHit], Bool) -> Void) {
        onHits([ReaderSearchHit(cfi: "page:4#0", excerpt: .init(pre: "a ", match: query, post: " b"))], false)
        finishSearch = onHits
    }
    func showHit(_ index: Int) { shown.append(index) }
    func clearSearch() {}
}
