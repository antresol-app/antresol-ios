import Foundation
import Testing
@testable import VaultCore

@Suite struct ReaderMessageTests {
    /// A WKScriptMessage body: what `JSON.parse` of the message would give.
    private func body(_ json: String) throws -> Any {
        try JSONSerialization.jsonObject(with: Data(json.utf8))
    }

    @Test func readerMessageDecoding() throws {
        #expect(try ReaderMessage(body: body(#"{"type":"ready"}"#)) == .ready)
        #expect(try ReaderMessage(body: body(#"{"type":"relocate","cfi":"epubcfi(/6/2!/4,/2,/6/1:43)","fraction":0.25,"chapter":"Глава первая"}"#))
            == .relocate(cfi: "epubcfi(/6/2!/4,/2,/6/1:43)", fraction: 0.25, chapter: "Глава первая"))
        #expect(try ReaderMessage(body: body(#"{"type":"relocate","cfi":"epubcfi(/6/2)","fraction":0,"chapter":""}"#))
            == .relocate(cfi: "epubcfi(/6/2)", fraction: 0, chapter: ""))
        #expect(try ReaderMessage(body: body(#"{"type":"toc","items":[{"label":"Глава первая","href":"ch1.xhtml","depth":0},{"label":"Часть","href":"p.xhtml#a","depth":1}]}"#))
            == .toc([ReaderTocEntry(label: "Глава первая", href: "ch1.xhtml", depth: 0), ReaderTocEntry(label: "Часть", href: "p.xhtml#a", depth: 1)]))
        #expect(try ReaderMessage(body: body(#"{"type":"search","results":[{"cfi":"epubcfi(/6/2!/4/4,/1:4,/1:9)","excerpt":{"pre":"Это ","match":"книга","post":" для"}}],"done":false}"#))
            == .search([ReaderSearchHit(cfi: "epubcfi(/6/2!/4/4,/1:4,/1:9)", excerpt: .init(pre: "Это ", match: "книга", post: " для"))], done: false))
        #expect(try ReaderMessage(body: body(#"{"type":"relocate","cfi":"epubcfi(/6/4!/4,/2/1:0,/6/1:43)","fraction":0.1,"chapter":"","page":12,"pages":340,"chapterLeft":5,"marks":["epubcfi(/6/4!/4/2/1:0)"]}"#))
            == .relocate(cfi: "epubcfi(/6/4!/4,/2/1:0,/6/1:43)", fraction: 0.1, chapter: "",
                         info: ReaderPageInfo(page: 12, pages: 340, chapterLeft: 5, marks: ["epubcfi(/6/4!/4/2/1:0)"])))
        #expect(try ReaderMessage(body: body(#"{"type":"marks","marks":["epubcfi(/6/2)"]}"#)) == .marks(["epubcfi(/6/2)"]))
        #expect(try ReaderMessage(body: body(#"{"type":"tap","zone":"left"}"#)) == .tap(.left))
        #expect(try ReaderMessage(body: body(#"{"type":"tap","zone":"center"}"#)) == .tap(.center))
        #expect(try ReaderMessage(body: body(#"{"type":"error","message":"book: HTTP 404"}"#)) == .error("book: HTTP 404"))
        #expect(throws: (any Error).self) { try ReaderMessage(body: body(#"{"type":"bogus"}"#)) }
        #expect(throws: (any Error).self) { try ReaderMessage(body: "ready") }
    }

    @Test func readerCallsAreTheBundleAPI() throws {
        #expect(ReaderCall.next.script == "vault.next()")
        #expect(ReaderCall.prev.script == "vault.prev()")
        #expect(ReaderCall.goTo("ch1.xhtml").script == "vault.goTo(arg)")
        #expect(ReaderCall.search("книга").script == "vault.search(arg)")
        #expect(ReaderCall.setPrefs(ReaderPrefs()).script == "vault.setPrefs(arg)")
        #expect(ReaderCall.goToFraction(0.5).script == "vault.goToFraction(arg)")
        #expect(ReaderCall.goToFraction(0.5).argument as? Double == 0.5)
        #expect(ReaderCall.setBookmarks(["epubcfi(/6/2)"]).script == "vault.setBookmarks(arg)")
        #expect(ReaderCall.setBookmarks(["epubcfi(/6/2)"]).argument as? [String] == ["epubcfi(/6/2)"])
        #expect(ReaderCall.next.argument == nil)
        #expect(ReaderCall.goTo("ch1.xhtml").argument as? String == "ch1.xhtml")
        let open = ReaderCall.open(ReaderOpenRequest(url: "vault-reader://app/book/7", format: "EPUB", locator: nil, prefs: ReaderPrefs(theme: .night)))
        #expect(open.script == "vault.open(arg)")
        let arg = try #require(open.argument as? [String: Any])
        #expect(arg["url"] as? String == "vault-reader://app/book/7")
        #expect(arg["format"] as? String == "EPUB")
        #expect(arg["locator"] is NSNull)
        let prefs = try #require(arg["prefs"] as? [String: Any])
        #expect(prefs["theme"] as? String == "night")
        #expect(prefs["fontScale"] as? Double == 1)
    }

    @Test func selectionAndHighlightTaps() throws {
        let sel = try ReaderMessage(json: Data(#"{"type":"selection","cfi":"epubcfi(/6/4!/4,/1:0,/1:5)","text":"Слово","rect":{"x":10,"y":20,"width":30,"height":12}}"#.utf8))
        #expect(sel == .selection(ReaderSelection(cfi: "epubcfi(/6/4!/4,/1:0,/1:5)", text: "Слово", rect: ReaderRect(x: 10, y: 20, width: 30, height: 12))))
        let gone = try ReaderMessage(json: Data(#"{"type":"selection","cfi":"","text":"","rect":{"x":0,"y":0,"width":0,"height":0}}"#.utf8))
        #expect(gone == .selection(nil))
        let tap = try ReaderMessage(json: Data(#"{"type":"highlightTap","id":"h1","locator":"epubcfi(/6/4)","rect":{"x":1,"y":2,"width":3,"height":4}}"#.utf8))
        #expect(tap == .highlightTap(id: "h1", locator: "epubcfi(/6/4)", rect: ReaderRect(x: 1, y: 2, width: 3, height: 4)))
        let call = ReaderCall.setHighlights([ReaderHighlight(id: "h1", locator: "epubcfi(/6/4)", color: "green", note: true)])
        #expect(call.script == "vault.setHighlights(arg)")
        let arg = try #require(call.argument as? [[String: Any]])
        #expect(arg.first?["color"] as? String == "green" && arg.first?["note"] as? Bool == true && arg.first?["id"] as? String == "h1")
        #expect(ReaderCall.clearSelection.argument == nil)
    }
}
