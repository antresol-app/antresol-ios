import Foundation
import os

/// A change waiting to be sent: its `annotation.rev` is the revision it was made on.
public struct PendingAnnotation: Codable, Sendable, Hashable {
    public var itemId: Int64
    public var annotation: Annotation
    /// The server refused it (4xx): kept, shown as not saved, not sent again.
    public var failed: Bool

    public init(itemId: Int64, annotation: Annotation, failed: Bool = false) {
        self.itemId = itemId
        self.annotation = annotation
        self.failed = failed
    }

    enum CodingKeys: String, CodingKey { case itemId, annotation, failed }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        itemId = try c.decode(Int64.self, forKey: .itemId)
        annotation = try c.decode(Annotation.self, forKey: .annotation)
        failed = try c.decodeIfPresent(Bool.self, forKey: .failed) ?? false
    }
}

/// What became of a change once it was kept and (if the server was there) sent.
public struct AnnotationWrite: Sendable, Equatable {
    /// The annotation as this device has it now: the server's row when it was sent.
    public var current: Annotation?
    /// The server refused it (4xx).
    public var refused: Bool

    public init(current: Annotation?, refused: Bool) {
        self.current = current
        self.refused = refused
    }
}

/// The bookmarks, highlights and notes of one account (server + profile) on
/// this device, synced with the server like reading progress (ProgressSync):
/// every change is kept here and queued first, then sent; what could not go
/// is sent on the next flush (launch, foreground, network back).
///
/// Order is the server's, never this device's clock: the row the server
/// answers with (its time and revision) replaces the copy here. A change
/// carries the revision it was made on; the server decides an offline
/// device's late change (a delete still wins, nothing brings back a deleted
/// one). A change the server refuses (4xx) stays, marked failed.
///
/// `Application Support/Vault/Sync/<account.storageKey>/annotations.json`
/// holds each item's server rows (tombstones included) and the queue. A
/// file that does not decode is moved aside to `annotations.json.bad`; one
/// that cannot be read stays where it is and nothing is written over it
/// until it can be read (`AtomicFile.Stored`).
public actor AnnotationSync: FlushingQueue {
    struct State: Codable {
        var items: [String: [Annotation]] = [:]
        var pending: [PendingAnnotation] = []
    }

    public static let maxPending = 500

    private let file: URL
    private let read: AtomicFile.Reader
    private var state: State
    /// The file is there but could not be read: nothing is written over it.
    private var unread = false
    /// The running flush (`FlushingQueue`).
    var gate = FlushGate<WholeQueue>()
    /// Changes dropped at the queue's cap (never deletes).
    public private(set) var lost = 0
    private let log = Logger(subsystem: AppIdentifiers.logSubsystem, category: "annotation-sync")

    public init(file: URL, read: @escaping AtomicFile.Reader = { try AtomicFile.contents(of: $0) }) {
        self.file = file
        self.read = read
        switch Self.load(file, read) {
        case .absent:
            state = State()
        case .value(let saved):
            state = saved
        case .unread(let error):
            state = State()
            unread = true
            log.error("annotations cannot be read now, left in place, nothing is written over them: \(String(describing: error), privacy: .public)")
        case .damaged(let error):
            // never overwritten unseen: the unsent changes in it stay on disk
            state = State()
            log.error("annotations do not decode, moved aside, starting empty: \(String(describing: error), privacy: .public)")
        }
    }

    private static func load(_ file: URL, _ read: AtomicFile.Reader) -> AtomicFile.Stored<State> {
        AtomicFile.load(file, aside: "bad", read: read) { try APIClient.decoder.decode(State.self, from: $0) }
    }

    /// The file could not be read when this opened: once it can, what it
    /// holds comes back under what was recorded since (a newer change of the
    /// same annotation replaces the file's).
    private func restore() {
        guard unread else { return }
        switch Self.load(file, read) {
        case .unread:
            return
        case .absent, .damaged:
            unread = false
        case .value(var saved):
            unread = false
            for (key, list) in state.items { saved.items[key] = Annotation.merge(saved.items[key] ?? [], list) }
            for p in state.pending {
                saved.pending.removeAll { $0.itemId == p.itemId && $0.annotation.id == p.annotation.id }
                saved.pending.append(p)
            }
            state = saved
        }
    }

    public static func file(for account: ServerAccount, in applicationSupport: URL) -> URL {
        applicationSupport.appending(path: "Vault/Sync/\(account.storageKey)/annotations.json")
    }

    public static func defaultFile(for account: ServerAccount) -> URL {
        file(for: account, in: AppIdentifiers.applicationSupport)
    }

    /// The item's annotations on this device, unsent changes over the server's rows (tombstones too).
    public func all(itemId: Int64) -> [Annotation] {
        restore()
        return Annotation.overlay(state.items[String(itemId)] ?? [], state.pending.filter { $0.itemId == itemId }.map(\.annotation))
    }

    /// Not deleted, in reading order.
    public func live(itemId: Int64) -> [Annotation] { Annotation.live(all(itemId: itemId)) }

    /// The ids of the item's changes the server refused.
    public func failed(itemId: Int64) -> Set<String> {
        Set(state.pending.filter { $0.itemId == itemId && $0.failed }.map(\.annotation.id))
    }

    public func pending() -> [PendingAnnotation] {
        restore()
        return state.pending
    }

    private func keep(_ list: [Annotation], itemId: Int64) {
        let key = String(itemId)
        state.items[key] = Annotation.merge(state.items[key] ?? [], list)
    }

    /// Keeps a change here and queues it: one per annotation (its latest), so
    /// the queue grows with annotations, not edits. Over the cap the oldest
    /// edits go (logged, counted in `lost`); a delete is never dropped.
    public func record(_ a: Annotation, itemId: Int64) {
        state.pending.removeAll { $0.itemId == itemId && $0.annotation.id == a.id }
        state.pending.append(PendingAnnotation(itemId: itemId, annotation: a))
        while state.pending.count > Self.maxPending {
            guard let i = state.pending.dropLast().firstIndex(where: { !$0.annotation.deleted }) else {
                log.error("annotation queue over its cap with deletes only: all kept")
                break
            }
            let dropped = state.pending[i].annotation.id
            log.error("annotation queue full: an unsent change of \(dropped, privacy: .public) is dropped")
            state.pending.remove(at: i)
            lost += 1
        }
        save()
    }

    /// Asks the server for the item's annotations; its rows replace the copy here. The live list (nil when the server could not be asked).
    public func refresh(_ api: APIClient, itemId: Int64) async -> [Annotation]? {
        do {
            let remote = try await api.annotations(itemId: itemId)
            keep(remote, itemId: itemId)
            save()
            return live(itemId: itemId)
        } catch {
            log.info("annotations of \(itemId, privacy: .public) not loaded: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    /// Keeps a change, sends the queue (unless `offline`), and says what became of it.
    public func write(_ a: Annotation, itemId: Int64, api: APIClient, offline: Bool) async -> AnnotationWrite {
        record(a, itemId: itemId)
        if !offline { await flush(api) }
        return AnnotationWrite(current: all(itemId: itemId).first { $0.id == a.id }, refused: failed(itemId: itemId).contains(a.id))
    }

    /// Sends the queue, oldest first: 2xx settles (the server's row replaces
    /// the copy here); a 4xx refusal keeps the change marked failed; being
    /// offline or 401/403/429/5xx stops. A flush asked for while one runs
    /// joins it: when the running pass ends it makes one more (which sends
    /// what was recorded meanwhile), unless the pass stopped.
    @discardableResult
    public func flush(_ api: APIClient) async -> FlushResult {
        await flush(api, key: WholeQueue())
    }

    func pass(_ api: APIClient, _: WholeQueue) async -> FlushResult {
        restore()
        var sent = 0
        var refused = 0
        for p in state.pending where !p.failed {
            var stored: Annotation?
            switch await SyncStatus.of({ stored = try await api.putAnnotation(itemId: p.itemId, p.annotation) }).status {
            case .settled:
                if let stored { keep([stored], itemId: p.itemId) }
                state.pending.removeAll { $0 == p } // unless a newer change came meanwhile
                sent += 1
            case .dropped, .kept:
                // refused as it is: it would be refused again
                if let i = state.pending.firstIndex(of: p) { state.pending[i].failed = true }
                refused += 1
                log.error("annotation \(p.annotation.id, privacy: .public) refused by the server")
            case .stop:
                save()
                return FlushResult(sent: sent, dropped: refused, kept: state.pending.count { !$0.failed }, stopped: true)
            }
        }
        save()
        return FlushResult(sent: sent, dropped: refused, kept: state.pending.count { !$0.failed })
    }

    // MARK: the bookmarks of old

    /// Moves this device's local-only reader bookmarks of the profile
    /// (`ReaderBookmarks`, `vault.reader.bookmarks.<scope>.<bookId>`) into
    /// the synced annotations, once: each becomes a bookmark queued for the
    /// server, and the old key is removed. Returns how many moved.
    @discardableResult
    public func adoptLocalBookmarks(scope: String, defaults: UserDefaults) -> Int {
        let prefix = "vault.reader.bookmarks.\(scope)."
        var moved = 0
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(prefix) {
            guard let bookId = Int64(key.dropFirst(prefix.count)) else { continue }
            let marks = ReaderBookmarks.load(scope: scope, bookId: bookId, from: defaults)
            let have = Set(live(itemId: bookId).filter { $0.kind == .bookmark }.map(\.locator))
            for m in marks.items where !have.contains(m.locator) {
                record(Annotation(kind: .bookmark, locator: m.locator, fraction: m.fraction, label: m.label, createdAt: m.created), itemId: bookId)
                moved += 1
            }
            defaults.removeObject(forKey: key)
        }
        return moved
    }

    // MARK: file

    private func save() {
        restore()
        guard !unread else {
            log.error("annotations not saved: the file cannot be read yet")
            return
        }
        do {
            try AtomicFile.write(try APIClient.encoder.encode(state), to: file, permissions: 0o600)
        } catch {
            log.error("annotations not saved: \(String(describing: error), privacy: .public)")
        }
    }
}
