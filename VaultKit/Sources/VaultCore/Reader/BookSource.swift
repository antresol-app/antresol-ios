import Foundation

/// Where a reader gets a book's bytes: the server, or the copy saved on
/// this device.
public protocol BookSource: Sendable {
    /// The whole reading file (EPUB, FB2, MOBI, AZW3).
    func data(fileId: Int64) async throws -> Data
    /// The whole reading file as a file on disk (a PDF for PDFKit, which
    /// reads it lazily). `progress` gets 0…1 while it downloads.
    func file(fileId: Int64, progress: @escaping @Sendable (Double) -> Void) async throws -> BookFileCopy
    /// A comic volume's page list (`/api/comics/{fileId}/pages`).
    func comicPages(fileId: Int64) async throws -> ComicPages
    /// A comic page, 0-based.
    func comicPage(fileId: Int64, n: Int) async throws -> Data
}

/// A reading file on disk. A temporary copy is the reader's to delete when
/// it closes; a saved copy is not.
public struct BookFileCopy: Sendable, Hashable {
    public var url: URL
    public var temporary: Bool

    public init(url: URL, temporary: Bool) {
        self.url = url
        self.temporary = temporary
    }

    /// Where the reader's temporary copies live (emptied when a new one is made).
    public static var temporaryDirectory: URL {
        FileManager.default.temporaryDirectory.appending(path: "vault-reader", directoryHint: .isDirectory)
    }

    /// A fresh temporary path. Copies a crash left behind (older than a
    /// day) are removed first; a closing reader deletes its own.
    public static func newTemporary(extension ext: String = "pdf", now: Date = Date()) -> URL {
        let dir = temporaryDirectory
        let fm = FileManager.default
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let old = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for url in old {
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? now
            if now.timeIntervalSince(modified) > 86_400 { try? fm.removeItem(at: url) }
        }
        return dir.appending(path: UUID().uuidString + "." + ext)
    }

    /// Deletes the file when it is the reader's own copy.
    public func discard() {
        if temporary { try? FileManager.default.removeItem(at: url) }
    }
}

extension BookSource {
    /// By default the bytes are written to a temporary file.
    public func file(fileId: Int64, progress: @escaping @Sendable (Double) -> Void) async throws -> BookFileCopy {
        let bytes = try await data(fileId: fileId)
        let url = BookFileCopy.newTemporary()
        try bytes.write(to: url)
        progress(1)
        return BookFileCopy(url: url, temporary: true)
    }
}

/// The server: `/api/stream/{fileId}` and `/api/comics/{fileId}/page/{n}`,
/// with the Bearer token (APIClient adds it for the active server only).
public struct ServerBookSource: BookSource {
    public let api: APIClient

    public init(api: APIClient) {
        self.api = api
    }

    public func data(fileId: Int64) async throws -> Data {
        try await api.data(from: await api.url("/api/stream/\(fileId)")).0
    }

    /// Streamed to a temporary file (never whole in memory), with progress.
    public func file(fileId: Int64, progress: @escaping @Sendable (Double) -> Void) async throws -> BookFileCopy {
        let url = BookFileCopy.newTemporary()
        try await api.download(from: await api.url("/api/stream/\(fileId)"), to: url, progress: progress)
        return BookFileCopy(url: url, temporary: true)
    }

    public func comicPages(fileId: Int64) async throws -> ComicPages {
        try await api.comicPages(fileId: fileId)
    }

    public func comicPage(fileId: Int64, n: Int) async throws -> Data {
        try await api.data(from: await api.comicPageURL(fileId: fileId, n: n)).0
    }
}
