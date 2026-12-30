import Foundation
import Testing
@testable import VaultCore

@Suite struct ReaderBookmarksTests {
    private let t0 = Date(timeIntervalSince1970: 1_000)

    @Test func readingOrder() {
        let marks = ReaderBookmarks([
            ReaderBookmark(locator: "page:9", label: "Страница 9", fraction: 0.8, created: t0),
            ReaderBookmark(locator: "page:4", label: "Страница 4", fraction: 0.1, created: t0),
            ReaderBookmark(locator: "page:2", label: "Страница 2", fraction: 0.1, created: t0.addingTimeInterval(5)),
        ])
        #expect(marks.locators == ["page:2", "page:4", "page:9"])
        #expect(marks.contains("page:2"))
        #expect(!marks.contains("page:404"))
    }

    /// What older versions stored, per book, server and profile.
    @Test func loadedPerBook() {
        let d = UserDefaults(suiteName: UUID().uuidString)!
        #expect(ReaderBookmarks.load(scope: "srv.1", bookId: 5, from: d).items.isEmpty)
        d.set(Data(#"[{"locator":"epubcfi(/6/4!/4/2/1:0)","label":"Глава вторая","fraction":0.25,"created":0}]"#.utf8),
              forKey: "vault.reader.bookmarks.srv.1.5")
        #expect(ReaderBookmarks.load(scope: "srv.1", bookId: 5, from: d).items
            == [ReaderBookmark(locator: "epubcfi(/6/4!/4/2/1:0)", label: "Глава вторая", fraction: 0.25, created: Date(timeIntervalSinceReferenceDate: 0))])
        #expect(ReaderBookmarks.load(scope: "srv.1", bookId: 6, from: d).items.isEmpty)
        // another server's book 5, or another profile, has its own marks
        #expect(ReaderBookmarks.load(scope: "srv2.1", bookId: 5, from: d).items.isEmpty)
        #expect(ReaderBookmarks.load(scope: "srv.2", bookId: 5, from: d).items.isEmpty)
        d.set(Data("junk".utf8), forKey: ReaderBookmarks.key(scope: "srv.1", bookId: 7))
        #expect(ReaderBookmarks.load(scope: "srv.1", bookId: 7, from: d).items.isEmpty)
    }
}
