import Foundation
import Testing
@testable import VaultCore

/// Shared helpers of the offline tests.
enum OfflineFixtures {
    static func root() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "vault offline \(UUID().uuidString)/Application Support", directoryHint: .isDirectory)
    }

    static func account(user: Int64 = 1, server: String = "srv", address: URL = URL(string: "http://vault.test:8420")!) -> ServerAccount {
        ServerAccount(serverId: server, addresses: [address], userId: user, userName: "U\(user)", avatar: "grad-1")
    }

    static func asset(_ base: String, path: String = "/api/x", bytes: Int64? = nil, resumable: Bool = true,
                      transcodes: Bool = false, unzip: Bool = false, fileId: Int64? = nil) -> Asset {
        Asset(remotePath: path, query: [], localBase: base, expectedBytes: bytes, resumable: resumable,
              transcodes: transcodes, unzip: unzip, fileId: fileId)
    }

    static func entry(_ key: DownloadKey, assets: [Asset], state: OfflineEntry.State = .downloading) -> OfflineEntry {
        OfflineEntry(key: key, title: "Title", subtitle: "Sub", poster: nil, savedAt: Date(), bytes: 0, state: state,
                     assets: assets.map { AssetState(asset: $0) }, error: nil, localProgress: nil)
    }

    /// Writes `data` to a fresh "incoming" file, as the transport leaves it.
    static func incoming(_ data: Data, in root: URL) throws -> URL {
        let dir = root.appending(path: "incoming-test", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appending(path: UUID().uuidString)
        try data.write(to: url)
        return url
    }

    /// Adopts `data` as asset `index` of the entry and marks it finished.
    static func finish(_ library: OfflineLibrary, _ key: DownloadKey, _ index: Int, _ data: Data, type: String?, root: URL) async throws {
        let account = library.account
        let transfer = TransferID(account: account.storageKey, key: key, asset: index,
                                  path: try #require(await library.entry(key)).assets[index].asset.localBase)
        _ = try await library.adoptIncoming(try incoming(data, in: root), for: transfer, contentType: type)
    }
}

@Suite struct OfflineLibraryTests {
    private let key = DownloadKey(kind: .album, id: 9)

    @Test func manifestAtomicPersist() async throws {
        let root = OfflineFixtures.root()
        let account = OfflineFixtures.account()
        let a = OfflineLibrary(root: root, account: account)
        await a.upsert(OfflineFixtures.entry(key, assets: [OfflineFixtures.asset("detail"), OfflineFixtures.asset("track-10")]))
        let manifest = root.appending(path: "srv/1/manifest.json")
        #expect(FileManager.default.fileExists(atPath: manifest.path(percentEncoded: false)))
        let b = OfflineLibrary(root: root, account: account)
        let entries = await b.entries()
        #expect(entries.map(\.key) == [key])
        #expect(entries.first?.assets.map(\.asset.localBase) == ["detail", "track-10"])
        let values = try root.appending(path: "srv/1").resourceValues(forKeys: [.isExcludedFromBackupKey])
        #expect(values.isExcludedFromBackup == true)
    }

    /// A manifest of an earlier build may hold a paused save: it reads, as one to be started over.
    @Test func aPausedSaveOfAnEarlierBuildIsInterrupted() async throws {
        let root = OfflineFixtures.root()
        let account = OfflineFixtures.account()
        let library = OfflineLibrary(root: root, account: account)
        await library.upsert(OfflineFixtures.entry(key, assets: [OfflineFixtures.asset("detail")]))
        let manifest = library.directory.appending(path: "manifest.json")
        let text = try String(contentsOf: manifest, encoding: .utf8)
        let old = text.replacingOccurrences(of: #""state":"downloading""#, with: #""state":"paused""#)
        #expect(old != text)
        try Data(old.utf8).write(to: manifest)
        let reopened = OfflineLibrary(root: root, account: account)
        #expect(await reopened.entry(key)?.state == .interrupted)
        #expect(await reopened.manifestReadable)
    }

    /// A refreshed file with the same bytes writes nothing: neither the file nor the manifest is replaced.
    @Test func writingTheSameBytesTouchesNoFile() async throws {
        let root = OfflineFixtures.root()
        let account = OfflineFixtures.account()
        let library = OfflineLibrary(root: root, account: account)
        await library.upsert(OfflineFixtures.entry(key, assets: [OfflineFixtures.asset("detail")]))
        let transfer = TransferID(account: account.storageKey, key: key, asset: 0, path: "detail")
        try await library.write(Data(#"{"id":9}"#.utf8), for: transfer, contentType: "application/json")
        let detail = library.entryDirectory(key).appending(path: "detail.json")
        let manifest = library.directory.appending(path: "manifest.json")
        // every write puts a new file in place of the old one, so the file's number tells
        func number(_ url: URL) throws -> Int {
            try #require(try FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false))[.systemFileNumber] as? Int)
        }
        let before = (try number(detail), try number(manifest))
        try await library.write(Data(#"{"id":9}"#.utf8), for: transfer, contentType: "application/json")
        #expect(try number(detail) == before.0)
        #expect(try number(manifest) == before.1)
        // changed: replaced as before
        try await library.write(Data(#"{"id":9,"title":"New"}"#.utf8), for: transfer, contentType: "application/json")
        #expect(try Data(contentsOf: detail) == Data(#"{"id":9,"title":"New"}"#.utf8))
        #expect(await library.entry(key)?.bytes == 22)
        #expect(await library.entry(key)?.state == .done)
        // the same bytes for a file that is gone put it back
        try FileManager.default.removeItem(at: detail)
        try await library.write(Data(#"{"id":9,"title":"New"}"#.utf8), for: transfer, contentType: "application/json")
        #expect(FileManager.default.fileExists(atPath: detail.path(percentEncoded: false)))
    }

    @Test func accountsIsolated() async throws {
        let root = OfflineFixtures.root()
        let libraries = OfflineLibraries(root: root)
        let one = libraries.library(for: OfflineFixtures.account(user: 1))
        await one.upsert(OfflineFixtures.entry(key, assets: [OfflineFixtures.asset("detail")]))
        try await OfflineFixtures.finish(one, key, 0, Data(count: 1000), type: "application/json", root: root)
        let two = libraries.library(for: OfflineFixtures.account(user: 2))
        #expect(await two.entries().isEmpty)
        #expect(await two.entry(key) == nil)
        #expect(await two.usedBytes() == 0)
        #expect(await two.otherProfilesBytes() == 1000)
        #expect(await one.otherProfilesBytes() == 0)
        await libraries.removeOtherProfiles(keeping: OfflineFixtures.account(user: 2))
        #expect(await two.otherProfilesBytes() == 0)
        #expect(!FileManager.default.fileExists(atPath: root.appending(path: "srv/1").path(percentEncoded: false)))
        // the evicted actor holds nothing and never writes its old manifest back
        #expect(await one.entries().isEmpty)
        await one.upsert(OfflineFixtures.entry(key, assets: []))
        #expect(!FileManager.default.fileExists(atPath: root.appending(path: "srv/1/manifest.json").path(percentEncoded: false)))
        #expect(await libraries.library(for: OfflineFixtures.account(user: 1)).entries().isEmpty)
    }

    @Test func removeDeletesFiles() async throws {
        let root = OfflineFixtures.root()
        let lib = OfflineLibrary(root: root, account: OfflineFixtures.account())
        let other = DownloadKey(kind: .book, id: 5)
        await lib.upsert(OfflineFixtures.entry(key, assets: [OfflineFixtures.asset("detail"), OfflineFixtures.asset("cover")]))
        await lib.upsert(OfflineFixtures.entry(other, assets: [OfflineFixtures.asset("book")]))
        try await OfflineFixtures.finish(lib, key, 0, Data(count: 300), type: "application/json", root: root)
        try await OfflineFixtures.finish(lib, key, 1, Data(count: 700), type: "image/jpeg", root: root)
        try await OfflineFixtures.finish(lib, other, 0, Data(count: 50), type: "application/pdf", root: root)
        let entry = try #require(await lib.entry(key))
        #expect(entry.bytes == 1000)
        #expect(await lib.usedBytes() == 1050)
        let dir = lib.entryDirectory(key)
        #expect(FileManager.default.fileExists(atPath: dir.appending(path: "cover.jpg").path(percentEncoded: false)))
        await lib.remove(key)
        #expect(!FileManager.default.fileExists(atPath: dir.path(percentEncoded: false)))
        #expect(await lib.entry(key) == nil)
        #expect(await lib.usedBytes() == 50)
    }

    @Test func adoptNamesByContentTypeAndExcludesFromBackup() async throws {
        let root = OfflineFixtures.root()
        let lib = OfflineLibrary(root: root, account: OfflineFixtures.account())
        let book = DownloadKey(kind: .book, id: 3)
        await lib.upsert(OfflineFixtures.entry(book, assets: [OfflineFixtures.asset("book", path: "/api/stream/3")]))
        let transfer = TransferID(account: "srv/1", key: book, asset: 0, path: "book")
        let source = try OfflineFixtures.incoming(Data("epub".utf8), in: root)
        let url = try await lib.adoptIncoming(source, for: transfer, contentType: "application/epub+zip")
        #expect(url.lastPathComponent == "book.epub")
        #expect(!FileManager.default.fileExists(atPath: source.path(percentEncoded: false)))
        #expect(try url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
        let entry = try #require(await lib.entry(book))
        #expect(entry.assets[0].finished)
        #expect(entry.assets[0].localPath == "book.epub")
        #expect(entry.assets[0].doneBytes == 4)
        // the only asset is finished and its file exists
        #expect(entry.state == .done)
    }

    @Test func doneOnlyWhenEveryFileExists() async throws {
        let root = OfflineFixtures.root()
        let lib = OfflineLibrary(root: root, account: OfflineFixtures.account())
        await lib.upsert(OfflineFixtures.entry(key, assets: [OfflineFixtures.asset("detail")]))
        try await OfflineFixtures.finish(lib, key, 0, Data("{}".utf8), type: "application/json", root: root)
        #expect(await lib.entry(key)?.state == .done)
        // the file vanished: a claimed "done" is not trusted
        try FileManager.default.removeItem(at: lib.entryDirectory(key).appending(path: "detail.json"))
        var entry = try #require(await lib.entry(key))
        entry.state = .done
        await lib.upsert(entry)
        #expect(await lib.entry(key)?.state != .done)
    }

    @Test func localProgressStored() async throws {
        let root = OfflineFixtures.root()
        let lib = OfflineLibrary(root: root, account: OfflineFixtures.account())
        await lib.upsert(OfflineFixtures.entry(key, assets: []))
        let p = LocalProgress(positionMs: 2_400_000, durationMs: 6_000_000, locator: nil, fraction: nil, at: Date(timeIntervalSince1970: 1000))
        await lib.setLocalProgress(p, for: key)
        #expect(await OfflineLibrary(root: root, account: OfflineFixtures.account()).entry(key)?.localProgress == p)
    }

    @Test func recordLocalProgressKeepsNewest() async throws {
        let root = OfflineFixtures.root()
        let lib = OfflineLibrary(root: root, account: OfflineFixtures.account())
        let movie = DownloadKey(kind: .movie, id: 41)
        await lib.upsert(OfflineFixtures.entry(movie, assets: []))
        let t = Date(timeIntervalSince1970: 1000)
        await lib.recordLocalProgress(LocalProgress(positionMs: 2000, durationMs: 9000, locator: nil, fraction: nil, at: t.addingTimeInterval(10)), itemId: 41)
        // an older write (reordered) does not replace the newer one
        await lib.recordLocalProgress(LocalProgress(positionMs: 1000, durationMs: 9000, locator: nil, fraction: nil, at: t), itemId: 41)
        #expect(await lib.entry(movie)?.localProgress?.positionMs == 2000)
        // an item that is not saved is ignored
        await lib.recordLocalProgress(LocalProgress(positionMs: 5, durationMs: 9, locator: nil, fraction: nil, at: t), itemId: 99)
        #expect(await lib.entries().count == 1)
        #expect(await OfflineLibrary(root: root, account: OfflineFixtures.account()).entry(movie)?.localProgress?.positionMs == 2000)
    }

    @Test func trackEntryIgnoredByProgress() async throws {
        let root = OfflineFixtures.root()
        let lib = OfflineLibrary(root: root, account: OfflineFixtures.account())
        let song = DownloadKey(kind: .track, id: 42)
        await lib.upsert(OfflineFixtures.entry(song, assets: [], state: .done))
        let before = await lib.entry(song)
        let p = LocalProgress(positionMs: 2000, durationMs: 9000, locator: nil, fraction: nil, at: Date())
        await lib.recordLocalProgress(p, itemId: 42)
        #expect(await lib.entry(song) == before)
        #expect(await lib.entry(song)?.localProgress == nil)
        // an album saved under the same number is ignored too
        let album = DownloadKey(kind: .album, id: 42)
        await lib.upsert(OfflineFixtures.entry(album, assets: [], state: .done))
        await lib.recordLocalProgress(p, itemId: 42)
        #expect(await lib.entry(album)?.localProgress == nil)
        #expect(await lib.entry(song)?.localProgress == nil)
    }

    /// The app's root is `…/Library/Application Support/Vault/Offline`: a
    /// space in the path (percent-encoded by `URL.path()`) must not hide the files.
    @Test func rootWithSpaceAdoptsAndPersists() async throws {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "vault offline \(UUID().uuidString)/Application Support/Vault/Offline", directoryHint: .isDirectory)
        let lib = OfflineLibrary(root: root, account: OfflineFixtures.account())
        let book = DownloadKey(kind: .book, id: 3)
        await lib.upsert(OfflineFixtures.entry(book, assets: [OfflineFixtures.asset("book", path: "/api/stream/3")]))
        let transfer = TransferID(account: "srv/1", key: book, asset: 0, path: "book")
        try await lib.adoptIncoming(try OfflineFixtures.incoming(Data("epub".utf8), in: root), for: transfer, contentType: "application/epub+zip")
        let entry = try #require(await lib.entry(book))
        #expect(entry.assets[0].doneBytes == 4)
        #expect(entry.state == .done)
        #expect(await lib.fileURL(book, asset: 0) != nil)
        // the manifest was written (a fresh actor reads it back)
        #expect(await OfflineLibrary(root: root, account: OfflineFixtures.account()).entry(book)?.state == .done)
    }

    @Test func strayEntryDirectoriesRemovedOnOpen() async throws {
        let root = OfflineFixtures.root()
        let lib = OfflineLibrary(root: root, account: OfflineFixtures.account())
        let kept = DownloadKey(kind: .book, id: 3)
        await lib.upsert(OfflineFixtures.entry(kept, assets: []))
        let fm = FileManager.default
        try fm.createDirectory(at: lib.entryDirectory(kept), withIntermediateDirectories: true)
        let stray = lib.directory.appending(path: "movie-7", directoryHint: .isDirectory)
        try fm.createDirectory(at: stray, withIntermediateDirectories: true)
        try Data("mp4".utf8).write(to: stray.appending(path: "video-1.mp4"))
        let other = lib.directory.appending(path: ".incoming", directoryHint: .isDirectory)
        try fm.createDirectory(at: other, withIntermediateDirectories: true)
        _ = OfflineLibrary(root: root, account: OfflineFixtures.account())
        #expect(!fm.fileExists(atPath: stray.path(percentEncoded: false)))
        #expect(fm.fileExists(atPath: lib.entryDirectory(kept).path(percentEncoded: false)))
        #expect(fm.fileExists(atPath: other.path(percentEncoded: false)))
    }

    @Test func corruptManifestKeepsFilesAndMovesAside() async throws {
        let root = OfflineFixtures.root()
        let lib = OfflineLibrary(root: root, account: OfflineFixtures.account())
        let fm = FileManager.default
        let saved = lib.directory.appending(path: "movie-7", directoryHint: .isDirectory)
        try fm.createDirectory(at: saved, withIntermediateDirectories: true)
        try Data("mp4".utf8).write(to: saved.appending(path: "video-1.mp4"))
        let manifest = lib.directory.appending(path: "manifest.json")
        // a newer build's schema, or damage: not decodable here
        try Data(#"[{"key":"movie:7","unknown":true}]"#.utf8).write(to: manifest)
        let reopened = OfflineLibrary(root: root, account: OfflineFixtures.account())
        #expect(await reopened.entries().isEmpty)
        #expect(fm.fileExists(atPath: saved.appending(path: "video-1.mp4").path(percentEncoded: false)))
        #expect(fm.fileExists(atPath: manifest.appendingPathExtension("bad").path(percentEncoded: false)))
        #expect(!fm.fileExists(atPath: manifest.path(percentEncoded: false)))
    }

    /// A manifest that is there but cannot be read for now (protected data
    /// before the first unlock, no file descriptor left) is not set aside:
    /// it and the files stay, a save made meanwhile is not written over it,
    /// and when it can be read its entries are back.
    @Test func manifestThatCannotBeReadStaysAndComesBack() async throws {
        for error in FlakyReader.passing {
            let root = OfflineFixtures.root()
            let fm = FileManager.default
            let first = OfflineLibrary(root: root, account: OfflineFixtures.account())
            await first.upsert(OfflineFixtures.entry(DownloadKey(kind: .movie, id: 7), assets: []))
            let saved = first.directory.appending(path: "movie-7", directoryHint: .isDirectory)
            try fm.createDirectory(at: saved, withIntermediateDirectories: true)
            try Data("mp4".utf8).write(to: saved.appending(path: "video-1.mp4"))
            let manifest = first.directory.appending(path: "manifest.json")
            let bytes = try Data(contentsOf: manifest)
            let reader = FlakyReader(error)
            let lib = OfflineLibrary(root: root, account: OfflineFixtures.account(), read: reader.read)
            #expect(await lib.entries().isEmpty)
            #expect(await !lib.manifestReadable)
            await lib.upsert(OfflineFixtures.entry(DownloadKey(kind: .book, id: 3), assets: []))
            #expect(try Data(contentsOf: manifest) == bytes)
            #expect(!fm.fileExists(atPath: manifest.appendingPathExtension("bad").path(percentEncoded: false)))
            #expect(fm.fileExists(atPath: saved.appending(path: "video-1.mp4").path(percentEncoded: false)))
            reader.heal()
            #expect(await lib.entries().map(\.key) == [DownloadKey(kind: .movie, id: 7), DownloadKey(kind: .book, id: 3)])
            #expect(await lib.manifestReadable)
            // the next write holds both, and the next launch sweeps nothing of them
            await lib.upsert(OfflineFixtures.entry(DownloadKey(kind: .book, id: 4), assets: []))
            let reopened = OfflineLibrary(root: root, account: OfflineFixtures.account())
            #expect(await reopened.entries().count == 3)
            #expect(fm.fileExists(atPath: saved.appending(path: "video-1.mp4").path(percentEncoded: false)))
        }
    }

    @Test func setAsideManifestProtectsFilesOnLaterLaunches() async throws {
        let root = OfflineFixtures.root()
        let lib = OfflineLibrary(root: root, account: OfflineFixtures.account())
        let fm = FileManager.default
        let old = lib.directory.appending(path: "movie-7", directoryHint: .isDirectory)
        try fm.createDirectory(at: old, withIntermediateDirectories: true)
        try Data("mp4".utf8).write(to: old.appending(path: "video-1.mp4"))
        try Data("not json".utf8).write(to: lib.directory.appending(path: "manifest.json"))
        // the unreadable manifest is set aside; a new save writes a clean one
        let second = OfflineLibrary(root: root, account: OfflineFixtures.account())
        await second.upsert(OfflineFixtures.entry(DownloadKey(kind: .book, id: 3), assets: []))
        // the next launch reads the clean manifest, which does not list movie-7
        _ = OfflineLibrary(root: root, account: OfflineFixtures.account())
        #expect(fm.fileExists(atPath: old.appending(path: "video-1.mp4").path(percentEncoded: false)))
    }

    @Test func missingManifestSweepsStrayFolders() async throws {
        let root = OfflineFixtures.root()
        let lib = OfflineLibrary(root: root, account: OfflineFixtures.account())
        let fm = FileManager.default
        let stray = lib.directory.appending(path: "album-9", directoryHint: .isDirectory)
        try fm.createDirectory(at: stray, withIntermediateDirectories: true)
        let resume = lib.directory.appending(path: "album-9-1.resume")
        try Data("r".utf8).write(to: resume)
        _ = OfflineLibrary(root: root, account: OfflineFixtures.account())
        #expect(!fm.fileExists(atPath: stray.path(percentEncoded: false)))
        #expect(!fm.fileExists(atPath: resume.path(percentEncoded: false)))
    }
}
