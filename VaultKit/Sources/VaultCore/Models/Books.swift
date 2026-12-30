import Foundation

// The books shapes of the API (internal/api/books_handlers.go): the page of
// a book, an audiobook, a comic series or a volume.

public struct BookSeries: Codable, Sendable, Hashable {
    public var name: String
    public var index: Double

    public init(name: String, index: Double) {
        self.name = name
        self.index = index
    }
}

/// A file of a book (EPUB, FB2, PDF, CBZ) or a part of an audiobook.
public struct BookFile: Codable, Sendable, Hashable, Identifiable {
    public var id: Int64
    /// «EPUB», «M4B», «MP3»…
    public var format: String
    public var size: Int64
    /// Audiobook parts; 0 when unknown.
    public var durationMs: Int64

    public init(id: Int64, format: String, size: Int64, durationMs: Int64 = 0) {
        self.id = id
        self.format = format
        self.size = size
        self.durationMs = durationMs
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int64.self, forKey: .id)
        format = try c.decodeIfPresent(String.self, forKey: .format) ?? ""
        size = try c.decodeIfPresent(Int64.self, forKey: .size) ?? 0
        durationMs = try c.decodeIfPresent(Int64.self, forKey: .durationMs) ?? 0
    }
}

public struct BookProgress: Codable, Sendable, Hashable {
    public var fraction: Double
    /// A reader's position (EPUB CFI…); nil for audiobooks.
    public var locator: String?
    public var positionMs: Int64
    public var durationMs: Int64
    public var finished: Bool

    public init(fraction: Double, locator: String? = nil, positionMs: Int64 = 0, durationMs: Int64 = 0, finished: Bool = false) {
        self.fraction = fraction
        self.locator = locator
        self.positionMs = positionMs
        self.durationMs = durationMs
        self.finished = finished
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        fraction = try c.decodeIfPresent(Double.self, forKey: .fraction) ?? 0
        locator = try c.text(.locator)
        positionMs = try c.decodeIfPresent(Int64.self, forKey: .positionMs) ?? 0
        durationMs = try c.decodeIfPresent(Int64.self, forKey: .durationMs) ?? 0
        finished = try c.decodeIfPresent(Bool.self, forKey: .finished) ?? false
    }
}

/// An audiobook chapter; `startMs`/`endMs` are from the start of the book.
public struct BookChapter: Codable, Sendable, Hashable {
    public var idx: Int
    public var title: String
    public var fileId: Int64
    public var startMs: Int64
    public var endMs: Int64

    public init(idx: Int, title: String, fileId: Int64, startMs: Int64, endMs: Int64) {
        self.idx = idx
        self.title = title
        self.fileId = fileId
        self.startMs = startMs
        self.endMs = endMs
    }
}

/// A comic volume of a series (a Card plus the volume fields).
@dynamicMemberLookup
public struct VolumeCard: Codable, Sendable, Hashable, Identifiable {
    public var card: Card
    public var pages: Int
    /// "rtl" for manga, "" or "ltr" otherwise.
    public var direction: String
    public var fileId: Int64

    public var id: Int64 { card.id }

    public init(card: Card, pages: Int = 0, direction: String = "", fileId: Int64 = 0) {
        self.card = card
        self.pages = pages
        self.direction = direction
        self.fileId = fileId
    }

    public subscript<T>(dynamicMember keyPath: WritableKeyPath<Card, T>) -> T {
        get { card[keyPath: keyPath] }
        set { card[keyPath: keyPath] = newValue }
    }

    private enum CodingKeys: String, CodingKey { case pages, direction, fileId }

    public init(from decoder: Decoder) throws {
        card = try Card(from: decoder)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        pages = try c.decodeIfPresent(Int.self, forKey: .pages) ?? 0
        direction = try c.decodeIfPresent(String.self, forKey: .direction) ?? ""
        fileId = try c.decodeIfPresent(Int64.self, forKey: .fileId) ?? 0
    }

    public func encode(to encoder: Encoder) throws {
        try card.encode(to: encoder)
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(pages, forKey: .pages)
        try c.encode(direction, forKey: .direction)
        try c.encode(fileId, forKey: .fileId)
    }
}

/// `GET /api/books/{id}`.
public struct BookDetail: Codable, Sendable, Hashable {
    public var card: Card
    /// book, audiobook, comic, comic_volume.
    public var kind: String
    public var authors: [String]
    public var narrator: String
    public var series: BookSeries?
    public var description: String
    public var year: Int
    public var lang: String
    public var files: [BookFile]
    public var seriesId: Int64
    public var nextId: Int64
    /// The file the reader opens.
    public var readFileId: Int64
    public var progress: BookProgress?
    /// «Хочу прочитать».
    public var want: Bool
    /// Audiobooks: the whole book.
    public var durationMs: Int64
    public var chapters: [BookChapter]
    public var volumes: [VolumeCard]
    public var direction: String
    /// Audiobooks: the chapters were made by the server from the transcript.
    public var chaptersAuto: Bool = false
    /// Audiobooks: "" (none), "pending", "ready" or "failed".
    public var transcript: String = ""

    public init(card: Card, kind: String, authors: [String] = [], narrator: String = "", series: BookSeries? = nil,
                description: String = "", year: Int = 0, lang: String = "", files: [BookFile] = [], seriesId: Int64 = 0,
                nextId: Int64 = 0, readFileId: Int64 = 0, progress: BookProgress? = nil, want: Bool = false, durationMs: Int64 = 0,
                chapters: [BookChapter] = [], volumes: [VolumeCard] = [], direction: String = "") {
        self.card = card
        self.kind = kind
        self.authors = authors
        self.narrator = narrator
        self.series = series
        self.description = description
        self.year = year
        self.lang = lang
        self.files = files
        self.seriesId = seriesId
        self.nextId = nextId
        self.readFileId = readFileId
        self.progress = progress
        self.want = want
        self.durationMs = durationMs
        self.chapters = chapters
        self.volumes = volumes
        self.direction = direction
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        card = try c.decode(Card.self, forKey: .card)
        kind = try c.decodeIfPresent(String.self, forKey: .kind) ?? card.kind
        authors = try c.list(.authors)
        narrator = try c.decodeIfPresent(String.self, forKey: .narrator) ?? ""
        series = try c.decodeIfPresent(BookSeries.self, forKey: .series)
        description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
        year = try c.decodeIfPresent(Int.self, forKey: .year) ?? 0
        lang = try c.decodeIfPresent(String.self, forKey: .lang) ?? ""
        files = try c.list(.files)
        seriesId = try c.decodeIfPresent(Int64.self, forKey: .seriesId) ?? 0
        nextId = try c.decodeIfPresent(Int64.self, forKey: .nextId) ?? 0
        readFileId = try c.decodeIfPresent(Int64.self, forKey: .readFileId) ?? 0
        progress = try c.decodeIfPresent(BookProgress.self, forKey: .progress)
        want = try c.decodeIfPresent(Bool.self, forKey: .want) ?? false
        durationMs = try c.decodeIfPresent(Int64.self, forKey: .durationMs) ?? 0
        chapters = try c.list(.chapters)
        volumes = try c.list(.volumes)
        direction = try c.decodeIfPresent(String.self, forKey: .direction) ?? ""
        chaptersAuto = try c.decodeIfPresent(Bool.self, forKey: .chaptersAuto) ?? false
        transcript = try c.decodeIfPresent(String.self, forKey: .transcript) ?? ""
    }
}

/// `GET /api/books/home`: «Читаю сейчас», «Хочу прочитать», «Недавно
/// добавленные», «Аудиокниги», «Манга и комиксы», «Прочитано» (empty
/// shelves are left out by the server).
public struct BooksHome: Codable, Sendable, Hashable {
    public var shelves: [Shelf]

    public init(shelves: [Shelf]) {
        self.shelves = shelves
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        shelves = try c.list(.shelves)
    }
    /// What the app shows: `Shelf.openable` shelves.
    public var openable: BooksHome {
        BooksHome(shelves: shelves.openable)
    }
}

/// `GET /api/books?kind`.
public struct BooksPage: Codable, Sendable, Hashable {
    public var items: [Card]
    public var total: Int

    public init(items: [Card], total: Int) {
        self.items = items
        self.total = total
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = try c.list(.items)
        total = try c.decodeIfPresent(Int.self, forKey: .total) ?? items.count
    }
}

/// `sort` of `GET /api/books`.
public enum BookSort: String, Sendable, CaseIterable, Hashable {
    case added, title, author
}

/// A comic page's size in pixels (0 × 0 when the server could not read it).
public struct ComicPageSize: Sendable, Hashable {
    public var width: Int
    public var height: Int

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }

    /// width / height, or nil when unknown.
    public var ratio: Double? {
        width > 0 && height > 0 ? Double(width) / Double(height) : nil
    }
}

/// `GET /api/comics/{fileId}/pages`: `{count, direction, sizes: [[w, h], …]}`.
public struct ComicPages: Codable, Sendable, Hashable {
    public var count: Int
    /// "rtl" or "ltr".
    public var direction: String
    public var sizes: [ComicPageSize]

    public init(count: Int, direction: String, sizes: [ComicPageSize] = []) {
        self.count = count
        self.direction = direction
        self.sizes = sizes
    }

    private enum CodingKeys: String, CodingKey { case count, direction, sizes }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        count = try c.decodeIfPresent(Int.self, forKey: .count) ?? 0
        direction = try c.decodeIfPresent(String.self, forKey: .direction) ?? ""
        let pairs: [[Int]] = try c.list(.sizes)
        sizes = pairs.map { ComicPageSize(width: $0.first ?? 0, height: $0.count > 1 ? $0[1] : 0) }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(count, forKey: .count)
        try c.encode(direction, forKey: .direction)
        try c.encode(sizes.map { [$0.width, $0.height] }, forKey: .sizes)
    }
}
