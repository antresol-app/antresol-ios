import Foundation
import Testing
import VaultReaderWeb

/// The generated reader bundle (`make apple-reader`, run by `make apple-test`).
@MainActor
@Suite struct ReaderBundleTests {
    private var dir: URL {
        SnapshotSupport.repoRoot().appending(path: "VaultKit/Sources/VaultReaderWeb/Resources/reader")
    }

    @Test func readerBundlePresent() throws {
        let index = dir.appending(path: "index.html")
        let html = try String(contentsOf: index, encoding: .utf8)
        // the committed placeholder survives the build
        #expect(FileManager.default.fileExists(atPath: dir.appending(path: ".keep").path(percentEncoded: false)))
        // and the package copied the bundle
        let bundled = try #require(ReaderBundle.directory)
        #expect(FileManager.default.fileExists(atPath: bundled.appending(path: "index.html").path(percentEncoded: false)))

        let refs = html.matches(of: /(?:src|href)="([^"]+)"/).map { String($0.output.1) }
        #expect(!refs.isEmpty)
        for ref in refs {
            #expect(!ref.contains("://") && !ref.hasPrefix("/"), "«\(ref)» is not a relative asset")
            #expect(FileManager.default.fileExists(atPath: dir.appending(path: ref).standardizedFileURL.path(percentEncoded: false)), "«\(ref)» is missing")
        }
        let scripts = html.matches(of: /<script[^>]*src="([^"]+)"/).map { String($0.output.1) }
        #expect(!scripts.isEmpty)
        #expect(scripts.allSatisfy { !$0.hasPrefix("http://") && !$0.hasPrefix("https://") })
        #expect(html.contains(#"content="default-src 'self' vault-reader: blob:; script-src 'self' vault-reader:; style-src 'self' 'unsafe-inline' vault-reader: blob:; img-src 'self' vault-reader: blob: data:""#))
        #expect(html.contains("<title>Antresol</title>"))
        #expect(!html.contains("serviceWorker"))
    }
}
