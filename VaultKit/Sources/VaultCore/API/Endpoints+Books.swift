import Foundation

extension APIClient {
    /// `GET /api/books/{id}`: a book, an audiobook, a comic series or a volume.
    public func book(id: Int64) async throws -> BookDetail {
        try await get("/api/books/\(id)")
    }

    /// `GET /api/books/{id}/transcript`: an audiobook's speech with its times.
    public func transcript(bookId: Int64) async throws -> Transcript {
        try await get("/api/books/\(bookId)/transcript")
    }

    /// `GET /api/books/home`: the shelves of «Книги», only the cards the app
    /// can open, each once (`BooksHome.openable`).
    public func booksHome() async throws -> BooksHome {
        let home: BooksHome = try await get("/api/books/home")
        return home.openable
    }

    /// `GET /api/books?kind&sort&limit&offset` (`kind` = book | audiobook | comic).
    public func books(kind: String, sort: BookSort = .added, limit: Int = 100, offset: Int = 0) async throws -> BooksPage {
        var query = [URLQueryItem(name: "kind", value: kind), URLQueryItem(name: "sort", value: sort.rawValue),
                     URLQueryItem(name: "limit", value: String(limit))]
        if offset > 0 { query.append(URLQueryItem(name: "offset", value: String(offset))) }
        return try await get("/api/books", query: query)
    }
}
