import Foundation
import Testing
@testable import VaultCore

@Suite struct SyncQueueTests {
    private struct Item: Codable, Sendable, Equatable { var n: Int }

    private func tempFile() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "vault-queue-\(UUID().uuidString)/q.json")
    }

    @Test func syncQueueFileCap() throws {
        let q = SyncQueueFile<Item>(file: tempFile(), cap: 3)
        #expect(q.load().isEmpty)
        let kept = try q.save([Item(n: 1), Item(n: 2), Item(n: 3), Item(n: 4)])
        #expect(kept == [Item(n: 2), Item(n: 3), Item(n: 4)])
        #expect(q.load() == [Item(n: 2), Item(n: 3), Item(n: 4)])
        // 0600: only this user reads the queue
        let attrs = try FileManager.default.attributesOfItem(atPath: q.file.path(percentEncoded: false))
        #expect((attrs[.posixPermissions] as? Int) == 0o600)
    }

    /// The app's queues live under `Application Support`: a space in the path.
    @Test func syncQueueFileUnderPathWithSpace() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "vault queue \(UUID().uuidString)/Application Support/q.json")
        let q = SyncQueueFile<Item>(file: file, cap: 3)
        _ = try q.save([Item(n: 1)])
        #expect(SyncQueueFile<Item>(file: file, cap: 3).load() == [Item(n: 1)])
    }

    @Test func syncQueueFileUnreadableMovedAside() throws {
        let file = tempFile()
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: file)
        let q = SyncQueueFile<Item>(file: file, cap: 3)
        #expect(q.load().isEmpty)
        #expect(FileManager.default.fileExists(atPath: file.appendingPathExtension("bad").path(percentEncoded: false)))
    }

    /// A file that is there but cannot be read for now (protected data, no
    /// file descriptor left) is not one that does not decode: it stays where
    /// it is, nothing is written over it, and a later read gives it back.
    @Test func syncQueueFileThatCannotBeReadStaysAndComesBack() throws {
        for error in FlakyReader.passing {
            let file = tempFile()
            _ = try SyncQueueFile<Item>(file: file, cap: 3).save([Item(n: 1), Item(n: 2)])
            let bytes = try Data(contentsOf: file)
            let reader = FlakyReader(error)
            let q = SyncQueueFile<Item>(file: file, cap: 3, read: reader.read)
            #expect(q.load().isEmpty)
            #expect(q.unread)
            #expect(throws: AtomicFile.Unread.self) { try q.save([Item(n: 3)]) }
            #expect(q.reload() == nil)
            #expect(try Data(contentsOf: file) == bytes)
            #expect(!FileManager.default.fileExists(atPath: file.appendingPathExtension("bad").path(percentEncoded: false)))
            reader.heal()
            #expect(q.reload() == [Item(n: 1), Item(n: 2)])
            #expect(!q.unread)
            _ = try q.save([Item(n: 1), Item(n: 2), Item(n: 3)])
            #expect(SyncQueueFile<Item>(file: file, cap: 3).load() == [Item(n: 1), Item(n: 2), Item(n: 3)])
        }
        // no file at all is neither: nothing is set aside, a write goes through
        let fresh = tempFile()
        let q = SyncQueueFile<Item>(file: fresh, cap: 3)
        #expect(q.load().isEmpty)
        #expect(!q.unread)
        #expect(!FileManager.default.fileExists(atPath: fresh.appendingPathExtension("bad").path(percentEncoded: false)))
    }

    /// A directory in the file's place never reads: it is left alone too, and nothing is written.
    @Test func syncQueueFileThatNeverReadsIsLeftAlone() throws {
        let file = tempFile()
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
        let q = SyncQueueFile<Item>(file: file, cap: 3)
        #expect(q.load().isEmpty)
        #expect(q.unread)
        #expect(throws: AtomicFile.Unread.self) { try q.save([Item(n: 1)]) }
        var isDirectory: ObjCBool = false
        #expect(FileManager.default.fileExists(atPath: file.path(percentEncoded: false), isDirectory: &isDirectory))
        #expect(isDirectory.boolValue)
        #expect(!FileManager.default.fileExists(atPath: file.appendingPathExtension("bad").path(percentEncoded: false)))
    }

    @Test func syncStatusClassify() {
        #expect(SyncStatus.classify(.success(204)) == .settled)
        #expect(SyncStatus.classify(.success(404)) == .dropped)
        #expect(SyncStatus.classify(.success(410)) == .dropped)
        #expect(SyncStatus.classify(.success(400)) == .kept)
        #expect(SyncStatus.classify(.success(409)) == .kept)
        #expect(SyncStatus.classify(.success(401)) == .stop)
        #expect(SyncStatus.classify(.success(403)) == .stop)
        #expect(SyncStatus.classify(.success(408)) == .stop)
        #expect(SyncStatus.classify(.success(429)) == .stop)
        #expect(SyncStatus.classify(.success(503)) == .stop)
        #expect(SyncStatus.classify(.failure(URLError(.notConnectedToInternet))) == .stop)
        // the API client's errors
        #expect(SyncStatus.classify(.failure(APIError.notFound(nil))) == .dropped)
        #expect(SyncStatus.classify(.failure(APIError.server(status: 410, message: nil))) == .dropped)
        #expect(SyncStatus.classify(.failure(APIError.server(status: 400, message: "x"))) == .kept)
        #expect(SyncStatus.classify(.failure(APIError.decoding("x"))) == .kept)
        #expect(SyncStatus.classify(.failure(APIError.unauthorized(nil))) == .stop)
        #expect(SyncStatus.classify(.failure(APIError.forbidden(nil, remotePasswordless: true))) == .stop)
        #expect(SyncStatus.classify(.failure(APIError.offline)) == .stop)
        #expect(SyncStatus.classify(.failure(APIError.tooMany(nil, retryAfter: 3))) == .stop)
        #expect(SyncStatus.classify(.failure(APIError.server(status: 0, message: nil))) == .stop)
        #expect(SyncStatus.classify(.failure(APIError.server(status: 502, message: nil))) == .stop)
    }
}
