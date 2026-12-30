import Foundation
import os
import Synchronization

/// The JSON file behind an offline queue (progress, plays): written whole
/// through `AtomicFile` (0600), at most `cap` entries with the oldest
/// (first) dropped. A file that does not decode is moved aside to
/// `<name>.bad` and the queue starts empty, so it is never overwritten
/// unseen. A file that cannot be read (`AtomicFile.Stored.unread`) stays
/// where it is: the queue starts empty, `save` refuses, and `reload()`
/// gives the file's entries back once it can be read.
public final class SyncQueueFile<Entry: Codable & Sendable>: Sendable {
    public let file: URL
    public let cap: Int
    private let read: AtomicFile.Reader
    private let unreadFlag = Mutex(false)
    /// The file is there but could not be read: nothing is written over it.
    public var unread: Bool { unreadFlag.withLock { $0 } }

    public init(file: URL, cap: Int, read: @escaping AtomicFile.Reader = { try AtomicFile.contents(of: $0) }) {
        self.file = file
        self.cap = cap
        self.read = read
    }

    public func load() -> [Entry] {
        let log = Logger(subsystem: AppIdentifiers.logSubsystem, category: "sync-queue")
        let name = file.lastPathComponent
        switch AtomicFile.load(file, aside: "bad", read: read, decode: { try APIClient.decoder.decode([Entry].self, from: $0) }) {
        case .absent:
            unreadFlag.withLock { $0 = false }
            return []
        case .value(let entries):
            unreadFlag.withLock { $0 = false }
            return entries
        case .unread(let error):
            unreadFlag.withLock { $0 = true }
            log.error("\(name, privacy: .public) cannot be read now, left in place, nothing is written over it: \(String(describing: error), privacy: .public)")
            return []
        case .damaged(let error):
            unreadFlag.withLock { $0 = false }
            log.error("\(name, privacy: .public) does not decode, moved aside, starting empty: \(String(describing: error), privacy: .public)")
            return []
        }
    }

    /// While the file is unread: reads it again. Its entries once it can be
    /// read (the owner puts them before what it queued meanwhile); nil when
    /// it still cannot, or when there is nothing to read again.
    public func reload() -> [Entry]? {
        guard unread else { return nil }
        let entries = load()
        return unread ? nil : entries
    }

    /// Writes `entries` (oldest first), keeping the newest `cap`. Returns
    /// what was written. Throws `AtomicFile.Unread` while the file is unread.
    @discardableResult
    public func save(_ entries: [Entry]) throws -> [Entry] {
        guard !unread else { throw AtomicFile.Unread() }
        let kept = entries.count > cap ? Array(entries.suffix(cap)) : entries
        try AtomicFile.write(try APIClient.encoder.encode(kept), to: file, permissions: 0o600)
        return kept
    }
}
