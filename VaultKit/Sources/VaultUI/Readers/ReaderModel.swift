import Foundation
import Observation
import os
import VaultCore
import VaultReaderWeb

/// The book's bookmarks, highlights and notes, synced through the server
/// (AppModel backs them with the account's AnnotationSync).
public struct ReaderAnnotations {
    /// This device's copy (not deleted, in reading order).
    public var local: @MainActor () async -> [Annotation]
    /// The server's merged in; nil when it could not be asked.
    public var refresh: @MainActor () async -> [Annotation]?
    /// Keeps a change (a new one, an edit, a tombstone) and sends it; what became of it.
    public var write: @MainActor (Annotation) async -> AnnotationWrite
    /// The ids of the changes the server refused (shown as not saved).
    public var failed: @MainActor () async -> Set<String>

    public init(local: @escaping @MainActor () async -> [Annotation], refresh: @escaping @MainActor () async -> [Annotation]?,
                write: @escaping @MainActor (Annotation) async -> AnnotationWrite,
                failed: @escaping @MainActor () async -> Set<String> = { [] }) {
        self.local = local
        self.refresh = refresh
        self.write = write
        self.failed = failed
    }
}

/// What a book reader needs from the app.
public struct ReaderServices {
    /// `GET /api/books/{id}`.
    public var loadBook: @MainActor () async throws -> BookDetail
    /// Writes the position to the local queue (ProgressSync.record). Every
    /// save does this at once, never behind a flush that hangs.
    public var record: @MainActor (ReadingPosition, Date) async -> Void
    /// Sends the queue (ProgressSync.flush, which joins a running flush);
    /// true when the server has this book's position.
    public var send: @MainActor () async -> Bool
    public var source: BookSource
    public var defaults: UserDefaults
    /// The bookmarks, highlights and notes (nil: kept on this screen only).
    public var annotations: ReaderAnnotations?
    /// The app's reaction to an API error (401, the remote-passwordless 403, offline).
    public var consume: @MainActor (Error) -> Void = { _ in }
    /// App actions: «Следующий том ›».
    public var perform: @MainActor (AppAction) -> Void = { _ in }
    /// The server is unusable right now: a save that reached the local
    /// queue is saved (sent when the server is back), not a failure.
    public var offline: @MainActor () -> Bool = { false }
    public var now: @Sendable () -> Date = { Date() }
    public var debounce: Duration = .seconds(ReadingProgressPolicy.debounce)
    /// The panels hide this long after they appear.
    public var chromeDelay: Duration = .seconds(3)

    public init(loadBook: @escaping @MainActor () async throws -> BookDetail,
                record: @escaping @MainActor (ReadingPosition, Date) async -> Void,
                send: @escaping @MainActor () async -> Bool,
                source: BookSource, defaults: UserDefaults) {
        self.loadBook = loadBook
        self.record = record
        self.send = send
        self.source = source
        self.defaults = defaults
    }
}

/// An open book: EPUB, FB2, MOBI and AZW3 through foliate (the table of
/// contents, search and the «Аа» prefs), PDF through PDFKit, and comic
/// volumes as page images. It owns the position (saved locally first, then
/// sent), the panels and the Mac keyboard commands while open: ←/→ turn the
/// page (following a manga's direction), Space the next page, ⌘W closes.
@MainActor @Observable
public final class ReaderModel: CommandTarget {
    public enum Status: Equatable {
        case loading
        case ready
        /// `failureTitle` and why.
        case failed(String)
        /// A book this reader does not open: no reading file, or a format
        /// the app has no reader for (DJVU).
        case unsupported(Unsupported)
    }

    /// Why a book does not open.
    public struct Unsupported: Equatable, Sendable {
        public var title: String
        public var text: String

        public init(title: String, text: String) {
            self.title = title
            self.text = text
        }
    }

    /// Who shows the book.
    public enum Engine: Equatable, Sendable {
        /// EPUB, FB2, MOBI, AZW3 in the foliate bundle.
        case foliate
        case pdf
        /// A comic or manga volume.
        case comic
    }

    public enum Sheet: Hashable, Identifiable {
        case toc, search, settings
        /// «Заметка»: the note of `noteDraft`.
        case note
        /// The manga reader's «Вид».
        case comicView

        public var id: Self { self }
    }

    public enum SearchState: Equatable {
        case idle
        case busy
        case done(query: String)
    }

    /// The formats foliate opens.
    public static let formats: Set<String> = ["EPUB", "FB2", "MOBI", "AZW3"]
    /// Formats the app has no reader for («Формат не поддерживается в приложении»).
    public static let unsupportedFormats: Set<String> = ["DJVU", "DJV"]

    public let bookId: Int64
    public private(set) var book: BookDetail?
    public private(set) var status: Status = .loading
    public private(set) var engine: Engine?
    /// The heading over a `.failed` message.
    public private(set) var failureTitle = L10n.bookOpenFailed
    /// A failed open that «Повторить» can fix (not a missing volume).
    public private(set) var canRetry = false
    /// PDF: the document on disk (PDFKit reads it lazily); a temporary copy
    /// is deleted when the reader closes.
    public private(set) var pdfFile: BookFileCopy?
    /// PDF: the download, 0…1, while it runs.
    public private(set) var downloadProgress: Double?
    /// A comic volume's pages and paging.
    public private(set) var comic: ComicReaderModel?
    public private(set) var chapter = ""
    public private(set) var fraction: Double?
    public private(set) var toc: [ReaderTocEntry] = []
    public var prefs: ReaderPrefs {
        didSet {
            guard prefs != oldValue else { return }
            prefs.save(to: services.defaults)
            sendPrefs(from: oldValue.rendered(dark: systemDark))
        }
    }
    /// The system's dark appearance (the app itself is always dark):
    /// «Оригинал» and «Жирная» then render white on black, like Books.
    public var systemDark = false {
        didSet {
            guard systemDark != oldValue else { return }
            sendPrefs(from: prefs.rendered(dark: oldValue))
        }
    }
    /// The prefs the page draws with (the stored ones keep «Оригинал»).
    public var renderedPrefs: ReaderPrefs { prefs.rendered(dark: systemDark) }
    /// The page on screen (`12 из 340`): a book's screen pages (estimated
    /// for the whole book, see the bundle's screenPages.ts), a PDF's pages;
    /// nil before the book has laid out a page.
    public private(set) var pageNumber: Int?
    public private(set) var pageCount: Int?
    /// The pages left in the chapter after the one on screen (books only).
    public private(set) var chapterPagesLeft: Int?
    /// The book's bookmarks, highlights and notes (not deleted, in reading order).
    public private(set) var annotations: [Annotation] = []
    /// The bookmarks among them.
    public var bookmarks: ReaderBookmarks {
        ReaderBookmarks(annotations.filter { $0.kind == .bookmark }
            .map { ReaderBookmark(locator: $0.locator, label: $0.label, fraction: $0.fraction, created: $0.createdAt) })
    }
    /// The highlights and notes among them.
    public var highlights: [Annotation] { annotations.filter(\.isHighlight) }

    /// The menu over the text: a fresh selection, or a highlight that was tapped.
    public enum TextMenu: Equatable {
        case selection(ReaderSelection)
        case highlight(Annotation, ReaderRect)

        public var rect: ReaderRect {
            switch self {
            case .selection(let s): s.rect
            case .highlight(_, let r): r
            }
        }
    }
    public private(set) var textMenu: TextMenu?

    /// What «Заметка» edits: an annotation, or a selection that becomes one.
    public enum NoteDraft: Equatable {
        case annotation(Annotation)
        case selection(ReaderSelection)

        public var excerpt: String {
            switch self {
            case .annotation(let a): a.excerpt
            case .selection(let s): s.text
            }
        }
        public var note: String {
            if case .annotation(let a) = self { return a.note }
            return ""
        }
        public var color: Annotation.Color {
            if case .annotation(let a) = self { return a.highlightColor ?? .yellow }
            return .yellow
        }
    }
    public private(set) var noteDraft: NoteDraft?
    /// The bookmarks on the page on screen (CFI points; foliate reports them).
    public private(set) var marksOnPage: [String] = []
    /// The menu of the round button at the bottom right.
    public var menuOpen = false {
        didSet {
            guard menuOpen != oldValue else { return }
            menuOpen ? showChrome() : scheduleHide()
        }
    }
    public private(set) var chromeVisible = true
    /// VoiceOver is running: the shell never hides on its own (its «✕» and
    /// menu stay reachable, as in Books).
    public var keepsChrome = false {
        didSet {
            guard keepsChrome != oldValue else { return }
            keepsChrome ? showChrome() : scheduleHide()
        }
    }
    /// A finger is on the progress scale: the shell stays up until it lets
    /// go (a slow drag never loses the scale), then the hide timer starts over.
    public var scrubberHeld = false {
        didSet {
            guard scrubberHeld != oldValue else { return }
            scrubberHeld ? showChrome() : scheduleHide()
        }
    }
    public var sheet: Sheet? {
        didSet {
            if sheet != nil { menuOpen = false }
            if oldValue == .search && sheet != .search { searchClosed() }
            // the note sheet swiped away: its selection goes too
            if oldValue == .note && sheet != .note && noteDraft != nil { cancelNote() }
            sheet == nil ? scheduleHide() : showChrome()
            if (oldValue == nil) != (sheet == nil) { onSheetChange?() }
        }
    }
    /// The Mac menu's Space and ←/→ stay off while a sheet is up: «Поиск
    /// по книге» types spaces and moves its cursor with the arrows.
    public var takesPlainKeys: Bool { sheet == nil }
    /// A sheet opened or closed (the app re-reads `takesPlainKeys`).
    @ObservationIgnored public var onSheetChange: (() -> Void)?
    public private(set) var searchState: SearchState = .idle
    public private(set) var searchResults: [ReaderSearchHit] = []
    /// «Позиция не сохранена — нет связи» (keeps the panels up).
    public private(set) var saveNote: String?

    /// The bundle (set by the web view when it exists).
    @ObservationIgnored public var control: ReaderControl?
    /// The PDF view (set by PDFReaderView when it exists).
    @ObservationIgnored public var pdfControl: PDFControl?
    /// Closes the reader's screen (the app sets it).
    @ObservationIgnored public var onClose: () -> Void = {}
    @ObservationIgnored let services: ReaderServices
    /// The latest save (record, then send) and its record step (tests await them).
    @ObservationIgnored private(set) var saveTask: Task<Void, Never>?
    @ObservationIgnored private(set) var recordTask: Task<Void, Never>?

    @ObservationIgnored private var policy = ReadingProgressPolicy()
    @ObservationIgnored private var closed = false
    /// The first relocate after open is where the book opened, not a move.
    @ObservationIgnored private var openedAt: String?
    /// Foliate has reported a settled page (a range CFI) since the open.
    @ObservationIgnored private var sawPage = false
    /// Once the reader moved, every later relocate is saved (web `moved` ref).
    @ObservationIgnored private var hasMoved = false
    @ObservationIgnored private var userMoved = false
    @ObservationIgnored private var debounceTask: Task<Void, Never>?
    @ObservationIgnored private var hideTask: Task<Void, Never>?
    @ObservationIgnored private var bookError: Error?
    /// The range CFI of the page on screen.
    @ObservationIgnored private var currentCFI: String?
    @ObservationIgnored private let log = Logger(subsystem: AppIdentifiers.logSubsystem, category: "reader")

    public init(bookId: Int64, services: ReaderServices) {
        self.bookId = bookId
        self.services = services
        self.prefs = ReaderPrefs.load(from: services.defaults)
    }

    /// This device's annotations at once, then the server's; a change made
    /// on this screen meanwhile stays over both.
    private func loadAnnotations() async {
        guard let store = services.annotations else { return }
        annotations = Annotation.live(Annotation.overlay(await store.local(), Array(unsent.values)))
        failedAnnotations = await store.failed()
        refreshTask = Task { [weak self] in
            guard let fresh = await store.refresh(), let self, !self.closed else { return }
            self.annotations = Annotation.live(Annotation.overlay(fresh, Array(self.unsent.values)))
            self.sendAnnotations()
        }
    }
    @ObservationIgnored private(set) var refreshTask: Task<Void, Never>?
    /// Changes made on this screen whose write has not come back yet.
    @ObservationIgnored private var unsent: [String: Annotation] = [:]
    /// The ids of the changes the server refused (their rows say so).
    public private(set) var failedAnnotations: Set<String> = []
    /// «Не удалось сохранить заметку», for a moment after a refusal.
    public private(set) var annotationNote: String?
    @ObservationIgnored private var noteTask: Task<Void, Never>?
    /// The last write's task (tests await it).
    @ObservationIgnored private(set) var writeTask: Task<Void, Never>?

    /// The bundle draws what the book has.
    private func sendAnnotations() {
        guard engine == .foliate else { return }
        control?.send(.setBookmarks(bookmarks.locators))
        control?.send(.setHighlights(highlights.map { ReaderHighlight(id: $0.id, locator: $0.locator, color: $0.color, note: $0.kind == .note) }))
    }

    /// A change: shown at once, kept and sent; the server's row (its
    /// revision) replaces it when it comes back, a refusal marks it.
    private func write(_ a: Annotation) {
        annotations = Annotation.live(Annotation.overlay(annotations, [a]))
        guard let store = services.annotations else { return }
        unsent[a.id] = a
        let previous = writeTask
        writeTask = Task { [weak self] in
            await previous?.value
            let result = await store.write(a)
            guard let self else { return }
            if self.unsent[a.id] == a {
                self.unsent[a.id] = nil
                if let current = result.current {
                    self.annotations = Annotation.live(Annotation.overlay(self.annotations.filter { $0.id != current.id }, [current]))
                }
            }
            if result.refused {
                self.failedAnnotations.insert(a.id)
                self.flashAnnotationNote()
            } else {
                self.failedAnnotations.remove(a.id)
            }
        }
    }

    private func flashAnnotationNote() {
        annotationNote = L10n.annotationNotSaved
        noteTask?.cancel()
        noteTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            self?.annotationNote = nil
        }
    }

    private func sendPrefs(from old: ReaderPrefs) {
        let now = renderedPrefs
        if now != old { control?.send(.setPrefs(now)) }
    }

    /// The book's title; a comic volume's «Серия · Том 1».
    public var title: String { comic?.title ?? book?.card.title ?? "" }

    /// Which panels are on screen. While a book loads the top bar is up with
    /// «‹ Книги» (the way out, as on the web); the error and «not here»
    /// screens have their own «Назад».
    public enum Panels: Equatable {
        case none
        /// ReaderChrome (foliate, PDF, and any book still loading).
        case book
        /// ComicChrome.
        case comic
    }

    public var panels: Panels {
        switch status {
        case .loading: comic == nil ? .book : .comic
        case .ready: engine == .comic ? .comic : .book
        case .failed, .unsupported: .none
        }
    }

    /// Search, contents, «Аа» and the zoom work only on an open book.
    public var toolsEnabled: Bool { status == .ready }

    /// The page's theme: the «Темы и настройки» theme for foliate (as rendered
    /// in this appearance); PDF and comics are always night.
    public var pageTheme: ReaderPrefs.Theme { engine == .foliate || engine == nil ? renderedPrefs.theme : .night }

    /// The shell's colours: the page's, but a PDF's light glass over its
    /// (mostly white) pages.
    var chromeTheme: ReaderPrefs.Theme { engine == .pdf ? .original : pageTheme }

    /// What ReaderChrome shows.
    var chromeState: ReaderChromeState {
        ReaderChromeState(title: title, chapter: chapter, fraction: fraction, note: saveNote ?? annotationNote, theme: chromeTheme,
                          tocEnabled: !toc.isEmpty, pdf: engine == .pdf, toolsEnabled: toolsEnabled,
                          page: pageNumber, pages: pageCount, chapterLeft: engine == .foliate ? chapterPagesLeft : nil,
                          bookmarked: isBookmarked, menuOpen: menuOpen)
    }

    // MARK: bookmarks

    /// The place a bookmark is made at: the start of the page on screen
    /// (a CFI point), or `page:N` for PDF and comics.
    public var currentLocator: String? {
        switch engine {
        case .foliate?: currentCFI.map(Locator.cfiStart)
        case .pdf?: pdfPage.map(Locator.page)
        case .comic?: comic?.paging.locator
        case nil: nil
        }
    }

    /// The page on screen holds a bookmark (the ribbon at the top right).
    public var isBookmarked: Bool {
        switch engine {
        case .foliate?: !marksOnPage.isEmpty
        case .comic?: comic.map { c in c.paging.shown.contains { bookmarks.contains(Locator.page($0 + 1)) } } ?? false
        default: currentLocator.map(bookmarks.contains) ?? false
        }
    }

    /// «Добавить закладку» / «Убрать закладку». Removing takes every
    /// bookmark on the page (a smaller font can put two on one page), like Books.
    public func toggleBookmark() {
        menuOpen = false
        if isBookmarked {
            let gone: Set<String>
            switch engine {
            case .foliate?: gone = Set(marksOnPage)
            case .comic?: gone = Set(comic?.paging.shown.map { Locator.page($0 + 1) } ?? [])
            default: gone = Set(currentLocator.map { [$0] } ?? [])
            }
            for a in annotations where a.kind == .bookmark && gone.contains(a.locator) { write(a.tombstone(at: services.now())) }
            marksOnPage = []
        } else if let locator = currentLocator {
            let label: String
            switch engine {
            case .foliate?: label = chapter.isEmpty ? title : chapter
            default: label = Locator.parsePage(locator).map(L10n.pageAria) ?? title
            }
            write(Annotation(kind: .bookmark, locator: locator, fraction: fraction ?? 0, label: label, createdAt: services.now()))
            if engine == .foliate { marksOnPage = [locator] }
        }
        if engine == .foliate { control?.send(.setBookmarks(bookmarks.locators)) }
    }

    /// A bookmark in «Содержание»: go there.
    public func go(toBookmark mark: ReaderBookmark) {
        sheet = nil
        switch engine {
        case .foliate?:
            userMoved = true
            control?.send(.goTo(mark.locator))
        case .pdf?:
            if let n = Locator.parsePage(mark.locator) { pdfControl?.go(toPage: n) }
        case .comic?:
            if let n = Locator.parsePage(mark.locator) { comic?.go(to: n - 1) }
        case nil:
            break
        }
    }

    public func removeBookmark(_ mark: ReaderBookmark) {
        for a in annotations where a.kind == .bookmark && a.locator == mark.locator { write(a.tombstone(at: services.now())) }
        marksOnPage.removeAll { $0 == mark.locator }
        if engine == .foliate { control?.send(.setBookmarks(bookmarks.locators)) }
    }

    // MARK: highlights and notes

    /// «Выделить» in a colour: the selection becomes a highlight, or the tapped one changes colour.
    public func highlight(_ color: Annotation.Color) {
        switch textMenu {
        case .selection(let sel)?:
            write(Annotation(kind: .highlight, locator: sel.cfi, fraction: fraction ?? 0, label: chapter, excerpt: sel.text,
                             color: color, createdAt: services.now()))
            control?.send(.clearSelection)
        case .highlight(let a, _)?:
            write(a.edited(color: color, at: services.now()))
        case nil:
            return
        }
        textMenu = nil
        sendAnnotations()
    }

    /// «Заметка» from the menu over the text.
    public func noteFromMenu() {
        switch textMenu {
        case .selection(let sel)?: noteDraft = .selection(sel)
        case .highlight(let a, _)?: noteDraft = .annotation(a)
        case nil: return
        }
        textMenu = nil
        sheet = .note
    }

    /// «Изменить заметку» in the list.
    public func editNote(_ a: Annotation) {
        noteDraft = .annotation(a)
        sheet = .note
    }

    /// The note sheet's «Сохранить»: an empty note leaves a highlight.
    public func saveNote(_ text: String, color: Annotation.Color) {
        let note = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let kind: Annotation.Kind = note.isEmpty ? .highlight : .note
        switch noteDraft {
        case .annotation(let a)?:
            write(a.edited(note: note, color: color, kind: kind, at: services.now()))
        case .selection(let sel)?:
            write(Annotation(kind: kind, locator: sel.cfi, fraction: fraction ?? 0, label: chapter, excerpt: sel.text, note: note,
                             color: color, createdAt: services.now()))
            control?.send(.clearSelection)
        case nil:
            break
        }
        noteDraft = nil
        sheet = nil
        sendAnnotations()
    }

    /// The note sheet closed without saving.
    public func cancelNote() {
        if case .selection? = noteDraft { control?.send(.clearSelection) }
        noteDraft = nil
        if sheet == .note { sheet = nil }
    }

    /// «Убрать выделение» (the tapped highlight), or a delete in the list.
    public func removeAnnotation(_ a: Annotation) {
        write(a.tombstone(at: services.now()))
        if case .highlight(let h, _)? = textMenu, h.id == a.id { textMenu = nil }
        sendAnnotations()
    }

    /// The menu over the text goes away (its selection too).
    public func dismissTextMenu() {
        if case .selection? = textMenu { control?.send(.clearSelection) }
        textMenu = nil
    }

    /// A highlight in the list: go there.
    public func go(toAnnotation a: Annotation) {
        sheet = nil
        guard engine == .foliate else { return }
        userMoved = true
        control?.send(.goTo(a.locator))
    }

    // MARK: scrubber

    /// Where the scrubber's thumb sits: by page when the pages are known (so
    /// «1 из 1» is at the start, not at foliate's end-of-page fraction).
    public var scrubberFraction: Double {
        if let page = pageNumber, let pages = pageCount, pages > 0 {
            return pages > 1 ? Double(page - 1) / Double(pages - 1) : 0
        }
        return fraction ?? 0
    }

    /// The progress scale was let go at `fraction` (0…1): the book jumps there.
    public func scrub(to fraction: Double) {
        let f = min(1, max(0, fraction))
        showChrome()
        switch engine {
        case .foliate?:
            userMoved = true
            control?.send(.goToFraction(f))
        case .pdf?:
            guard let total = pdfTotal, total > 0 else { return }
            pdfControl?.go(toPage: Int((f * Double(total - 1)).rounded()) + 1)
        case .comic?:
            guard let c = comic, c.paging.count > 0 else { return }
            c.go(to: Int((f * Double(c.paging.count - 1)).rounded()))
        case nil:
            break
        }
    }

    /// The page label a scrubber position stands for while it is dragged.
    public func scrubLabel(_ fraction: Double) -> String {
        let f = min(1, max(0, fraction))
        switch engine {
        case .pdf?:
            guard let total = pdfTotal, total > 0 else { return ReaderChromeState.percentText(f) }
            return L10n.pageCount(Int((f * Double(total - 1)).rounded()) + 1, total)
        default:
            if let pages = pageCount, pages > 0 {
                return L10n.pageCount(max(1, Int((f * Double(pages)).rounded(.up))), pages)
            }
            return ReaderChromeState.percentText(f)
        }
    }

    /// The reading file's format (EPUB, FB2…), upper-case; the first file's
    /// when the server chose none.
    public var format: String {
        guard let book else { return "" }
        let file = book.files.first { $0.id == book.readFileId } ?? (book.readFileId == 0 ? book.files.first : nil)
        return (file?.format ?? "").uppercased()
    }

    // MARK: open

    /// Loads the book and picks its reader. Foliate opens it when the bundle
    /// says `ready`; a PDF is read whole for PDFKit; a comic volume loads its
    /// page list and is ready at once.
    public func load() async {
        status = .loading
        canRetry = false
        do {
            let b = try await services.loadBook()
            book = b
            await loadAnnotations()
            if b.kind == "comic_volume" {
                engine = .comic
                failureTitle = L10n.volumeOpenFailed
                await openComic(b)
            } else if b.kind == "book" && b.readFileId > 0 && Self.formats.contains(format) {
                engine = .foliate
            } else if b.kind == "book" && b.readFileId > 0 && format == "PDF" {
                engine = .pdf
                failureTitle = L10n.documentOpenFailed
                await openPDF(b)
            } else if b.kind == "book" && Self.unsupportedFormats.contains(format) {
                status = .unsupported(Unsupported(title: L10n.formatNotSupported, text: format))
            } else {
                status = .unsupported(Unsupported(title: L10n.bookNotHere, text: L10n.bookNotHereHint))
            }
        } catch {
            services.consume(error)
            canRetry = true
            status = .failed(Self.message(for: error))
        }
    }

    /// «Повторить» on the failure screen. The load is kept so that closing
    /// the reader cancels it (the first load is the screen's `.task`).
    public func retry() {
        retryTask?.cancel()
        retryTask = Task { await load() }
    }

    @ObservationIgnored private var retryTask: Task<Void, Never>?

    // MARK: PDF

    private func openPDF(_ b: BookDetail) async {
        pdfFile?.discard()
        pdfFile = nil
        downloadProgress = 0
        do {
            let file = try await services.source.file(fileId: b.readFileId) { [weak self] p in
                Task { @MainActor in
                    guard let self, self.downloadProgress != nil else { return }
                    self.downloadProgress = p
                }
            }
            downloadProgress = nil
            // closed while it downloaded: nobody reads it
            guard !closed else {
                file.discard()
                return
            }
            pdfFile = file
        } catch {
            downloadProgress = nil
            guard !closed, !(error is CancellationError) else { return }
            services.consume(error)
            canRetry = true
            status = .failed(Self.message(for: error))
        }
    }

    /// The page a document opens at: the saved `page:N`, clamped (web PdfReader).
    public func pdfStartPage(total: Int) -> Int {
        let saved = book?.progress?.locator.flatMap(Locator.parsePage) ?? 1
        return min(max(1, saved), max(1, total))
    }

    /// PDFKit opened the document: its outline is the «Содержание».
    public func pdfOpened(total: Int) {
        guard engine == .pdf, status == .loading else { return }
        pdfTotal = total
        toc = pdfControl?.outline() ?? []
        status = .ready
        scheduleHide()
    }

    /// The PDF page on screen (1-based) and the document's pages.
    @ObservationIgnored private var pdfTotal: Int?
    public private(set) var pdfPage: Int?

    /// PDFKit could not open the bytes.
    public func pdfFailed() {
        guard engine == .pdf else { return }
        canRetry = false
        status = .failed(L10n.pdfBroken)
    }

    /// The page on screen (after the saved page was restored): the first
    /// report is where the document opened; a later different page or the
    /// end of the document is the reader moving.
    public func pdfShown(page: Int, total: Int, atEnd: Bool) {
        guard total > 0 else { return }
        chapter = L10n.pageOf(page, total)
        pdfPage = page
        pdfTotal = total
        pageNumber = page
        pageCount = total
        let position = ReadingPosition(locator: Locator.page(page), fraction: Locator.pdfFraction(page: page, total: total, atEnd: atEnd))
        if !hasMoved {
            if openedAt == nil || (openedAt == position.locator && fraction == position.fraction) {
                openedAt = position.locator
                fraction = position.fraction
                policy.opened(position)
                return
            }
            hasMoved = true
        }
        fraction = position.fraction
        moved(position)
    }

    // MARK: comics

    private func openComic(_ b: BookDetail) async {
        guard b.readFileId > 0 else {
            status = .failed(L10n.volumeNoFile)
            return
        }
        do {
            let pages = try await services.source.comicPages(fileId: b.readFileId)
            guard pages.count > 0 else {
                status = .failed(L10n.volumeNoPages)
                return
            }
            let model = ComicReaderModel(book: b, pages: pages, source: services.source, defaults: services.defaults)
            model.onTurn = { [weak self] in self?.hideChrome() }
            model.onError = { [weak self] error in self?.services.consume(error) }
            model.onMove = { [weak self] position in
                guard let self else { return }
                self.fraction = position.fraction
                self.hasMoved = true
                self.moved(position)
            }
            comic = model
            let opened = ReadingPosition(locator: model.paging.locator, fraction: model.paging.fraction)
            policy.opened(opened)
            fraction = opened.fraction
            status = .ready
            scheduleHide()
        } catch {
            services.consume(error)
            if case .notFound? = error as? APIError {
                // removed, or hidden for this profile: «Повторить» cannot help
                failureTitle = L10n.volumeGone
                status = .failed(L10n.volumeGoneText)
            } else {
                canRetry = true
                status = .failed(Self.comicMessage(for: error))
            }
        }
    }

    /// «Следующий том ›»: the position is saved, then the next volume opens.
    public func openNextVolume() {
        guard let next = book?.nextId, next > 0 else { return }
        flushProgress()
        services.perform(.read(bookId: next))
    }

    /// A book read failed in the scheme handler (the bundle reports an error next).
    public func bookFailed(_ error: Error) {
        bookError = error
        services.consume(error)
    }

    public func handle(_ message: ReaderMessage) {
        switch message {
        case .ready:
            guard let book, engine == .foliate else { return }
            // the first open goes to the saved position; a reopen (the web
            // content process died and the page reloaded) to where the reader is now
            let saved = book.progress?.locator.flatMap { $0.isEmpty ? nil : $0 }
            // the (re)opened page settles from scratch: its first relocates
            // are the opening again, not a move away from the earlier page
            openedAt = nil
            sawPage = false
            userMoved = false
            let req = ReaderOpenRequest(url: ReaderSchemeHandler.bookURL(fileId: book.readFileId).absoluteString, format: format,
                                        locator: policy.current?.locator ?? saved, prefs: renderedPrefs)
            control?.send(.open(req))
            if !annotations.isEmpty { sendAnnotations() }
        case let .relocate(cfi, fraction, chapter, info):
            currentCFI = cfi
            pageNumber = info.page
            pageCount = info.pages
            chapterPagesLeft = info.chapterLeft
            marksOnPage = info.marks
            relocated(ReadingPosition(locator: cfi, fraction: fraction), chapter: chapter)
        case .marks(let marks):
            marksOnPage = marks
        case .selection(let sel):
            if let sel {
                textMenu = .selection(sel)
                showChrome()
            } else if case .selection? = textMenu {
                textMenu = nil
            }
        case let .highlightTap(id, locator, rect):
            if let a = highlights.first(where: { $0.id == id }) ?? highlights.last(where: { $0.locator == locator }) {
                textMenu = .highlight(a, rect)
            }
        case .toc(let items):
            toc = items
        case let .search(hits, done):
            guard searchState == .busy else { return }
            searchResults += hits
            if done { searchState = .done(query: lastQuery) }
        case .tap(let zone):
            if textMenu != nil {
                // a tap off the menu over the text closes it (the bundle may have turned the page)
                dismissTextMenu()
                if zone != .center { userMoved = true }
                return
            }
            if menuOpen {
                // a tap anywhere closes the menu (the bundle may have turned the page)
                menuOpen = false
                if zone != .center { userMoved = true }
            } else if zone == .center {
                chromeVisible ? hideChrome() : showChrome()
            } else {
                // the bundle turned the page
                userMoved = true
                hideChrome()
            }
        case .error(let text):
            log.error("reader: \(text, privacy: .public)")
            status = .failed(bookError.map { Self.message(for: $0) } ?? L10n.bookBroken)
        }
    }

    private func relocated(_ position: ReadingPosition, chapter: String) {
        self.chapter = chapter
        fraction = position.fraction
        if status == .loading {
            status = .ready
            scheduleHide()
        }
        let start = Locator.cfiStart(position.locator)
        if !hasMoved {
            // the opening position settles (a coarse point first, then the page),
            // and a re-layout (prefs, rotation) re-anchors at the same start:
            // neither is a move. A page the user turned, or swiped to, is.
            // The precision tolerance holds only while foliate still reports a
            // coarse point; once it reported a page (a range), the start must
            // match exactly, or a swipe to a page that begins inside the
            // opening page's first element would pass for settling.
            let settling = openedAt.map { sawPage ? $0 == start : Locator.samePlace($0, start) } ?? true
            if settling && !userMoved {
                if Locator.isRange(position.locator) { sawPage = true }
                openedAt = start
                policy.opened(position)
                return
            }
            hasMoved = true
        }
        moved(position)
    }

    /// A position the reader moved to: saved 2 s after the last move.
    private func moved(_ position: ReadingPosition) {
        policy.moved(position, now: services.now())
        debounceTask?.cancel()
        let delay = services.debounce
        debounceTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            // the policy's clock may lag the sleep by a hair: save what is pending
            if let due = self.policy.due(now: self.services.now()) ?? self.policy.flush(now: self.services.now()) {
                self.save(due)
            }
        }
    }

    /// The local queue first (at once), then the server. Flushes are not
    /// chained: ProgressSync joins a running flush and sends what was
    /// recorded meanwhile, so a hung request never holds back a newer
    /// position, the close position included.
    private func save(_ position: ReadingPosition) {
        let at = services.now()
        let record = services.record
        let send = services.send
        let recorded = Task { await record(position, at) }
        recordTask = recorded
        saveTask = Task { [weak self] in
            await recorded.value
            let ok = await send()
            guard let self else { return }
            // offline the position is in the local queue: saved, not failed
            self.saved(ok: ok || self.services.offline())
        }
    }

    private func saved(ok: Bool) {
        switch policy.saved(ok: ok) {
        case .saveFailed?:
            saveNote = L10n.positionNotSaved
            showChrome()
        case .saveRecovered?:
            saveNote = nil
            scheduleHide()
        case nil:
            break
        }
    }

    /// Background or close: a pending move is saved at once.
    public func flushProgress() {
        debounceTask?.cancel()
        if let p = policy.flush(now: services.now()) { save(p) }
    }

    // MARK: commands

    public func next() {
        switch engine {
        case .comic?: comic?.turn(by: 1)
        case .pdf?: pdfTurn { $0.next() }
        default: turn(.next)
        }
    }

    public func previous() {
        switch engine {
        case .comic?: comic?.turn(by: -1)
        case .pdf?: pdfTurn { $0.previous() }
        default: turn(.prev)
        }
    }

    private func turn(_ call: ReaderCall) {
        userMoved = true
        hideChrome()
        control?.send(call)
    }

    private func pdfTurn(_ action: (PDFControl) -> Void) {
        hideChrome()
        if let pdfControl { action(pdfControl) }
    }

    /// A TOC entry (a PDF's: `page:N`).
    public func go(to href: String) {
        sheet = nil
        if engine == .pdf {
            if let n = Locator.parsePage(href) { pdfControl?.go(toPage: n) }
            return
        }
        userMoved = true
        control?.send(.goTo(href))
    }

    public func togglePlay() { next() }

    /// ←/→: a manga's ← goes forward.
    public func step(_ direction: Int) {
        if engine == .comic {
            comic?.arrow(direction)
            return
        }
        direction > 0 ? next() : previous()
    }

    /// «‹ Книги» and ⌘W: saves a pending move, then closes (a temporary
    /// PDF copy is deleted).
    public func close() {
        closed = true
        retryTask?.cancel()
        comic?.close()
        pdfFile?.discard()
        flushProgress()
        hideTask?.cancel()
        if searchState == .busy { control?.send(.search("")) }
        onClose()
    }

    // MARK: search

    @ObservationIgnored private var lastQuery = ""

    public func search(_ query: String) {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        lastQuery = q
        searchResults = []
        searchState = .busy
        if engine == .pdf {
            pdfControl?.search(q) { [weak self] hits, done in
                guard let self, self.searchState == .busy, self.lastQuery == q else { return }
                self.searchResults += hits
                if done { self.searchState = .done(query: q) }
            }
            return
        }
        control?.send(.search(q))
    }

    /// A hit: go there (the highlight stays, as on the web).
    public func pick(_ hit: ReaderSearchHit) {
        if engine == .pdf {
            let index = searchResults.firstIndex(of: hit)
            searchPicked = true
            searchState = .idle
            sheet = nil
            if let index { pdfControl?.showHit(index) }
            return
        }
        userMoved = true
        searchPicked = true
        searchState = .idle
        sheet = nil
        control?.send(.goTo(hit.cfi))
    }

    /// «Закрыть» on the search sheet.
    public func closeSearch() {
        if sheet == .search { sheet = nil } else { searchClosed() }
    }

    /// The search sheet went away (closed or swiped down): without a pick
    /// the search stops and the highlights go.
    private func searchClosed() {
        if !searchPicked {
            if engine == .pdf { pdfControl?.clearSearch() } else { control?.send(.search("")) }
        }
        searchPicked = false
        searchState = .idle
        searchResults = []
    }

    @ObservationIgnored private var searchPicked = false

    // MARK: panels

    public func showChrome() {
        chromeVisible = true
        scheduleHide()
    }

    /// Esc (or the VoiceOver escape): the menu closes first; false when
    /// there is nothing inside the reader to close.
    public func escape() -> Bool {
        guard menuOpen else { return false }
        menuOpen = false
        return true
    }

    /// A tap in the middle of the page.
    public func toggleChrome() {
        if menuOpen {
            menuOpen = false
            return
        }
        chromeVisible ? hideChrome() : showChrome()
    }

    public func hideChrome() {
        guard sheet == nil, !menuOpen, !keepsChrome, !scrubberHeld, saveNote == nil, status == .ready else { return }
        hideTask?.cancel()
        chromeVisible = false
    }

    /// The panels hide after a while unless a sheet, a note or a non-ready book keeps them.
    private func scheduleHide() {
        hideTask?.cancel()
        let delay = services.chromeDelay
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            self.hideChrome()
        }
    }

    // MARK: helpers

    /// A comic volume that failed to open: the server's words, or «Не удалось открыть том».
    static func comicMessage(for error: Error) -> String {
        switch error as? APIError {
        case .offline?: L10n.offline
        case let e?: e.message ?? L10n.volumeOpenFailed
        case nil: L10n.volumeOpenFailed
        }
    }

    static func message(for error: Error) -> String {
        switch error as? APIError {
        case .offline?: L10n.offline
        case .notFound?: L10n.bookNotFound
        case let e?: e.message ?? L10n.bookLoadFailed
        case nil: L10n.bookLoadFailed
        }
    }
}
