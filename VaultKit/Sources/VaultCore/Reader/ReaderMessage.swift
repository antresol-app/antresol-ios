import Foundation

// The protocol between the app and the reader bundle (mirrors
// web/src/reader/native/protocol.ts: change both together).

/// A table of contents entry, flat with its depth.
public struct ReaderTocEntry: Codable, Sendable, Hashable {
    public var label: String
    public var href: String
    public var depth: Int

    public init(label: String, href: String, depth: Int) {
        self.label = label
        self.href = href
        self.depth = depth
    }
}

/// A search hit: where it is and the text around it.
public struct ReaderSearchHit: Codable, Sendable, Hashable {
    public struct Excerpt: Codable, Sendable, Hashable {
        public var pre: String
        public var match: String
        public var post: String

        public init(pre: String, match: String, post: String) {
            self.pre = pre
            self.match = match
            self.post = post
        }
    }

    public var cfi: String
    public var excerpt: Excerpt

    public init(cfi: String, excerpt: Excerpt) {
        self.cfi = cfi
        self.excerpt = excerpt
    }
}

/// Where a tap landed: the edges turn the page (the bundle already
/// did), the middle shows or hides the panels.
public enum ReaderTapZone: String, Codable, Sendable {
    case left, center, right
}

/// The page on screen in screen pages (1-based, of the book's estimated
/// `pages`; the bundle's screenPages.ts), the pages left in its chapter,
/// and the bookmarks on it.
public struct ReaderPageInfo: Sendable, Equatable {
    public var page: Int?
    public var pages: Int?
    /// The pages after this one in the chapter (its section), 0 on its last page.
    public var chapterLeft: Int?
    /// The bookmarks (CFI points) inside the page.
    public var marks: [String]

    public init(page: Int? = nil, pages: Int? = nil, chapterLeft: Int? = nil, marks: [String] = []) {
        self.page = page
        self.pages = pages
        self.chapterLeft = chapterLeft
        self.marks = marks
    }
}

/// A rectangle in the web view's coordinates.
public struct ReaderRect: Codable, Sendable, Hashable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

/// Selected text: its CFI range, the text and where it is.
public struct ReaderSelection: Sendable, Hashable {
    public var cfi: String
    public var text: String
    public var rect: ReaderRect

    public init(cfi: String, text: String, rect: ReaderRect) {
        self.cfi = cfi
        self.text = text
        self.rect = rect
    }
}

/// A highlight or note drawn by the bundle (`vault.setHighlights`), by annotation id.
public struct ReaderHighlight: Codable, Sendable, Hashable {
    public var id: String
    public var locator: String
    public var color: String
    public var note: Bool

    public init(id: String, locator: String, color: String, note: Bool) {
        self.id = id
        self.locator = locator
        self.color = color
        self.note = note
    }
}

/// A message from the bundle (`webkit.messageHandlers.vault.postMessage`).
public enum ReaderMessage: Sendable, Equatable {
    /// `window.vault` is ready for `open`.
    case ready
    case relocate(cfi: String, fraction: Double, chapter: String, info: ReaderPageInfo = .init())
    /// The bookmarks on the page on screen (after `setBookmarks`).
    case marks([String])
    case toc([ReaderTocEntry])
    /// A batch of hits; `done` on the last one.
    case search([ReaderSearchHit], done: Bool)
    case tap(ReaderTapZone)
    /// Text was selected; nil when the selection went away.
    case selection(ReaderSelection?)
    /// A highlight was tapped (its annotation id, locator and where it is).
    case highlightTap(id: String, locator: String, rect: ReaderRect)
    /// The book could not be opened (a technical message, for the log).
    case error(String)

    private struct Wire: Decodable {
        var type: String
        var cfi: String?
        var fraction: Double?
        var chapter: String?
        var items: [ReaderTocEntry]?
        var results: [ReaderSearchHit]?
        var done: Bool?
        var zone: ReaderTapZone?
        var message: String?
        var page: Int?
        var pages: Int?
        var chapterLeft: Int?
        var marks: [String]?
        var text: String?
        var rect: ReaderRect?
        var locator: String?
        var id: String?
    }

    public struct Malformed: Error, Sendable {}

    /// Decodes a WKScriptMessage body (a dictionary of JSON values).
    public init(body: Any) throws {
        guard JSONSerialization.isValidJSONObject(body) else { throw Malformed() }
        try self.init(json: try JSONSerialization.data(withJSONObject: body))
    }

    public init(json: Data) throws {
        let w = try JSONDecoder().decode(Wire.self, from: json)
        switch w.type {
        case "ready":
            self = .ready
        case "relocate":
            guard let cfi = w.cfi else { throw Malformed() }
            let info = ReaderPageInfo(page: w.page, pages: w.pages.flatMap { $0 > 0 ? $0 : nil },
                                      chapterLeft: w.chapterLeft.flatMap { $0 >= 0 ? $0 : nil }, marks: w.marks ?? [])
            self = .relocate(cfi: cfi, fraction: w.fraction ?? 0, chapter: w.chapter ?? "", info: info)
        case "marks":
            self = .marks(w.marks ?? [])
        case "toc":
            self = .toc(w.items ?? [])
        case "search":
            self = .search(w.results ?? [], done: w.done ?? true)
        case "tap":
            guard let zone = w.zone else { throw Malformed() }
            self = .tap(zone)
        case "selection":
            guard let cfi = w.cfi, !cfi.isEmpty, let rect = w.rect else {
                self = .selection(nil)
                return
            }
            self = .selection(ReaderSelection(cfi: cfi, text: w.text ?? "", rect: rect))
        case "highlightTap":
            guard let locator = w.locator, let rect = w.rect else { throw Malformed() }
            self = .highlightTap(id: w.id ?? locator, locator: locator, rect: rect)
        case "error":
            self = .error(w.message ?? "")
        default:
            throw Malformed()
        }
    }
}

/// `vault.open(...)`'s argument.
public struct ReaderOpenRequest: Codable, Sendable, Hashable {
    /// `vault-reader://app/book/<fileId>`.
    public var url: String
    /// EPUB, FB2, MOBI or AZW3.
    public var format: String
    /// The saved position (a CFI), nil to start at the beginning.
    public var locator: String?
    public var prefs: ReaderPrefs

    public init(url: String, format: String, locator: String?, prefs: ReaderPrefs) {
        self.url = url
        self.format = format
        self.locator = locator
        self.prefs = prefs
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(url, forKey: .url)
        try c.encode(format, forKey: .format)
        try c.encode(locator, forKey: .locator) // null, not missing
        try c.encode(prefs, forKey: .prefs)
    }
}

/// A call into the bundle's `window.vault`.
public enum ReaderCall: Sendable, Hashable {
    case open(ReaderOpenRequest)
    case setPrefs(ReaderPrefs)
    case next
    case prev
    /// A TOC href or a CFI.
    case goTo(String)
    /// An empty query clears the highlights.
    case search(String)
    /// The scrubber: 0…1 of the book.
    case goToFraction(Double)
    /// The book's bookmarks (CFI points).
    case setBookmarks([String])
    /// The book's highlights and notes.
    case setHighlights([ReaderHighlight])
    /// Drops the text selection.
    case clearSelection

    /// The JavaScript body for `callAsyncJavaScript` (the argument is `arg`).
    public var script: String {
        switch self {
        case .open: "vault.open(arg)"
        case .setPrefs: "vault.setPrefs(arg)"
        case .next: "vault.next()"
        case .prev: "vault.prev()"
        case .goTo: "vault.goTo(arg)"
        case .search: "vault.search(arg)"
        case .goToFraction: "vault.goToFraction(arg)"
        case .setBookmarks: "vault.setBookmarks(arg)"
        case .setHighlights: "vault.setHighlights(arg)"
        case .clearSelection: "vault.clearSelection()"
        }
    }

    /// `arg` as JSON values (Foundation objects), nil without one.
    public var argument: Any? {
        switch self {
        case .open(let req): Self.jsonObject(req)
        case .setPrefs(let p): Self.jsonObject(p)
        case .goTo(let s), .search(let s): s
        case .goToFraction(let f): f
        case .setBookmarks(let marks): marks
        case .setHighlights(let list): Self.jsonObject(list)
        case .next, .prev, .clearSelection: nil
        }
    }

    private static func jsonObject<T: Encodable>(_ value: T) -> Any? {
        guard let data = try? JSONEncoder().encode(value) else { return nil }
        return try? JSONSerialization.jsonObject(with: data)
    }
}

/// Sends calls to the reader bundle (the web view, or a test fake).
@MainActor
public protocol ReaderControl: AnyObject {
    func send(_ call: ReaderCall)
}
