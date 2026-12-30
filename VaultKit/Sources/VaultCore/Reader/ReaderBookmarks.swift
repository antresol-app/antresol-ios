import Foundation

/// A bookmark: where it is (a CFI point for books, `page:N` for PDF and
/// comics), what to call it and how far into the book.
public struct ReaderBookmark: Codable, Sendable, Hashable, Identifiable {
    public var locator: String
    /// The chapter, or «Страница 12».
    public var label: String
    public var fraction: Double
    public var created: Date

    public var id: String { locator }

    public init(locator: String, label: String, fraction: Double, created: Date) {
        self.locator = locator
        self.label = label
        self.fraction = fraction
        self.created = created
    }
}

/// A book's bookmarks in reading order. They are annotations now, kept by the
/// server; `load` reads what older versions of the app left on the device,
/// JSON under `vault.reader.bookmarks.<scope>.<bookId>`
/// (`AnnotationSync.adoptLocalBookmarks` moves it over).
/// The scope is the server and the profile (`<serverId>.<userId>`): book
/// ids are per server, and a kid profile must not see a parent's marks.
public struct ReaderBookmarks: Sendable, Equatable {
    public private(set) var items: [ReaderBookmark]

    public init(_ items: [ReaderBookmark] = []) {
        self.items = Self.ordered(items)
    }

    public static func key(scope: String, bookId: Int64) -> String { "vault.reader.bookmarks.\(scope).\(bookId)" }

    public static func load(scope: String, bookId: Int64, from defaults: UserDefaults) -> ReaderBookmarks {
        guard let data = defaults.data(forKey: key(scope: scope, bookId: bookId)),
              let items = try? JSONDecoder().decode([ReaderBookmark].self, from: data)
        else { return ReaderBookmarks() }
        return ReaderBookmarks(items)
    }

    public var locators: [String] { items.map(\.locator) }

    public func contains(_ locator: String) -> Bool { items.contains { $0.locator == locator } }

    /// Reading order: by fraction, then by page for `page:N`, then by date.
    private static func ordered(_ items: [ReaderBookmark]) -> [ReaderBookmark] {
        items.sorted { a, b in
            if a.fraction != b.fraction { return a.fraction < b.fraction }
            if let pa = Locator.parsePage(a.locator), let pb = Locator.parsePage(b.locator), pa != pb { return pa < pb }
            return a.created < b.created
        }
    }
}
