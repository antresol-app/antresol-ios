import Foundation
import Testing
@testable import VaultCore

/// The rules of web trickplay.test.ts.
@Suite struct TrickplayTests {
    private let ix = TrickplayIndex(key: "abc", interval: 10, width: 320, height: 180, columns: 10, rows: 10, count: 250, sheets: 3)

    @Test func picksTheSheetColumnAndRowOfATime() {
        #expect(ix.tile(at: 0) == .init(sheet: 0, column: 0, row: 0))
        #expect(ix.tile(at: 9.9) == .init(sheet: 0, column: 0, row: 0))
        #expect(ix.tile(at: 10) == .init(sheet: 0, column: 1, row: 0))
        #expect(ix.tile(at: 125) == .init(sheet: 0, column: 2, row: 1))
        #expect(ix.tile(at: 1000) == .init(sheet: 1, column: 0, row: 0))
        #expect(ix.tile(at: 2049) == .init(sheet: 2, column: 4, row: 0))
    }

    @Test func keepsToTheFramesThereAre() {
        #expect(ix.tile(at: 99999) == .init(sheet: 2, column: 9, row: 4))
        #expect(ix.tile(at: -5) == .init(sheet: 0, column: 0, row: 0))
        #expect(ix.tile(at: .nan) == nil)
        var none = ix
        none.count = 0
        #expect(none.tile(at: 5) == nil)
    }

    @Test func decodesTheServerIndexAndBuildsSheetPaths() throws {
        let body = #"{"version":1,"key":"0123abcd","interval":10,"width":320,"height":134,"columns":10,"rows":10,"count":720,"sheets":8}"#
        let got = try JSONDecoder().decode(TrickplayIndex.self, from: Data(body.utf8))
        #expect(got.height == 134)
        #expect(got.sheets == 8)
        #expect(got.sheetPath(fileId: 42, 7) == "/api/files/42/trickplay/7.jpg?v=0123abcd")
    }
}
