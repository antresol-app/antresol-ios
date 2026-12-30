import Foundation
import Testing

/// The book fixtures exist in several places (the fixture server, the app's
/// tests, the web's CFI test, the demo): every copy must be the same file.
@MainActor
@Suite struct FixtureCopiesTests {
    private let root = SnapshotSupport.repoRoot()

    private func demoCopies(named name: String) -> [URL] {
        let demo = root.appending(path: "VaultKit/Sources/VaultUI/Resources/Demo")
        guard let e = FileManager.default.enumerator(at: demo, includingPropertiesForKeys: nil) else { return [] }
        return e.compactMap { $0 as? URL }.filter { $0.lastPathComponent == name }
    }

    private func expectIdentical(_ paths: [URL], sourceLocation: SourceLocation = #_sourceLocation) throws {
        let original = try Data(contentsOf: paths[0])
        #expect(!original.isEmpty, sourceLocation: sourceLocation)
        for p in paths.dropFirst() {
            #expect(try Data(contentsOf: p) == original, "\(p.path(percentEncoded: false)) differs from \(paths[0].path(percentEncoded: false))", sourceLocation: sourceLocation)
        }
    }

    @Test func fixtureCopiesIdentical() throws {
        let epubs = [
            root.appending(path: "scripts/fixtures/tiny.epub"),
            root.appending(path: "VaultKit/Tests/VaultUITests/Fixtures/tiny.epub"),
            SnapshotSupport.coreRoot().appending(path: "web/src/reader/native/__tests__/fixtures/tiny.epub"),
        ] + demoCopies(named: "tiny.epub")
        try expectIdentical(epubs)
        try expectIdentical([
            root.appending(path: "scripts/fixtures/tiny-cp1251.fb2"),
            root.appending(path: "VaultKit/Tests/VaultUITests/Fixtures/tiny-cp1251.fb2"),
        ] + demoCopies(named: "tiny-cp1251.fb2"))
        // the demo's PDF (reader-pdf)
        let pdfs = [root.appending(path: "scripts/fixtures/tiny.pdf")] + demoCopies(named: "tiny.pdf")
        #expect(pdfs.count == 2)
        try expectIdentical(pdfs)
        // the test bundle carries them too
        #expect(Bundle.module.url(forResource: "Fixtures/tiny.epub", withExtension: nil) != nil)
        #expect(Bundle.module.url(forResource: "Fixtures/tiny-cp1251.fb2", withExtension: nil) != nil)
    }
}
