import Foundation

/// An audiobook's files on one timeline (web audiobook.ts): positions are
/// milliseconds from the start of the book, chapters carry absolute times.
public struct AudiobookTimeline: Sendable, Hashable {
    public struct Part: Sendable, Hashable {
        public var fileId: Int64
        public var durationMs: Int64
    }

    /// How «Слушать» behaves for the saved position.
    public enum StartAction: Sendable, Hashable {
        /// Nothing heard yet.
        case listen
        /// «Продолжить»: `remainingMs` left.
        case resume(remainingMs: Int64)
        /// Heard to the end: «Начать сначала».
        case restart
    }

    /// A book counts as heard from this share, or this close to its end (the server's rule).
    public static let heardShare = 0.98
    public static let heardTailMs: Int64 = 30_000

    public let parts: [Part]
    public let chapters: [BookChapter]
    /// Where each part starts.
    public let starts: [Int64]

    public init(parts: [(fileId: Int64, durationMs: Int64)], chapters: [BookChapter]) {
        self.parts = parts.map { Part(fileId: $0.fileId, durationMs: max(0, $0.durationMs)) }
        self.chapters = chapters
        var acc: Int64 = 0
        starts = self.parts.map { p in
            defer { acc += p.durationMs }
            return acc
        }
    }

    public init(book: BookDetail) {
        self.init(parts: book.files.map { (fileId: $0.id, durationMs: $0.durationMs) }, chapters: book.chapters)
    }

    public var totalMs: Int64 { parts.reduce(0) { $0 + $1.durationMs } }

    /// A position in the book → the part and the offset inside it (clamped
    /// to the book). Parts without a known duration are skipped, except the last one.
    public func locate(_ absMs: Int64) -> (part: Int, offsetMs: Int64) {
        guard !parts.isEmpty else { return (0, 0) }
        let ms = min(max(0, absMs), totalMs)
        for i in stride(from: parts.count - 1, through: 0, by: -1) {
            if ms >= starts[i], i == parts.count - 1 || parts[i].durationMs > 0 {
                return (i, ms - starts[i])
            }
        }
        return (0, ms)
    }

    public func absolute(part: Int, offsetMs: Int64) -> Int64 {
        guard starts.indices.contains(part) else { return offsetMs }
        return starts[part] + offsetMs
    }

    /// The chapter holding `absMs` (1 ms of slack, like the web); nil without chapters.
    public func chapter(at absMs: Int64) -> BookChapter? {
        chapterIndex(at: absMs).map { chapters[$0] }
    }

    public func chapterIndex(at absMs: Int64) -> Int? {
        guard !chapters.isEmpty else { return nil }
        var index = 0
        for (i, c) in chapters.enumerated() where c.startMs <= absMs + 1 { index = i }
        return index
    }

    /// The saved position → «Слушать», «Продолжить» or «Начать сначала».
    /// A position marked finished far from the end (the old 92 % rule) is
    /// still a place to continue from.
    public func startAction(progress: BookProgress?) -> StartAction {
        guard let p = progress else { return .listen }
        let total = totalMs > 0 ? totalMs : p.durationMs
        guard p.positionMs > 0 else { return p.finished ? .restart : .listen }
        guard total > 0 else { return p.finished ? .restart : .resume(remainingMs: 0) }
        if Double(p.positionMs) >= Double(total) * Self.heardShare || total - p.positionMs <= Self.heardTailMs {
            return .restart
        }
        return .resume(remainingMs: total - p.positionMs)
    }
}
