import Foundation
import Synchronization

/// Device tokens in a 0600 `tokens.json` keyed by `storageKey`: the store for
/// ad-hoc signed Mac builds, which cannot use the data-protection keychain.
public final class FileTokenStore: TokenStore {
    public let file: URL
    private let lock = Mutex(())

    public init(dir: URL) {
        file = dir.appending(path: "tokens.json")
    }

    public func token(for account: ServerAccount) throws -> String? {
        try lock.withLock { _ in try read()[account.storageKey] }
    }

    public func save(_ token: String, for account: ServerAccount) throws {
        try lock.withLock { _ in
            var all = try read()
            all[account.storageKey] = token
            try write(all)
        }
    }

    public func delete(for account: ServerAccount) throws {
        try lock.withLock { _ in
            var all = try read()
            guard all.removeValue(forKey: account.storageKey) != nil else { return }
            try write(all)
        }
    }

    private func read() throws -> [String: String] {
        guard FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) else { return [:] }
        return try JSONDecoder().decode([String: String].self, from: Data(contentsOf: file))
    }

    private func write(_ all: [String: String]) throws {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        try AtomicFile.write(try e.encode(all), to: file, permissions: 0o600)
        try? AtomicFile.excludeFromBackup(file)
    }
}
