import Foundation

extension APIClient {
    /// `GET /api/comics/{fileId}/pages`: a volume's page count, direction and page sizes.
    public func comicPages(fileId: Int64) async throws -> ComicPages {
        try await get("/api/comics/\(fileId)/pages")
    }

    /// `/api/comics/{fileId}/page/{n}` (0-based): one page's image.
    public func comicPageURL(fileId: Int64, n: Int) async -> URL {
        await url("/api/comics/\(fileId)/page/\(n)")
    }
}
