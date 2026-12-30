import CryptoKit
import Darwin
import Foundation

/// A small disk cache of the server's JSON answers for the main screens
/// (Главная, the library's lists, a title's page): a screen shows the last
/// answer at once and asks the server behind it (stale-while-revalidate), and
/// still has something to show when the server cannot be reached.
///
/// Each profile of each server has a partition of its own (`partition(for:)`,
/// from the account's `storageKey`): a client reads and writes only its own,
/// so one profile (a kid's too) never sees another's answers. Only the
/// answers `cacheable(_:)` names are kept: no tokens, play sessions, writes,
/// admin pages or device-copy states. The files live under Caches/ (the
/// system may purge them; nothing is lost but speed), written atomically,
/// bounded by `Limits` and evicted least recently used first. Reads and
/// writes run on this actor, never on the main one.
///
/// Invalidation is targeted (`Change`): a write forgets only the answers it
/// can change. Each answer remembers the library items it shows (the ids of
/// its cards, episodes and library copies, in an extended attribute of its
/// file), so a place or a mark in item X forgets Главная, X's own page and
/// «Похожие», the lists and pages that show X, and the page and episode
/// guide of X's series; everything else stays.
public actor ResponseCache {
    public struct Limits: Sendable {
        public var maxBytes: Int
        public var maxEntries: Int
        /// A larger answer is not kept (it would push out many small ones).
        public var maxEntryBytes: Int

        public init(maxBytes: Int, maxEntries: Int, maxEntryBytes: Int) {
            self.maxBytes = maxBytes
            self.maxEntries = maxEntries
            self.maxEntryBytes = maxEntryBytes
        }

        public static let standard = Limits(maxBytes: 20 << 20, maxEntries: 400, maxEntryBytes: 4 << 20)
    }

    /// What a request saw of its partition when it started: an answer is
    /// stored only if no invalidation since then could change it (a write
    /// that changed what the answer shows went out after it was asked).
    public struct Stamp: Sendable, Equatable {
        let epoch: Int
        let generation: Int
    }

    /// Which endpoint an answer is of.
    enum Kind: Hashable {
        case home, list, me
        case item(Int64), related(Int64), guide(Int64)
        /// Not an endpoint the app keeps (tests): only a whole-partition invalidation forgets it.
        case other

        init(path: String) {
            switch path {
            case "/api/home": self = .home
            case "/api/items": self = .list
            case "/api/me": self = .me
            default:
                let parts = path.split(separator: "/", omittingEmptySubsequences: false)
                // "", "api", "items", "{id}"[, "related"]
                if parts.count >= 4, parts.count <= 5, parts[0].isEmpty, parts[1] == "api", parts[2] == "items",
                   let id = Int64(parts[3]) {
                    if parts.count == 4 { self = .item(id); return }
                    if parts[4] == "related" { self = .related(id); return }
                }
                // "", "api", "tracking", "series", "{tmdbId}", "episodes"
                if parts.count == 6, parts[0].isEmpty, parts[1] == "api", parts[2] == "tracking", parts[3] == "series",
                   let id = Int64(parts[4]), parts[5] == "episodes" {
                    self = .guide(id)
                    return
                }
                self = .other
            }
        }

        /// The file name's prefix.
        var tag: String {
            switch self {
            case .home: "home"
            case .list: "list"
            case .me: "me"
            case .item(let id): "item.\(id)"
            case .related(let id): "related.\(id)"
            case .guide(let id): "guide.\(id)"
            case .other: "other"
            }
        }

        init?(tag: Substring) {
            let parts = tag.split(separator: ".")
            switch (parts.first, parts.count) {
            case ("home", 1): self = .home
            case ("list", 1): self = .list
            case ("me", 1): self = .me
            case ("other", 1): self = .other
            case ("item", 2): guard let id = Int64(parts[1]) else { return nil }; self = .item(id)
            case ("related", 2): guard let id = Int64(parts[1]) else { return nil }; self = .related(id)
            case ("guide", 2): guard let id = Int64(parts[1]) else { return nil }; self = .guide(id)
            default: return nil
            }
        }
    }

    /// What a write can change in the kept answers (`change(method:path:)`).
    public struct Change: Sendable, Hashable {
        /// Every answer of the partition.
        public var everything = false
        /// Главная (its «Продолжить», «Хочу посмотреть», the addons' cards).
        public var home = false
        /// `/api/me`.
        public var me = false
        /// The library items whose place, mark or list changed: their pages and
        /// every answer that shows them (and their series').
        public var items: Set<Int64> = []

        public init(everything: Bool = false, home: Bool = false, me: Bool = false, items: Set<Int64> = []) {
            self.everything = everything
            self.home = home
            self.me = me
            self.items = items
        }

        public static let all = Change(everything: true)
        var isEmpty: Bool { !everything && !home && !me && items.isEmpty }
    }

    /// The items an answer shows, and which series each episode in it is of.
    struct Shown: Sendable, Equatable {
        var ids: Set<Int64> = []
        var parents: [Int64: Int64] = [:]
    }

    private struct Entry {
        var bytes: Int
        var used: Date
        var kind: Kind
        /// nil: not known (a file without its attribute): any item's change forgets it.
        var shown: Shown?
    }

    public nonisolated let directory: URL
    public nonisolated let limits: Limits
    /// partition → file name → entry; read from the disk on first use.
    private var index: [String: [String: Entry]]?
    private var generations: [String: Int] = [:]
    /// The latest invalidations of each partition (`write` checks an answer asked before them against them).
    private var changes: [String: [(generation: Int, change: Change, affected: Set<Int64>)]] = [:]
    private static let keptChanges = 64
    /// Bumped by `removeAll`.
    private var epoch = 0
    /// Keeps `used` strictly increasing within a process (two reads in the same clock tick keep their order).
    private var lastUse = Date.distantPast

    public init(directory: URL, limits: Limits = .standard) {
        self.directory = directory
        self.limits = limits
    }

    /// The app's cache: Caches/VaultJSON.
    public static func standard() -> ResponseCache? {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        return ResponseCache(directory: caches.appending(path: "VaultJSON", directoryHint: .isDirectory))
    }

    /// The partition of one profile of one server (a hash: the folder names
    /// say nothing about the account).
    public nonisolated static func partition(for account: ServerAccount) -> String {
        hash("account:" + account.storageKey)
    }

    /// The answers that are kept: Главная, the films/series lists, a
    /// title's page and its «Коллекция»/«Похожие», a series' episode guide,
    /// and `/api/me` (the profile's own name and role, to open its screens
    /// before the server answers). Nothing else: not search, trailers (their
    /// play addresses), play sessions, progress, settings, admin pages,
    /// device copies, music or books.
    public nonisolated static func cacheable(_ path: String) -> Bool {
        Kind(path: path) != .other
    }

    /// What a write changes in the kept answers; nil: nothing.
    /// - a place, a mark, «Хочу посмотреть», a Family adoption of item X: Главная and what shows X;
    /// - the item's own track choices: what shows X (not Главная);
    /// - an addon's place or record: Главная (its cards);
    /// - the interface language: `/api/me` (the other answers are kept per language);
    /// - playback plumbing (stream segments, media keys, play sessions), sign-in and pairing, the device's own
    ///   report, channels, music, files, annotations, playback preferences, device copies and watch-together
    ///   sessions: nothing;
    /// - any other write (a request…): the whole partition.
    public nonisolated static func change(method: String, path: String) -> Change? {
        guard method != "GET", method != "HEAD" else { return nil }
        let untouched = ["/api/hls/", "/api/auth/", "/api/channels/", "/api/music/", "/api/files/", "/api/device-copies",
                         "/api/me/device", "/api/me/playback-prefs/", "/api/me/together", "/api/sendto", "/api/logout",
                         "/api/annotations/"]
        if untouched.contains(where: { path.hasPrefix($0) }) { return nil }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 3, parts[0].isEmpty, parts[1] == "api" else { return .all }
        let id = parts.count >= 4 ? Int64(parts[3]) : nil
        switch (parts[2], parts.count) {
        case ("play", 4) where id != nil:
            return nil // a play session
        case ("play", _) where parts.count == 6 && parts[3] == "input" && parts[5] == "progress":
            return Change(home: true)
        case ("progress", 4), ("progress", 5) where parts[4] == "adopt" || parts[4] == "own":
            guard let id else { return .all }
            return Change(home: true, items: [id])
        case ("items", 5) where parts[4] == "watched":
            guard let id else { return .all }
            return Change(home: true, items: [id])
        case ("items", 5) where parts[4] == "track-prefs":
            guard let id else { return .all }
            return Change(items: [id])
        case ("watchlist", 4):
            guard let id else { return .all }
            return Change(home: true, items: [id])
        case ("addons", _), ("title", _):
            return Change(home: true)
        case ("me", 4) where parts[3] == "ui-language":
            return Change(me: true)
        default:
            return .all
        }
    }

    /// The key of a request: its path and query, and the interface language
    /// (the server's own texts come in it).
    public nonisolated static func key(path: String, query: [URLQueryItem], language: String?) -> String {
        var c = URLComponents()
        c.queryItems = query.isEmpty ? nil : query
        return path + "?" + (c.percentEncodedQuery ?? "") + "#" + (language ?? "")
    }

    nonisolated static func hash(_ s: String) -> String {
        SHA256.hash(data: Data(s.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    nonisolated static func fileName(_ key: String) -> String {
        let path = key.firstIndex(of: "?").map { String(key[..<$0]) } ?? key
        return Kind(path: path).tag + "-" + hash(key)
    }

    // MARK: reads and writes

    public func stamp(_ partition: String) -> Stamp {
        Stamp(epoch: epoch, generation: generations[partition, default: 0])
    }

    /// The kept answer, if any; a read makes it the most recently used.
    public func read(_ key: String, in partition: String) -> Data? {
        loadIndex()
        let name = Self.fileName(key)
        guard index?[partition]?[name] != nil else { return nil }
        let file = url(partition, name)
        guard let data = try? Data(contentsOf: file) else {
            index?[partition]?[name] = nil
            return nil
        }
        let now = nextUse()
        index?[partition]?[name]?.used = now
        try? FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: file.path)
        return data
    }

    /// Keeps `data` as the answer for `key`, unless an invalidation since
    /// `stamp` was taken could have changed it.
    public func write(_ data: Data, for key: String, in partition: String, stamp: Stamp) {
        guard stamp.epoch == epoch, data.count <= limits.maxEntryBytes else { return }
        let name = Self.fileName(key)
        guard let kind = Kind(tag: name[..<(name.lastIndex(of: "-") ?? name.endIndex)]) else { return }
        let shown = Self.shown(in: data, kind: kind)
        let current = generations[partition, default: 0]
        if stamp.generation != current {
            let since = (changes[partition] ?? []).filter { $0.generation > stamp.generation }
            // older than the invalidations still remembered, or one of them covers it
            guard since.count == current - stamp.generation,
                  !since.contains(where: { Self.hits(kind, shown, $0.change, affected: $0.affected) }) else { return }
        }
        loadIndex()
        let folder = folder(partition)
        let file = url(partition, name)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: file, options: [.atomic])
        } catch {
            return
        }
        Self.writeShown(shown, to: file)
        index?[partition, default: [:]][name] = Entry(bytes: data.count, used: nextUse(), kind: kind, shown: shown)
        evict()
    }

    /// Forgets what `change` can have changed in one partition (a write went out).
    public func invalidate(_ change: Change, in partition: String) {
        guard !change.isEmpty else { return }
        loadIndex()
        let entries = index?[partition] ?? [:]
        // an episode's change is its series' too (the series page, its guide, its card in the lists)
        var affected = change.items
        for entry in entries.values {
            guard let parents = entry.shown?.parents else { continue }
            for id in change.items { if let parent = parents[id] { affected.insert(parent) } }
        }
        let generation = generations[partition, default: 0] + 1
        generations[partition] = generation
        var log = changes[partition] ?? []
        log.append((generation, change, affected))
        if log.count > Self.keptChanges { log.removeFirst(log.count - Self.keptChanges) }
        changes[partition] = log
        if change.everything {
            guard index?[partition] != nil || FileManager.default.fileExists(atPath: folder(partition).path) else { return }
            index?[partition] = nil
            try? FileManager.default.removeItem(at: folder(partition))
            return
        }
        for (name, entry) in entries where Self.hits(entry.kind, entry.shown, change, affected: affected) {
            try? FileManager.default.removeItem(at: url(partition, name))
            index?[partition]?[name] = nil
        }
    }

    /// Forgets every answer of one partition (the profile signed out).
    public func invalidate(_ partition: String) {
        invalidate(.all, in: partition)
    }

    /// Forgets every kept answer («Очистить кэш»).
    public func removeAll() {
        epoch += 1
        generations = [:]
        changes = [:]
        index = [:]
        try? FileManager.default.removeItem(at: directory)
    }

    /// The bytes kept, every partition together.
    public func totalBytes() -> Int {
        loadIndex()
        return index?.values.reduce(0) { $0 + $1.values.reduce(0) { $0 + $1.bytes } } ?? 0
    }

    /// The answers kept (tests).
    public func count(in partition: String? = nil) -> Int {
        loadIndex()
        guard let partition else { return index?.values.reduce(0) { $0 + $1.count } ?? 0 }
        return index?[partition]?.count ?? 0
    }

    // MARK: what an answer shows

    /// Whether `change` (with its series, `affected`) can change an answer of `kind` showing `shown`.
    static func hits(_ kind: Kind, _ shown: Shown?, _ change: Change, affected: Set<Int64>) -> Bool {
        if change.everything { return true }
        switch kind {
        case .home: return change.home
        case .me: return change.me
        case .other: return false
        case .list, .item, .related, .guide:
            guard !affected.isEmpty else { return false }
            switch kind {
            case .item(let id), .related(let id): if affected.contains(id) { return true }
            default: break
            }
            guard let shown else { return true }
            return !shown.ids.isDisjoint(with: affected)
        }
    }

    /// The items an answer shows: every `id`, `itemId` and `seriesId` in it (a few ids of another kind, a
    /// file's or a season's, only forget it a little more often), and the series of its episodes (an
    /// episode card's `seriesId`, a series page's seasons, a guide's library copies).
    static func shown(in data: Data, kind: Kind) -> Shown {
        var shown = Shown()
        guard kind != .me, kind != .home, kind != .other,
              let root = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else { return shown }
        func number(_ v: Any?) -> Int64? {
            guard let n = v as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
            return n.int64Value
        }
        func walk(_ v: Any) {
            if let d = v as? [String: Any] {
                for k in ["id", "itemId", "seriesId"] { if let id = number(d[k]) { shown.ids.insert(id) } }
                if let id = number(d["id"]), let series = number(d["seriesId"]), id != series { shown.parents[id] = series }
                for child in d.values { walk(child) }
            } else if let a = v as? [Any] {
                for child in a { walk(child) }
            }
        }
        walk(root)
        let top = root as? [String: Any]
        switch kind {
        case .item(let series):
            // a series page: its episodes
            for season in top?["seasons"] as? [[String: Any]] ?? [] {
                for episode in season["episodes"] as? [[String: Any]] ?? [] {
                    if let id = number(episode["id"]), id != series { shown.parents[id] = series }
                }
            }
        case .guide:
            if let series = number(top?["itemId"]) {
                for entry in top?["episodes"] as? [[String: Any]] ?? [] {
                    for copy in entry["library"] as? [[String: Any]] ?? [] {
                        if let id = number(copy["itemId"]), id != series { shown.parents[id] = series }
                    }
                }
            }
        default: break
        }
        return shown
    }

    private static let shownAttribute = "app.antresol.shown"

    private struct ShownFile: Codable {
        var i: [Int64]
        var p: [[Int64]]
    }

    private static func writeShown(_ shown: Shown, to file: URL) {
        let value = ShownFile(i: shown.ids.sorted(), p: shown.parents.map { [$0.key, $0.value] })
        guard let data = try? JSONEncoder().encode(value) else { return }
        _ = data.withUnsafeBytes { bytes in
            file.withUnsafeFileSystemRepresentation { path -> Int32 in
                guard let path else { return -1 }
                return setxattr(path, shownAttribute, bytes.baseAddress, bytes.count, 0, 0)
            }
        }
    }

    private static func readShown(from file: URL) -> Shown? {
        file.withUnsafeFileSystemRepresentation { path -> Shown? in
            guard let path else { return nil }
            let size = getxattr(path, shownAttribute, nil, 0, 0, 0)
            guard size > 0 else { return nil }
            var data = Data(count: size)
            let read = data.withUnsafeMutableBytes { getxattr(path, shownAttribute, $0.baseAddress, size, 0, 0) }
            guard read == size, let value = try? JSONDecoder().decode(ShownFile.self, from: data) else { return nil }
            var shown = Shown(ids: Set(value.i))
            for pair in value.p where pair.count == 2 { shown.parents[pair[0]] = pair[1] }
            return shown
        }
    }

    // MARK: private

    private func folder(_ partition: String) -> URL {
        directory.appending(path: partition, directoryHint: .isDirectory)
    }

    private func url(_ partition: String, _ name: String) -> URL {
        folder(partition).appending(path: name, directoryHint: .notDirectory)
    }

    private func nextUse() -> Date {
        var now = Date()
        if now <= lastUse { now = lastUse.addingTimeInterval(0.001) }
        lastUse = now
        return now
    }

    /// Reads what an earlier run kept: the size, the last use (the file's
    /// modification date) and what each answer shows; a file of another
    /// shape (an interrupted write's leftover) goes.
    private func loadIndex() {
        guard index == nil else { return }
        var found: [String: [String: Entry]] = [:]
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
        for folder in (try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? [] {
            for file in (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys)) ?? [] {
                guard let values = try? file.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
                let name = file.lastPathComponent
                guard let dash = name.lastIndex(of: "-"), let kind = Kind(tag: name[..<dash]) else {
                    try? fm.removeItem(at: file)
                    continue
                }
                found[folder.lastPathComponent, default: [:]][name] =
                    Entry(bytes: values.fileSize ?? 0, used: values.contentModificationDate ?? .distantPast, kind: kind,
                          shown: Self.readShown(from: file))
            }
        }
        index = found
        evict()
    }

    /// Drops the least recently used answers until the cache is within its limits.
    private func evict() {
        guard var all = index else { return }
        var total = all.values.reduce(0) { $0 + $1.values.reduce(0) { $0 + $1.bytes } }
        var count = all.values.reduce(0) { $0 + $1.count }
        guard total > limits.maxBytes || count > limits.maxEntries else { return }
        let byAge = all.flatMap { partition, entries in entries.map { (partition, $0.key, $0.value) } }.sorted { $0.2.used < $1.2.used }
        for (partition, name, entry) in byAge {
            guard total > limits.maxBytes || count > limits.maxEntries else { break }
            try? FileManager.default.removeItem(at: url(partition, name))
            all[partition]?[name] = nil
            if all[partition]?.isEmpty == true { all[partition] = nil }
            total -= entry.bytes
            count -= 1
        }
        index = all
    }
}

/// A miss of a client that answers from the cache only (`APIClient.cachedReads`).
public struct ResponseCacheMiss: Error, Sendable {}
