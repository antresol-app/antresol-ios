import Foundation
import Synchronization
import Testing
import VaultCore
import VaultReaderWeb
import WebKit

/// A WKURLSchemeTask that records what the handler answers.
@MainActor
final class FakeSchemeTask: NSObject, @preconcurrency WKURLSchemeTask {
    let request: URLRequest
    private(set) var response: HTTPURLResponse?
    private(set) var body = Data()
    private(set) var finished = false
    private(set) var failure: Error?

    init(_ url: String) {
        request = URLRequest(url: URL(string: url)!)
    }

    func didReceive(_ response: URLResponse) { self.response = response as? HTTPURLResponse }
    func didReceive(_ data: Data) { body.append(data) }
    func didFinish() { finished = true }
    func didFailWithError(_ error: Error) { failure = error }

    /// Waits for the answer.
    func done() async {
        await eventually { finished || failure != nil }
    }
}

struct FakeBookSource: BookSource {
    var books: [Int64: Data] = [:]
    var delay: Duration = .zero
    /// Comic volumes: the page list and every page's bytes.
    var comics: [Int64: ComicPages] = [:]
    var page = Data()
    var comicError: APIError?

    func data(fileId: Int64) async throws -> Data {
        if delay > .zero { try await Task.sleep(for: delay) }
        guard let d = books[fileId] else { throw APIError.notFound(nil) }
        return d
    }

    func comicPages(fileId: Int64) async throws -> ComicPages {
        if let comicError { throw comicError }
        guard let p = comics[fileId] else { throw APIError.notFound(nil) }
        return p
    }

    func comicPage(fileId: Int64, n: Int) async throws -> Data {
        guard comics[fileId] != nil else { throw APIError.notFound(nil) }
        return page
    }
}

@MainActor
@Suite(.serialized) struct ReaderSchemeHandlerTests {
    @Test func schemeHandlerServesBundleAndBook() async throws {
        let bytes = Data("PK\u{3}\u{4} book".utf8)
        let handler = ReaderSchemeHandler(source: FakeBookSource(books: [7: bytes]))
        let web = WKWebView()

        let index = FakeSchemeTask("vault-reader://app/index.html")
        handler.webView(web, start: index)
        await index.done()
        #expect(index.finished)
        #expect(index.response?.statusCode == 200)
        #expect(index.response?.value(forHTTPHeaderField: "Content-Type")?.hasPrefix("text/html") == true)
        #expect(index.response?.value(forHTTPHeaderField: "Access-Control-Allow-Origin") == "vault-reader://app")
        #expect(String(decoding: index.body, as: UTF8.self).contains("<html"))

        let book = FakeSchemeTask("vault-reader://app/book/7")
        handler.webView(web, start: book)
        await book.done()
        #expect(book.response?.statusCode == 200)
        #expect(book.body == bytes)
        #expect(book.response?.value(forHTTPHeaderField: "Access-Control-Allow-Origin") == "vault-reader://app")

        for path in ["vault-reader://app/nope.js", "vault-reader://app/book/8", "vault-reader://app/book/x",
                     "vault-reader://app/../../Package.swift", "vault-reader://app/assets/../../reader/../VaultReaderWeb.swift"] {
            let missing = FakeSchemeTask(path)
            handler.webView(web, start: missing)
            await missing.done()
            #expect(missing.response?.statusCode == 404, "\(path)")
            #expect(missing.response?.value(forHTTPHeaderField: "Access-Control-Allow-Origin") == "vault-reader://app")
        }
    }

    @Test func schemeHandlerScriptsAreJavaScript() async throws {
        let handler = ReaderSchemeHandler(source: FakeBookSource())
        let dir = try #require(ReaderBundle.directory)
        let assets = try FileManager.default.contentsOfDirectory(atPath: dir.appending(path: "assets").path(percentEncoded: false))
        let js = try #require(assets.first { $0.hasSuffix(".js") })
        let task = FakeSchemeTask("vault-reader://app/assets/\(js)")
        handler.webView(WKWebView(), start: task)
        await task.done()
        #expect(task.response?.statusCode == 200)
        #expect(task.response?.value(forHTTPHeaderField: "Content-Type")?.hasPrefix("text/javascript") == true)
    }

    @Test func stoppedBookTaskGetsNothing() async throws {
        let handler = ReaderSchemeHandler(source: FakeBookSource(books: [7: Data([1])], delay: .milliseconds(200)))
        let web = WKWebView()
        let task = FakeSchemeTask("vault-reader://app/book/7")
        handler.webView(web, start: task)
        handler.webView(web, stop: task)
        try await Task.sleep(for: .milliseconds(400))
        #expect(task.response == nil)
        #expect(!task.finished)
    }

    /// A book whose reads answer in turn: each call takes its own time and
    /// returns its own bytes, and does not stop when its task is cancelled
    /// (a read that is already on its way).
    final class TurnsBookSource: BookSource {
        let turns: Mutex<[(delay: Duration, bytes: Data?)]>
        /// The reads begun so far.
        let begun = Mutex(0)

        init(_ turns: [(delay: Duration, bytes: Data?)]) { self.turns = Mutex(turns) }

        func data(fileId: Int64) async throws -> Data {
            let turn: (delay: Duration, bytes: Data?) = turns.withLock { $0.isEmpty ? (delay: .zero, bytes: nil) : $0.removeFirst() }
            begun.withLock { $0 += 1 }
            try? await Task.sleep(for: turn.delay)
            guard let bytes = turn.bytes else { throw APIError.notFound(nil) }
            return bytes
        }
        func comicPages(fileId: Int64) async throws -> ComicPages { throw APIError.notFound(nil) }
        func comicPage(fileId: Int64, n: Int) async throws -> Data { throw APIError.notFound(nil) }
    }

    /// A stopped task leaves nothing behind: a later task with the same
    /// identity (WebKit reuses a freed task's address) is answered, and by
    /// its own read. The stopped task's read is still on its way and ends
    /// first: its answer (the older bytes, or its failure) must not reach
    /// the later task.
    @Test func aTaskAfterAStoppedOneOfTheSameIdentityGetsItsOwnAnswer() async throws {
        for stopped in [Data("old".utf8), nil] {
            let source = TurnsBookSource([(.milliseconds(100), stopped), (.milliseconds(400), Data("new".utf8))])
            let handler = ReaderSchemeHandler(source: source)
            let web = WKWebView()
            let task = FakeSchemeTask("vault-reader://app/book/7")
            handler.webView(web, start: task)
            // the first read is on its way (it took the first turn) when WebKit stops the task
            await eventually { source.begun.withLock({ $0 }) >= 1 }
            handler.webView(web, stop: task)
            handler.webView(web, start: task)
            // the stopped task's read is over; the later task's is not
            try await Task.sleep(for: .milliseconds(250))
            #expect(task.response == nil, "the stopped task's answer reached the later task")
            #expect(!task.finished)
            await task.done()
            #expect(task.response?.statusCode == 200)
            #expect(task.body == Data("new".utf8))
        }
    }

    @Test func navigationStaysInTheBundle() throws {
        func decide(_ s: String, main: Bool = true) -> ReaderNavigationDecision {
            ReaderNavigationDecision.decide(url: URL(string: s), mainFrame: main)
        }
        #expect(decide("vault-reader://app/index.html") == .allow)
        #expect(decide("vault-reader://other/index.html") == .cancel)
        #expect(decide("blob:vault-reader://app/1234", main: false) == .allow)
        #expect(decide("about:blank", main: false) == .allow)
        #expect(decide("blob:vault-reader://app/1234") == .cancel)
        #expect(decide("about:blank") == .cancel)
        #expect(decide("https://example.com/a") == .openExternally(URL(string: "https://example.com/a")!))
        #expect(decide("mailto:a@b.c", main: false) == .openExternally(URL(string: "mailto:a@b.c")!))
        #expect(decide("file:///etc/passwd") == .cancel)
        #expect(decide("javascript:alert(1)") == .cancel)
        #expect(ReaderNavigationDecision.decide(url: nil, mainFrame: true) == .cancel)
        // a navigation the reader did not tap (a redirect, a <meta refresh>) never leaves the app
        func decideUntapped(_ s: String) -> ReaderNavigationDecision {
            ReaderNavigationDecision.decide(url: URL(string: s), mainFrame: true, userInitiated: false)
        }
        #expect(decideUntapped("https://example.com/a") == .cancel)
        #expect(decideUntapped("mailto:a@b.c") == .cancel)
        #expect(decideUntapped("vault-reader://app/index.html") == .allow)
    }

    @Test func hostWiresTheNavigationDelegate() throws {
        let host = ReaderWebHost(source: FakeBookSource())
        #expect(host.webView.navigationDelegate === host.navigation)
        #expect(host.webView.uiDelegate === host.navigation)
    }

    /// The bundle words a chapter without a title by the page's languages: they are the app's interface
    /// language, not the system's (an English profile on a Russian phone must not read «Без названия»).
    @Test func hostGivesThePageTheInterfaceLanguage() async throws {
        #expect(ReaderWebHost.languageScript(nil) == nil)
        #expect(ReaderWebHost.languageScript("english") == nil)
        #expect(ReaderWebHost.languageScript("e'") == nil)
        for language in ["en", "ru"] {
            let host = ReaderWebHost(source: FakeBookSource(), language: language)
            host.webView.loadHTMLString("<html><body></body></html>", baseURL: URL(string: "vault-reader://app/"))
            var seen = ""
            await eventually {
                seen = (try? await host.webView.evaluateJavaScript("navigator.languages.join() + '|' + navigator.language")) as? String ?? ""
                return seen == "\(language)|\(language)"
            }
            #expect(seen == "\(language)|\(language)")
        }
    }
}
