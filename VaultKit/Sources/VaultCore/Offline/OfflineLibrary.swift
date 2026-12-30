import Foundation
import os
import Synchronization

/// Why a download stopped. VaultUI turns it into words.
public enum DownloadFailure: Error, Codable, Sendable, Hashable {
    /// The device lacks room (the expected size plus a 512 MB reserve).
    case noSpace
    /// 507 from the device-copy queue.
    case serverNoSpace
    /// 429: the profile has too many copies in the queue.
    case tooMany
    /// The server answered a file with this status.
    case http(Int)
    case other
}

/// The resume point of a saved item on this device. `at` is device time;
/// compare it with a server time only through `ServerClock`.
public struct LocalProgress: Codable, Sendable, Hashable {
    public var positionMs: Int64?
    public var durationMs: Int64?
    public var locator: String?
    public var fraction: Double?
    public var at: Date

    public init(positionMs: Int64?, durationMs: Int64?, locator: String?, fraction: Double?, at: Date) {
        self.positionMs = positionMs
        self.durationMs = durationMs
        self.locator = locator
        self.fraction = fraction
        self.at = at
    }
}

/// One asset of an entry and how far it got.
public struct AssetState: Codable, Sendable, Hashable {
    public var asset: Asset
    /// The saved file (or, for an unzipped asset, its directory), relative to
    /// the entry directory.
    public var localPath: String?
    public var doneBytes: Int64
    public var finished: Bool
    /// Retries so far (503/429 answers and transfer failures).
    public var tries: Int
    /// The resume data file, next to the manifest.
    public var resumeData: String?

    public init(asset: Asset, localPath: String? = nil, doneBytes: Int64 = 0, finished: Bool = false, tries: Int = 0, resumeData: String? = nil) {
        self.asset = asset
        self.localPath = localPath
        self.doneBytes = doneBytes
        self.finished = finished
        self.tries = tries
        self.resumeData = resumeData
    }
}

/// A saved (or saving) item of one profile.
public struct OfflineEntry: Codable, Sendable, Hashable, Identifiable {
    public enum State: String, Codable, Sendable {
        case queued, preparing, downloading, interrupted, failed, done

        /// A manifest of an earlier build may say `paused`: stopped, and started over like an interrupted one.
        public init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            let text = try c.decode(String.self)
            guard let state = text == "paused" ? .interrupted : State(rawValue: text) else {
                throw DecodingError.dataCorruptedError(in: c, debugDescription: "not a download state: \(text)")
            }
            self = state
        }
    }

    public var key: DownloadKey
    public var title: String
    public var subtitle: String
    public var poster: String?
    public var savedAt: Date
    /// Bytes of the finished files.
    public var bytes: Int64
    public var state: State
    public var assets: [AssetState]
    public var error: DownloadFailure?
    public var localProgress: LocalProgress?
    /// A comic series: each volume's resume point on this device, by volume
    /// id (the reader records progress under the volume, not the series).
    public var volumeProgress: [Int64: LocalProgress]?
    /// Video: the quality the copies are made at (kept for a re-prepare).
    public var quality: String?
    /// Video: the copy progress of the parts being prepared (0…1).
    public var prepareProgress: Double?
    /// Video: what the server makes the copies at (`CopyStatus.quality`), once it says.
    public var appliedQuality: QualityInfo?
    /// An episode: its series and season (nil for saves made before season downloads).
    public var group: EpisodeGroup?
    /// Video: the voice-overs picked by hand for this save (kept for a save started over).
    public var audioPicks: [AudioPick]?
    /// Video: the tracks each file's copy was asked with (kept for a re-prepare).
    public var fileAudio: [FileAudio]?
    /// Video: the tracks the (first) copy carries, in order: the offline player's names for them.
    public var audioTracks: [SavedAudioTrack]?
    /// Video: the skip segments and the next episode, for playing offline
    /// (nil until first fetched from the server; `SavedPlayback`).
    public var playback: SavedPlayback?
    /// «Not found» in a row from the server about the title (nil: its last answer was the page).
    public var missing: Missing?

    /// `count` answers, the first at `since`. While there is one the copy is held: kept on the device, but neither
    /// listed nor playable (`OfflineMedia`), as a title hidden from the profile answers like one that is gone.
    public struct Missing: Codable, Sendable, Hashable {
        public var count: Int
        public var since: Date
    }

    public var id: DownloadKey { key }

    public init(key: DownloadKey, title: String, subtitle: String, poster: String?, savedAt: Date, bytes: Int64, state: State,
                assets: [AssetState], error: DownloadFailure?, localProgress: LocalProgress?, quality: String? = nil,
                prepareProgress: Double? = nil, appliedQuality: QualityInfo? = nil, group: EpisodeGroup? = nil) {
        self.key = key
        self.title = title
        self.subtitle = subtitle
        self.poster = poster
        self.savedAt = savedAt
        self.bytes = bytes
        self.state = state
        self.assets = assets
        self.error = error
        self.localProgress = localProgress
        self.quality = quality
        self.prepareProgress = prepareProgress
        self.appliedQuality = appliedQuality
        self.group = group
    }

    /// A comic series entry that holds the volume `id` (`vol-<id>/…` assets).
    public func hasVolume(_ id: Int64) -> Bool {
        assets.contains { $0.asset.localBase == "vol-\(id)/detail" }
    }

    /// The finished bytes over the expected total (unknown sizes count as done bytes).
    public var fraction: Double {
        let expected = assets.reduce(Int64(0)) { $0 + max($1.asset.expectedBytes ?? $1.doneBytes, $1.doneBytes) }
        let done = assets.reduce(Int64(0)) { $0 + $1.doneBytes }
        guard expected > 0 else { return assets.isEmpty ? 0 : Double(assets.count { $0.finished }) / Double(assets.count) }
        return min(1, Double(done) / Double(expected))
    }
}

/// The saved items of one profile on this device:
/// `<root>/<serverId>/<userId>/manifest.json` plus a directory per entry
/// (`<kind>-<id>/`). The manifest is written atomically after every change;
/// every file is kept out of backups. An entry is `done` only when every
/// asset is finished and its file exists.
public actor OfflineLibrary {
    public nonisolated let account: ServerAccount
    public nonisolated let root: URL
    /// `<root>/<account.storageKey>/`.
    public nonisolated let directory: URL
    private var manifest: [OfflineEntry]
    /// Its files were deleted (`OfflineLibraries.removeOtherProfiles`): it
    /// holds nothing and never writes again, whoever still has a reference.
    private var invalidated = false
    /// The manifest was read (or there was none): false after it was set
    /// aside (it does not decode) or could not be read, when the entries are
    /// not the whole story.
    public private(set) var manifestReadable = true
    /// The manifest is there but could not be read (`AtomicFile.Stored.unread`):
    /// it stays where it is and nothing is written over it until it can be.
    private var manifestUnread = false
    private let read: AtomicFile.Reader
    private let log = Logger(subsystem: AppIdentifiers.logSubsystem, category: "offline")

    public init(root: URL, account: ServerAccount, read: @escaping AtomicFile.Reader = { try AtomicFile.contents(of: $0) }) {
        self.root = root
        self.account = account
        self.read = read
        directory = root.appending(path: account.storageKey, directoryHint: .isDirectory)
        let url = directory.appending(path: "manifest.json")
        switch Self.load(url, read) {
        case .absent:
            manifest = []
            Self.removeStray(in: directory, keeping: [], log: log)
        case .value(let entries):
            manifest = entries
            Self.removeStray(in: directory, keeping: Set(entries.map(\.key.directoryName)), log: log)
        case .unread(let error):
            // it may be readable in a moment (before the first unlock, an I/O
            // error): the manifest and the files stay as they are
            manifest = []
            manifestReadable = false
            manifestUnread = true
            log.error("offline manifest cannot be read now, left in place, files kept: \(String(describing: error), privacy: .public)")
        case .damaged(let error):
            // never sweep on a manifest that does not decode: the files stay,
            // the manifest is kept aside (a newer build's schema, damage)
            manifest = []
            manifestReadable = false
            log.error("offline manifest does not decode, moved aside, files kept: \(String(describing: error), privacy: .public)")
        }
    }

    private static func load(_ url: URL, _ read: AtomicFile.Reader) -> AtomicFile.Stored<[OfflineEntry]> {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        return AtomicFile.load(url, aside: "bad", read: read) { try decoder.decode([OfflineEntry].self, from: $0) }
    }

    /// The manifest could not be read when the library opened: once it can,
    /// its entries come back (one saved meanwhile replaces the manifest's).
    /// Nothing is swept here; the next launch does that on a manifest it read.
    private func restore() {
        guard manifestUnread else { return }
        switch Self.load(manifestURL, read) {
        case .unread:
            return
        case .absent:
            manifestUnread = false
            manifestReadable = true
        case .damaged:
            manifestUnread = false
        case .value(let saved):
            manifestUnread = false
            manifestReadable = true
            manifest = saved.filter { old in !manifest.contains { $0.key == old.key } } + manifest
        }
    }

    /// Entry directories (`<kind>-<id>`) and resume files
    /// (`<kind>-<id>-<n>.resume`) the manifest does not list hold nothing
    /// anyone can open: files of a save whose manifest was never written
    /// (builds before the percent-encoded-path fix) or of a removal cut
    /// short. They are deleted when the library opens, but only after a
    /// manifest that is absent or read cleanly, and never while a manifest
    /// set aside as unreadable (`manifest.json.bad`) exists.
    private static func removeStray(in directory: URL, keeping: Set<String>, log: Logger) {
        let fm = FileManager.default
        // a manifest was once set aside (unreadable): the files may be its
        // entries, so nothing is swept while `manifest.json.bad` exists
        guard !fm.fileExists(atPath: directory.appending(path: "manifest.json.bad").path(percentEncoded: false)) else { return }
        guard let names = try? fm.contentsOfDirectory(atPath: directory.path(percentEncoded: false)) else { return }
        var removed = 0
        for name in names {
            var base = name
            if name.hasSuffix(".resume") {
                // `<kind>-<id>-<n>.resume`
                let stem = name.dropLast(".resume".count)
                guard let dash = stem.lastIndex(of: "-"), Int(stem[stem.index(after: dash)...]) != nil else { continue }
                base = String(stem[..<dash])
            }
            guard !keeping.contains(base) else { continue }
            let parts = base.split(separator: "-", maxSplits: 1)
            guard parts.count == 2, DownloadKey.Kind(rawValue: String(parts[0])) != nil, Int64(parts[1]) != nil else { continue }
            do {
                try fm.removeItem(at: directory.appending(path: name))
                removed += 1
            } catch {
                log.error("stray \(name, privacy: .public) not removed: \(String(describing: error), privacy: .public)")
            }
        }
        if removed > 0 { log.info("removed \(removed) stray offline item(s) of \(directory.lastPathComponent, privacy: .public)") }
    }

    /// `Application Support/Vault/Offline`.
    public static var defaultRoot: URL {
        AppIdentifiers.applicationSupport.appending(path: "Vault/Offline", directoryHint: .isDirectory)
    }

    /// The manifest is there and still cannot be read (tried again here): what is saved is not known yet.
    func isUnread() -> Bool {
        restore()
        return manifestUnread
    }

    private var manifestURL: URL { directory.appending(path: "manifest.json") }

    // MARK: entries

    public func entries() -> [OfflineEntry] {
        restore()
        return manifest
    }

    public func entry(_ key: DownloadKey) -> OfflineEntry? {
        manifest.first { $0.key == key }
    }

    /// Adds or replaces the entry. A claimed `done` is checked against the files.
    public func upsert(_ entry: OfflineEntry) {
        guard !invalidated else { return }
        var e = entry
        e.bytes = bytes(of: e)
        if e.state == .done, !isComplete(e) { e.state = .downloading }
        if let i = manifest.firstIndex(where: { $0.key == e.key }) {
            manifest[i] = e
        } else {
            manifest.append(e)
        }
        save()
    }

    /// Removes the entry, its files and its resume data.
    public func remove(_ key: DownloadKey) {
        if let e = entry(key) {
            for a in e.assets { if let r = a.resumeData { try? FileManager.default.removeItem(at: directory.appending(path: r)) } }
        }
        try? FileManager.default.removeItem(at: entryDirectory(key))
        manifest.removeAll { $0.key == key }
        save()
    }

    public func usedBytes() -> Int64 {
        manifest.reduce(0) { $0 + $1.bytes }
    }

    /// What the other profiles (of any server) keep on this device.
    public func otherProfilesBytes() -> Int64 {
        otherManifests().reduce(0) { total, url in total + Self.read(url).reduce(0) { $0 + $1.bytes } }
    }

    /// The other profiles' directories (`<root>/<serverId>/<userId>/`).
    func otherProfileDirectories() -> [URL] {
        otherManifests().map { $0.deletingLastPathComponent() }
    }

    /// Forgets everything and stops writing (its directory is being deleted).
    func invalidate() {
        invalidated = true
        manifest = []
    }

    /// One more «not found» about the entry's title; the run of them so far (nil: not saved here).
    @discardableResult
    func noteMissing(_ key: DownloadKey, at now: Date) -> OfflineEntry.Missing? {
        guard let i = manifest.firstIndex(where: { $0.key == key }) else { return nil }
        var missing = manifest[i].missing ?? OfflineEntry.Missing(count: 0, since: now)
        missing.count += 1
        manifest[i].missing = missing
        save()
        return missing
    }

    /// The server answered about the title: the copy is as good as ever, and the count starts over.
    func clearMissing(_ key: DownloadKey) {
        guard let i = manifest.firstIndex(where: { $0.key == key }), manifest[i].missing != nil else { return }
        manifest[i].missing = nil
        save()
    }

    public func setLocalProgress(_ progress: LocalProgress?, for key: DownloadKey) {
        guard let i = manifest.firstIndex(where: { $0.key == key }) else { return }
        manifest[i].localProgress = progress
        save()
    }

    /// A position recorded while a saved item plays or is read (the item of
    /// any kind but music (an album or a song) with this id, or a volume of a saved comic
    /// series). The newest `at` wins, so writes that arrive out of order
    /// cannot step it back.
    public func recordLocalProgress(_ progress: LocalProgress, itemId: Int64) {
        guard !invalidated else { return }
        if let i = manifest.firstIndex(where: { $0.key.id == itemId && $0.key.kind != .album && $0.key.kind != .track }) {
            if let old = manifest[i].localProgress, old.at > progress.at { return }
            manifest[i].localProgress = progress
            save()
            return
        }
        guard let i = manifest.firstIndex(where: { $0.key.kind == .comic && $0.hasVolume(itemId) }) else { return }
        if let old = manifest[i].volumeProgress?[itemId], old.at > progress.at { return }
        manifest[i].volumeProgress = (manifest[i].volumeProgress ?? [:]).merging([itemId: progress]) { $1 }
        save()
    }

    /// Several saved videos' skip segments and next episodes at once: one
    /// manifest write for all of them (a refresh of every saved video).
    public func setPlayback(_ playbacks: [DownloadKey: SavedPlayback?]) {
        guard !invalidated else { return }
        var changed = false
        for (key, playback) in playbacks {
            guard let i = manifest.firstIndex(where: { $0.key == key }), manifest[i].playback != playback else { continue }
            manifest[i].playback = playback
            changed = true
        }
        if changed { save() }
    }

    /// Replaces one volume's resume point of a saved comic series.
    public func setVolumeProgress(_ progress: LocalProgress?, volumeId: Int64, for key: DownloadKey) {
        guard let i = manifest.firstIndex(where: { $0.key == key }) else { return }
        var map = manifest[i].volumeProgress ?? [:]
        map[volumeId] = progress
        manifest[i].volumeProgress = map.isEmpty ? nil : map
        save()
    }

    /// The transfer's running byte count (kept in memory; written with the next change).
    func setDoneBytes(_ bytes: Int64, for transfer: TransferID) {
        guard let i = manifest.firstIndex(where: { $0.key == transfer.key }), manifest[i].assets.indices.contains(transfer.asset) else { return }
        manifest[i].assets[transfer.asset].doneBytes = bytes
    }

    // MARK: files

    public nonisolated func entryDirectory(_ key: DownloadKey) -> URL {
        directory.appending(path: key.directoryName, directoryHint: .isDirectory)
    }

    /// The saved file of a finished asset (nil while it is not there).
    public func fileURL(_ key: DownloadKey, asset index: Int) -> URL? {
        guard let e = entry(key), e.assets.indices.contains(index), e.assets[index].finished,
              let path = e.assets[index].localPath else { return nil }
        let url = entryDirectory(key).appending(path: path)
        return FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) ? url : nil
    }

    /// Takes a downloaded file (the transport's `.incoming` copy) as the
    /// asset's file, named `<localBase>.<ext>` by `contentType`. An `unzip`
    /// asset is expanded into its directory and the zip deleted. The asset
    /// is then finished, and the entry `done` when it was the last one.
    @discardableResult
    public func adoptIncoming(_ url: URL, for transfer: TransferID, contentType: String?) throws -> URL {
        guard !invalidated, let i = manifest.firstIndex(where: { $0.key == transfer.key }), manifest[i].assets.indices.contains(transfer.asset) else {
            try? FileManager.default.removeItem(at: url)
            throw CocoaError(.fileNoSuchFile)
        }
        let asset = manifest[i].assets[transfer.asset].asset
        let dir = entryDirectory(transfer.key)
        let ext = DownloadPlan.fileExtension(contentType: contentType, remotePath: asset.remotePath)
        let relative = asset.localBase + "." + ext
        let target = dir.appending(path: relative)
        let fm = FileManager.default
        try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try excludeFromBackup(directory)
        if fm.fileExists(atPath: target.path(percentEncoded: false)) { try fm.removeItem(at: target) }
        try fm.moveItem(at: url, to: target)
        var localPath = relative
        var final = target
        if asset.unzip {
            let into = target.deletingLastPathComponent()
            do {
                try StoreZip.extract(target, to: into)
            } catch {
                try? fm.removeItem(at: target)
                throw error
            }
            try? fm.removeItem(at: target)
            localPath = (asset.localBase as NSString).deletingLastPathComponent
            final = into
        }
        try excludeFromBackup(final)
        var state = manifest[i].assets[transfer.asset]
        state.finished = true
        state.localPath = localPath.isEmpty ? "." : localPath
        state.doneBytes = Self.size(of: final)
        if let r = state.resumeData { try? fm.removeItem(at: directory.appending(path: r)) }
        state.resumeData = nil
        manifest[i].assets[transfer.asset] = state
        manifest[i].bytes = bytes(of: manifest[i])
        if manifest[i].assets.allSatisfy(\.finished), isComplete(manifest[i]) {
            manifest[i].state = .done
            manifest[i].error = nil
        }
        save()
        return final
    }

    /// Replaces the asset's file with `data` (the engine's detail JSON, the
    /// reconciler's refreshed one) and finishes it. The same bytes as the
    /// saved file's write nothing (the manifest would be rewritten whole).
    func write(_ data: Data, for transfer: TransferID, contentType: String) throws {
        if let saved = fileURL(transfer.key, asset: transfer.asset), (try? Data(contentsOf: saved)) == data { return }
        // not in .incoming: that is the transport's, and the launch sweep cleans it
        let temp = directory.appending(path: ".writing/\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temp.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: temp)
        try adoptIncoming(temp, for: transfer, contentType: contentType)
    }

    /// Keeps resume data of the asset next to the manifest; returns its file name.
    func saveResumeData(_ data: Data, for transfer: TransferID) -> String? {
        let name = "\(transfer.key.directoryName)-\(transfer.asset).resume"
        do {
            try AtomicFile.write(data, to: directory.appending(path: name), permissions: 0o600)
            try excludeFromBackup(directory.appending(path: name))
            return name
        } catch {
            log.error("resume data not saved: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    func resumeData(named name: String) -> Data? {
        try? Data(contentsOf: directory.appending(path: name))
    }

    func deleteResumeData(named name: String) {
        try? FileManager.default.removeItem(at: directory.appending(path: name))
    }

    // MARK: private

    private func isComplete(_ e: OfflineEntry) -> Bool {
        let dir = entryDirectory(e.key)
        return e.assets.allSatisfy { a in
            guard a.finished, let path = a.localPath else { return false }
            return FileManager.default.fileExists(atPath: dir.appending(path: path).path(percentEncoded: false))
        }
    }

    private func bytes(of e: OfflineEntry) -> Int64 {
        e.assets.reduce(0) { $0 + ($1.finished ? $1.doneBytes : 0) }
    }

    private func otherManifests() -> [URL] {
        let fm = FileManager.default
        var out: [URL] = []
        let servers = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        for server in servers {
            let users = (try? fm.contentsOfDirectory(at: server, includingPropertiesForKeys: nil)) ?? []
            for user in users where user.standardizedFileURL.path(percentEncoded: false) != directory.standardizedFileURL.path(percentEncoded: false) {
                let m = user.appending(path: "manifest.json")
                if fm.fileExists(atPath: m.path(percentEncoded: false)) { out.append(m) }
            }
        }
        return out
    }

    private func excludeFromBackup(_ url: URL) throws {
        try AtomicFile.excludeFromBackup(url)
    }

    private func save() {
        guard !invalidated else { return }
        restore()
        guard !manifestUnread else {
            log.error("offline manifest not saved: the file cannot be read yet")
            return
        }
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            encoder.dateEncodingStrategy = .millisecondsSince1970
            try AtomicFile.write(try encoder.encode(manifest), to: manifestURL, permissions: 0o600)
            try excludeFromBackup(directory)
            try excludeFromBackup(manifestURL)
        } catch {
            log.error("offline manifest not saved: \(String(describing: error), privacy: .public)")
        }
    }

    private static func read(_ url: URL) -> [OfflineEntry] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        return (try? decoder.decode([OfflineEntry].self, from: data)) ?? []
    }

    /// A file's size, or a directory's total.
    static func size(of url: URL) -> Int64 {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path(percentEncoded: false), isDirectory: &isDir) else { return 0 }
        guard isDir.boolValue else { return (try? fm.attributesOfItem(atPath: url.path(percentEncoded: false))[.size] as? Int64) ?? 0 }
        var total: Int64 = 0
        guard let walk = fm.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        for case let f as URL in walk {
            total += Int64((try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return total
    }
}

/// One `OfflineLibrary` per profile, shared by the download engine, the
/// players' `OfflineMedia` and the reconciler (two actors on one manifest
/// would overwrite each other).
public final class OfflineLibraries: Sendable {
    public let root: URL
    private let libraries = Mutex<[String: OfflineLibrary]>([:])
    private let read: AtomicFile.Reader

    public convenience init(root: URL = OfflineLibrary.defaultRoot) {
        self.init(root: root, read: { try AtomicFile.contents(of: $0) })
    }

    /// `read`: how the manifests are read (tests make it fail).
    init(root: URL, read: @escaping AtomicFile.Reader) {
        self.root = root
        self.read = read
    }

    /// «Удалить» next to «Другие профили»: every profile's downloads except
    /// `account`'s. The cached libraries of those profiles are invalidated and
    /// evicted first (a cached actor would otherwise write its old manifest
    /// back), then their directories are deleted. The engine's
    /// `removeOtherProfiles(keeping:)` also cancels their transfers.
    public func removeOtherProfiles(keeping account: ServerAccount) async {
        let evicted = libraries.withLock { all in
            let others = all.filter { $0.key != account.storageKey }
            for key in others.keys { all[key] = nil }
            return Array(others.values)
        }
        for library in evicted { await library.invalidate() }
        for dir in await library(for: account).otherProfileDirectories() {
            try? FileManager.default.removeItem(at: dir)
        }
    }

    public func library(for account: ServerAccount) -> OfflineLibrary {
        libraries.withLock { all in
            if let l = all[account.storageKey] { return l }
            let l = OfflineLibrary(root: root, account: account, read: read)
            all[account.storageKey] = l
            return l
        }
    }
}
