import Foundation
import Testing
@testable import VaultCore

@Suite struct StoreZipTests {
    private func zipFixture(_ name: String) throws -> URL {
        try #require(Bundle.module.url(forResource: name, withExtension: "zip", subdirectory: "Fixtures"))
    }

    /// The bytes the Go generator wrote for page `n` (make-fixtures.md).
    private func page(_ n: Int) -> Data {
        Data(String(repeating: "page \(n)\n", count: 100 * n).utf8)
    }

    @Test func storeZipExtracts() throws {
        let dir = OfflineFixtures.root()
        let files = try StoreZip.extract(try zipFixture("store3"), to: dir)
        #expect(files.map(\.lastPathComponent) == ["page-0001.jpg", "page-0002.jpg", "page-0003.jpg"])
        for n in 1...3 {
            #expect(try Data(contentsOf: dir.appending(path: String(format: "page-%04d.jpg", n))) == page(n))
        }
    }

    @Test func storeZipRefusesDeflate() throws {
        #expect(throws: StoreZip.Failure.self) {
            try StoreZip.extract(try zipFixture("deflate1"), to: OfflineFixtures.root())
        }
    }

    @Test func storeZipRefusesTraversalAndGarbage() throws {
        let root = OfflineFixtures.root()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        // the central directory names "../evil": the name is rewritten in place in a copy of store3
        var data = try Data(contentsOf: try zipFixture("store3"))
        let name = Data("page-0001.jpg".utf8)
        let evil = Data("../evil-1.jpg".utf8)
        var start = data.startIndex
        while let r = data.range(of: name, in: start..<data.endIndex) {
            data.replaceSubrange(r, with: evil)
            start = r.upperBound
        }
        let bad = root.appending(path: "evil.zip")
        try data.write(to: bad)
        #expect(throws: StoreZip.Failure.self) { try StoreZip.extract(bad, to: root.appending(path: "out")) }
        #expect(!FileManager.default.fileExists(atPath: root.appending(path: "evil-1.jpg").path(percentEncoded: false)))

        let junk = root.appending(path: "junk.zip")
        try Data("not a zip at all".utf8).write(to: junk)
        #expect(throws: StoreZip.Failure.self) { try StoreZip.extract(junk, to: root.appending(path: "out2")) }
    }
}
