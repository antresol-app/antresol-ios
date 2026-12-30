import Foundation
import Synchronization
import Testing
@testable import VaultCore

@Suite struct BooksDecodingTests {
    @Test func decodeBooksHomeAndList() throws {
        let home = try APIClient.decoder.decode(BooksHome.self, from: fixture("books-home"))
        #expect(!home.shelves.isEmpty)
        #expect(home.shelves.allSatisfy { !$0.cards.isEmpty && !$0.title.isEmpty })
        // the server's order (books_handlers.go booksHome); empty shelves are left out
        #expect(home.shelves.map(\.id) == ["reading", "want", "recent", "audiobooks", "comics", "done"])
        let reading = try #require(home.shelves.first { $0.id == "reading" })
        #expect(reading.cards.contains { $0.kind == "comic_volume" && $0.seriesId != nil && $0.progress > 0 })

        let list = try APIClient.decoder.decode(BooksPage.self, from: fixture("books-ebooks"))
        #expect(list.total >= 2)
        #expect(list.items.count == list.total)
        #expect(list.items.allSatisfy { $0.kind == "book" })
        #expect(Set(list.items.map(\.title)) == ["Крошечная книга", "Крошечный PDF", "Крошечная книга FB2"])
    }

    @Test func decodeBookVolumeAndPages() throws {
        let pdf = try APIClient.decoder.decode(BookDetail.self, from: fixture("book"))
        #expect(pdf.kind == "book")
        #expect(pdf.files.map(\.format) == ["PDF"])
        #expect(pdf.readFileId == pdf.files.first?.id)
        #expect(pdf.progress?.locator == "page:2")
        #expect(pdf.progress?.finished == false)

        let volume = try APIClient.decoder.decode(BookDetail.self, from: fixture("comic-volume"))
        #expect(volume.kind == "comic_volume")
        #expect(volume.seriesId > 0)
        #expect(volume.card.seriesId == volume.seriesId)
        #expect(volume.readFileId > 0)
        #expect(volume.files.first?.format == "CBZ")
        #expect(volume.direction == "rtl")
        #expect(volume.series?.name == "Фикстурная манга")

        let pages = try APIClient.decoder.decode(ComicPages.self, from: fixture("comic-pages"))
        #expect(pages.count == 3)
        #expect(pages.direction == "rtl")
        #expect(pages.sizes.count == 3)
        #expect(pages.sizes.first == ComicPageSize(width: 400, height: 600))
    }

    @Test func comicPagesWithoutSizes() throws {
        let pages = try APIClient.decoder.decode(ComicPages.self, from: Data(#"{"count":2,"direction":"ltr","sizes":null}"#.utf8))
        #expect(pages.count == 2)
        #expect(pages.sizes.isEmpty)
    }

    @Test func booksEndpoints() async throws {
        let h = StubClient { req in
            switch (req.method, req.path) {
            case ("GET", "/api/books/home"): .respond(.data((try? fixture("books-home")) ?? Data()))
            case ("GET", "/api/books"): .respond(.data((try? fixture("books-ebooks")) ?? Data()))
            case ("GET", "/api/comics/14/pages"): .respond(.data((try? fixture("comic-pages")) ?? Data()))
            default: .respond(.json("{}", status: 404))
            }
        }
        _ = try await h.client.booksHome()
        let page = try await h.client.books(kind: "comic", sort: .title, limit: 50, offset: 100)
        #expect(page.total >= 2)
        _ = try await h.client.books(kind: "book")
        let pages = try await h.client.comicPages(fileId: 14)
        #expect(pages.count == 3)
        let reqs = h.stub.requests
        #expect(reqs.map(\.path) == ["/api/books/home", "/api/books", "/api/books", "/api/comics/14/pages"])
        func query(_ r: Stub.Seen) -> [String: String] {
            Dictionary(uniqueKeysWithValues: (URLComponents(url: r.url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        }
        #expect(query(reqs[1]) == ["kind": "comic", "sort": "title", "limit": "50", "offset": "100"])
        #expect(query(reqs[2]) == ["kind": "book", "sort": "added", "limit": "100"])
        for r in reqs { #expect(r.header("Authorization") == "Bearer tok") }
    }

    @Test func serverBookSourceReadsComicPages() async throws {
        let h = StubClient { req in
            req.path == "/api/comics/14/pages" ? .respond(.data((try? fixture("comic-pages")) ?? Data())) : .respond(.json("{}", status: 404))
        }
        let pages = try await ServerBookSource(api: h.client).comicPages(fileId: 14)
        #expect(pages.count == 3)
    }

    @Test func serverBookSourceDownloadsPDFToAFile() async throws {
        let bytes = Data((0..<600_000).map { UInt8($0 % 251) })
        let h = StubClient { req in
            switch req.path {
            case "/api/stream/11": .respond(.data(bytes, headers: ["Content-Length": String(bytes.count)]))
            default: .respond(.json(#"{"error":"Не найдено"}"#, status: 404))
            }
        }
        let seen = Mutex<[Double]>([])
        let copy = try await ServerBookSource(api: h.client).file(fileId: 11) { p in seen.withLock { $0.append(p) } }
        defer { copy.discard() }
        #expect(copy.temporary)
        #expect(copy.url.path(percentEncoded: false).hasPrefix(BookFileCopy.temporaryDirectory.path(percentEncoded: false)))
        #expect(try Data(contentsOf: copy.url) == bytes)
        let progress = seen.withLock { $0 }
        #expect(progress.last == 1)
        #expect(h.stub.requests.first?.header("Authorization") == "Bearer tok")
        // a refused file: the server's error, no file left behind
        let dest = BookFileCopy.newTemporary()
        await #expect(throws: APIError.notFound("Не найдено")) {
            try await h.client.download(from: await h.client.url("/api/stream/12"), to: dest)
        }
        #expect(!FileManager.default.fileExists(atPath: dest.path(percentEncoded: false)))
        copy.discard()
        #expect(!FileManager.default.fileExists(atPath: copy.url.path(percentEncoded: false)))
    }

    /// Each piece of the body moves the progress (the pieces are handed over here:
    /// URLSession may join a stub's on a busy machine).
    @Test func downloadProgressMovesWithEachPiece() throws {
        let seen = Mutex<[Double]>([])
        let dest = BookFileCopy.newTemporary()
        defer { try? FileManager.default.removeItem(at: dest) }
        let sink = DownloadSink(destination: dest) { p in seen.withLock { $0.append(p) } }
        let url = try #require(URL(string: "http://vault.test/api/stream/1"))
        let session = Stub.session()
        let task = session.dataTask(with: url)
        let response = try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Length": "100"]))
        sink.urlSession(session, dataTask: task, didReceive: response) { #expect($0 == .allow) }
        for _ in 0..<4 { sink.urlSession(session, dataTask: task, didReceive: Data(count: 25)) }
        #expect(seen.withLock { $0 } == [0.25, 0.5, 0.75]) // 1 is said once the file is whole
    }

    /// The caller hears of the progress while the body still comes: the server
    /// holds the rest back until it has.
    @Test func downloadReportsProgressBeforeTheEnd() async throws {
        let heard = DispatchSemaphore(value: 0)
        let inTime = Mutex(false)
        let bytes = Data(count: 1 << 20)
        let h = StubClient { _ in
            var r = Stub.Response.data(bytes, headers: ["Content-Length": String(bytes.count)])
            r.afterFirstPiece = {
                let ok = heard.wait(timeout: .now() + 10) == .success
                inTime.withLock { $0 = ok }
            }
            return .respond(r)
        }
        let dest = BookFileCopy.newTemporary()
        defer { try? FileManager.default.removeItem(at: dest) }
        try await h.client.download(from: await h.client.url("/api/stream/1"), to: dest) { p in
            if p < 1 { heard.signal() }
        }
        #expect(inTime.withLock { $0 })
    }

    /// A large scan streams in chunks: it is many times faster than reading
    /// the same body byte by byte (both timed here, under the same load; twice is
    /// asked, for a busy machine).
    @Test func downloadStreamsLargeFilesInChunks() async throws {
        let bytes = Data(repeating: 7, count: 16 << 20)
        let h = StubClient { _ in .respond(.data(bytes, headers: ["Content-Length": String(bytes.count)])) }
        let url = await h.client.url("/api/stream/1")
        let dest = BookFileCopy.newTemporary()
        defer { try? FileManager.default.removeItem(at: dest) }
        let clock = ContinuousClock()
        // the best of three, of both: one of them may wait for a busy machine
        var took = Duration.seconds(60)
        for _ in 0..<3 {
            took = min(took, try await clock.measure { try await h.client.download(from: url, to: dest) })
        }
        let size = try FileManager.default.attributesOfItem(atPath: dest.path(percentEncoded: false))[.size] as? Int
        #expect(size == bytes.count)
        var byteByByte = Duration.seconds(60)
        for _ in 0..<3 {
            byteByByte = min(byteByByte, try await clock.measure {
                let (stream, _) = try await Stub.session().bytes(from: url)
                var n = 0
                for try await _ in stream { n += 1 }
                #expect(n == bytes.count)
            })
        }
        #expect(took * 2 < byteByByte, "16 MB: \(took), byte by byte \(byteByByte)")
    }

    /// A cancelled download is a cancellation (the reader shows no error for
    /// it), and it leaves no file behind.
    @Test func cancelledDownloadThrowsCancellation() async throws {
        let h = StubClient { _ in .respond(.data(Data(count: 1 << 20))) }
        let dest = BookFileCopy.newTemporary()
        let url = await h.client.url("/api/stream/1")
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await h.client.download(from: url, to: dest)
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(!FileManager.default.fileExists(atPath: dest.path(percentEncoded: false)))
    }

    /// A huge error body: the first 64 KB carry the server's words, the rest
    /// is never read (the request stops there).
    @Test func downloadErrorBodyStopsAt64KB() async throws {
        let body = Data(#"{"error":"Нет места"}"#.utf8) + Data(repeating: 0x20, count: 1 << 20)
        let h = StubClient { _ in .respond(.data(body, status: 507, headers: ["Content-Type": "application/json"])) }
        let dest = BookFileCopy.newTemporary()
        await #expect(throws: APIError.server(status: 507, message: "Нет места")) {
            try await h.client.download(from: await h.client.url("/api/stream/1"), to: dest)
        }
        #expect(!FileManager.default.fileExists(atPath: dest.path(percentEncoded: false)))
    }

    /// The task finished (cancelled at the start) before the download
    /// registered its continuation: registering it still gets the result.
    @Test func downloadSinkKeepsAnEarlyCompletion() async throws {
        let dest = BookFileCopy.newTemporary()
        let sink = DownloadSink(destination: dest, progress: { _ in })
        let session = URLSession(configuration: .ephemeral)
        let task = session.dataTask(with: URL(string: "http://early.test/x")!)
        sink.urlSession(session, task: task, didCompleteWithError: URLError(.cancelled))
        let resumed = Mutex(false)
        let waiting = Task {
            defer { resumed.withLock { $0 = true } }
            _ = try await withCheckedThrowingContinuation { (c: CheckedContinuation<DownloadSink.Outcome, Error>) in sink.start(c) }
        }
        await eventually { resumed.withLock { $0 } }
        try #require(resumed.withLock { $0 }, "the continuation registered after the completion was never resumed")
        await #expect(throws: URLError.self) { try await waiting.value }
    }

    /// Cancelled at every moment around the start: each call returns, and no file is left.
    @Test func downloadCancelledAroundTheStartAlwaysReturns() async throws {
        let h = StubClient { _ in .respond(.data(Data(count: 256 << 10))) }
        let url = await h.client.url("/api/stream/1")
        for i in 0..<200 {
            let dest = BookFileCopy.newTemporary()
            let task = Task { try await h.client.download(from: url, to: dest) }
            if i % 4 != 0 { await Task.yield() }
            if i % 2 == 0 { await Task.yield() }
            task.cancel()
            _ = try? await task.value
            #expect(!FileManager.default.fileExists(atPath: dest.path(percentEncoded: false)) || (try? Data(contentsOf: dest).count) == 256 << 10)
        }
    }
}
