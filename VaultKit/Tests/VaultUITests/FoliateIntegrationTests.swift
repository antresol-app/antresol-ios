#if os(macOS)
import AppKit
import Foundation
import Testing
import VaultCore
import VaultReaderWeb
@testable import VaultUI
import WebKit

/// Fixture books from the test bundle as the book source.
struct FixtureBookSource: BookSource {
    var name: String

    func data(fileId: Int64) async throws -> Data {
        guard let url = Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: nil) else { throw APIError.notFound(nil) }
        return try Data(contentsOf: url)
    }

    func comicPages(fileId: Int64) async throws -> ComicPages { throw APIError.notFound(nil) }

    func comicPage(fileId: Int64, n: Int) async throws -> Data { throw APIError.notFound(nil) }
}

/// The real reader bundle in an offscreen WKWebView, with the scheme handler
/// and the bridge: foliate opens the fixture books and reports back.
@MainActor
@Suite(.serialized) struct FoliateIntegrationTests {
    /// Collects the bridge's messages.
    @MainActor final class Recorder {
        var messages: [ReaderMessage] = []
        /// The positions the reader model saved, in order.
        var saved: [ReadingPosition] = []

        /// The first message from index `from` on that matches.
        func wait(from: Int = 0, timeout: Duration = .seconds(20), quiet: Bool = false, _ match: (ReaderMessage) -> Bool,
                  sourceLocation: SourceLocation = #_sourceLocation) async throws -> ReaderMessage {
            let deadline = ContinuousClock.now + timeout
            var seen = from
            while ContinuousClock.now < deadline {
                while seen < messages.count {
                    let m = messages[seen]
                    seen += 1
                    if case .error(let text) = m { Issue.record("reader error: \(text)", sourceLocation: sourceLocation) }
                    if match(m) { return m }
                }
                try await Task.sleep(for: .milliseconds(20))
            }
            if !quiet { Issue.record("timed out; got \(messages)", sourceLocation: sourceLocation) }
            throw CancellationError()
        }
    }

    /// A host in an offscreen window (foliate pages with requestAnimationFrame,
    /// which a view outside any window never gets).
    private func makeHost(_ book: String) -> (ReaderWebHost, NSWindow, Recorder) {
        let recorder = Recorder()
        let host = ReaderWebHost(source: FixtureBookSource(name: book))
        host.onMessage = { recorder.messages.append($0) }
        // an offscreen window is "inactive": keep timers and animation frames running
        host.webView.configuration.preferences.inactiveSchedulingPolicy = .none
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 800, height: 600), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        host.webView.frame = window.contentView!.bounds
        window.contentView!.addSubview(host.webView)
        window.orderBack(nil)
        host.load()
        return (host, window, recorder)
    }

    private func open(_ host: ReaderWebHost, format: String) {
        let req = ReaderOpenRequest(url: ReaderSchemeHandler.bookURL(fileId: 7).absoluteString, format: format, locator: nil, prefs: ReaderPrefs())
        host.control.send(.open(req))
    }

    private func relocate(_ m: ReaderMessage) -> (cfi: String, fraction: Double)? {
        if case let .relocate(cfi, fraction, _, _) = m { return (cfi, fraction) }
        return nil
    }

    @Test func foliateOpensFixtureEpub() async throws {
        let (host, window, recorder) = makeHost("tiny.epub")
        defer { window.close() }
        _ = try await recorder.wait { $0 == .ready }
        open(host, format: "EPUB")
        // the settled first page (foliate may report a coarse point while it lays out)
        let first = try #require(relocate(try await recorder.wait { relocate($0)?.cfi.contains(",") == true }))
        #expect(first.cfi.hasPrefix("epubcfi("))
        // the CFI the web reader saves for this position (web/src/reader/native/__tests__/cfi.test.ts)
        let web = try String(contentsOf: SnapshotSupport.coreRoot().appending(path: "web/src/reader/native/__tests__/fixtures/tiny.epub.cfi"),
                             encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(first.cfi == web)
        let toc = try await recorder.wait { if case .toc = $0 { true } else { false } }
        #expect(toc == .toc([ReaderTocEntry(label: "Глава первая", href: "OEBPS/ch1.xhtml", depth: 0),
                             ReaderTocEntry(label: "Глава вторая", href: "OEBPS/ch2.xhtml", depth: 0)]))

        let second = try await turn(recorder, from: first.cfi) { host.control.send(.next) }
        #expect(second.fraction > first.fraction)
        #expect(second.cfi != first.cfi)
    }

    /// Repeats `action` until a relocate leaves `cfi` (foliate ignores a turn
    /// while the previous one settles, its 100 ms lock, and re-reports the
    /// page meanwhile).
    private func turn(_ recorder: Recorder, from cfi: String, to target: ((String) -> Bool)? = nil, _ action: () -> Void,
                      sourceLocation: SourceLocation = #_sourceLocation) async throws -> (cfi: String, fraction: Double) {
        for _ in 0..<20 {
            let count = recorder.messages.count
            action()
            if let m = try? await recorder.wait(from: count, timeout: .milliseconds(500), quiet: true, { relocate($0).map { target?($0.cfi) ?? ($0.cfi != cfi) } == true }),
               let r = relocate(m) {
                return r
            }
        }
        Issue.record("the page never turned from \(cfi)", sourceLocation: sourceLocation)
        throw CancellationError()
    }

    /// The reader in the web view, as ReaderScreen wires it.
    private func reader(for host: ReaderWebHost, recorder: Recorder, book: BookDetail) -> ReaderModel {
        var services = ReaderServices(loadBook: { book }, record: { position, _ in recorder.saved.append(position) }, send: { true },
                                      source: FixtureBookSource(name: "tiny.epub"), defaults: UserDefaults(suiteName: UUID().uuidString)!)
        services.debounce = .milliseconds(10)
        let model = ReaderModel(bookId: book.card.id, services: services)
        model.control = host.control
        host.onMessage = { m in
            recorder.messages.append(m)
            model.handle(m)
        }
        return model
    }

    private var tinyBook: BookDetail {
        BookDetail(card: Card(id: 5, kind: "book", title: "Tiny"), kind: "book", files: [BookFile(id: 7, format: "EPUB", size: 2305)], readFileId: 7)
    }

    @Test func foliateTurnsPageOnKeyWithFocus() async throws {
        let (host, window, recorder) = makeHost("tiny.epub")
        defer { window.close() }
        _ = try await recorder.wait { $0 == .ready }
        open(host, format: "EPUB")
        let first = try #require(relocate(try await recorder.wait { relocate($0)?.cfi.contains(",") == true }))
        // a click in the book gives the web view the keyboard
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(host.webView)
        #expect(window.firstResponder === host.webView)
        let right = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.numericPad, .function], timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: window.windowNumber, context: nil,
                                                  characters: String(UnicodeScalar(NSRightArrowFunctionKey)!),
                                                  charactersIgnoringModifiers: String(UnicodeScalar(NSRightArrowFunctionKey)!),
                                                  isARepeat: false, keyCode: 124))
        let tapsBefore = recorder.messages.count
        let second = try await turn(recorder, from: first.cfi) { host.webView.keyDown(with: right) }
        #expect(second.fraction > first.fraction)
        // the app hears it as a move
        #expect(recorder.messages[tapsBefore...].contains(.tap(.right)))
    }

    @Test func foliateReopensAtLatestAfterCrash() async throws {
        let (host, window, recorder) = makeHost("tiny.epub")
        defer { window.close() }
        let model = reader(for: host, recorder: recorder, book: tinyBook)
        await model.load()
        // the page may have said ready before the model listened
        if recorder.messages.contains(.ready) { model.handle(.ready) }
        let first = try #require(relocate(try await recorder.wait { relocate($0)?.cfi.contains(",") == true }))
        // chapter 2's settled page (foliate reports a passing position on the way)
        let second = try await turn(recorder, from: first.cfi, to: { $0.hasPrefix("epubcfi(/6/4!/4,") }) { model.step(1) }
        // the web content process "dies": the delegate reloads the page
        let count = recorder.messages.count
        host.navigation.webViewWebContentProcessDidTerminate(host.webView)
        _ = try await recorder.wait(from: count) { $0 == .ready }
        // the settled page, as on the first open: while it lays out, foliate may first report
        // the chapter alone («epubcfi(/6/4!/4)»), and that passing point is not where it reopened
        let reopened = try #require(relocate(try await recorder.wait(from: count) { relocate($0)?.cfi.contains(",") == true }))
        #expect(reopened.cfi == second.cfi)
        // and that passing point is not what stays saved: once the saves are over
        // (10 ms after the last report here), the saved position is the settled page
        try await Task.sleep(for: .milliseconds(300))
        await model.saveTask?.value
        #expect(recorder.saved.last?.locator == second.cfi)
    }

    @Test func foliateOpensCp1251Fb2() async throws {
        let (host, window, recorder) = makeHost("tiny-cp1251.fb2")
        defer { window.close() }
        _ = try await recorder.wait { $0 == .ready }
        open(host, format: "FB2")
        let toc = try await recorder.wait { if case .toc = $0 { true } else { false } }
        guard case .toc(let items) = toc else { return }
        #expect(items.contains { $0.label == "Глава первая" })
        #expect(items.contains { $0.label.contains(where: { ("А"..."я").contains($0) }) })
        _ = try await recorder.wait { relocate($0) != nil }
    }
}
#endif
