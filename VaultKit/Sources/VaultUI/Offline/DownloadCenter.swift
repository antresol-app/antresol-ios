import Foundation
import Observation
import os
import VaultCore

/// Where «На это устройство» stands for one item.
public enum SaveState: Equatable, Sendable {
    case none
    /// Queued, or the server is making the device copy (0…1).
    case preparing(Double)
    /// The files are coming (0…1).
    case downloading(Double)
    case done
    /// The app was swiped away mid-download: «Повторить».
    case interrupted
    case failed(DownloadFailure)

    /// Queued, preparing or downloading.
    public var isActive: Bool {
        switch self {
        case .preparing, .downloading: true
        default: false
        }
    }

    /// The same phase with no progress in it (`.downloading(0)`).
    public var withoutProgress: SaveState {
        switch self {
        case .preparing: .preparing(0)
        case .downloading: .downloading(0)
        default: self
        }
    }
}

/// An item's phase and the quality its copy is made at, with no progress in
/// them: what a menu or a label needs to say what can be done.
public struct SavePhase: Equatable, Sendable {
    public var state: SaveState
    public var applied: QualityInfo?
}

/// A shelf of «На этом устройстве» and of the offline home.
public struct OfflineSection: Identifiable, Equatable, Sendable {
    public var title: String
    public var kind: DownloadKey.Kind
    public var entries: [OfflineEntry]
    public var id: DownloadKey.Kind { kind }
}

/// Where «Скачать сезон N» stands for one season.
public struct SeasonProgress: Equatable, Sendable {
    public enum State: Equatable, Sendable {
        /// Nothing of it saved or queued.
        case none
        /// Some episodes saved, nothing under way.
        case partial
        /// Episodes queued or being saved.
        case active
        /// Every episode saved.
        case done
    }

    public var total: Int
    public var done: Int
    /// Queued or being saved.
    public var active: Int
    /// The episodes' fractions over the season (a saved one counts 1).
    public var fraction: Double

    public var state: State {
        if total > 0, done == total { return .done }
        if active > 0 { return .active }
        return done > 0 ? .partial : .none
    }
}

/// A series' season on «На этом устройстве»: its episodes (saved, saving
/// and still queued) under one heading with the season's progress.
public struct SeasonGroup: Identifiable, Equatable, Sendable {
    public struct Row: Identifiable, Equatable, Sendable {
        public var entry: OfflineEntry
        /// Queued and not handed to the engine yet («В очереди»).
        public var pending: Bool
        public var id: DownloadKey { entry.key }
    }

    public var seriesId: Int64
    public var seriesTitle: String
    public var season: Int
    public var rows: [Row]

    public var id: String { "\(seriesId)-\(season)" }
    public var done: Int { rows.count { $0.entry.state == .done } }
    public var fraction: Double {
        rows.isEmpty ? 0 : rows.reduce(0) { $0 + ($1.entry.state == .done ? 1 : ($1.pending ? 0 : $1.entry.fraction)) } / Double(rows.count)
    }
    /// Something of it is still to come («Отменить загрузку сезона»).
    public var cancellable: Bool { rows.contains { $0.pending || DownloadCenter.state(of: $0.entry).isActive } }
}

/// The saved items of the signed-in profile as the screens show them, and
/// the «На это устройство» actions. It reads the download engine's library
/// (`OfflineMedia`: nothing while the profile is signed out) and polls it
/// once a second while something is being saved; the engine itself has no
/// change feed.
@MainActor @Observable
public final class DownloadCenter {
    /// Newest first.
    public private(set) var entries: [OfflineEntry] = [] {
        didSet {
            let active = entries.count { Self.state(of: $0).isActive }
            if active != activeCount { activeCount = active }
            let next = Dictionary(entries.map { ($0.key, SavePhase(state: Self.state(of: $0).withoutProgress, applied: $0.appliedQuality)) },
                                  uniquingKeysWith: { a, _ in a })
            if next != phases { phases = next }
        }
    }
    /// Each item's phase without its progress. `entries` changes every second
    /// of a download; this changes when an item changes phase (queued, saving,
    /// saved, failed). A screen that only says what can be done with an item
    /// (a «…» menu, a label) reads this, so a tick does not rebuild it.
    public private(set) var phases: [DownloadKey: SavePhase] = [:]
    /// Bytes of this profile's finished files.
    public private(set) var usedBytes: Int64 = 0
    /// What the other profiles keep on this device.
    public private(set) var otherProfilesBytes: Int64 = 0
    /// Free space on the volume (nil when unknown).
    public private(set) var freeBytes: Int64?
    /// The songs of the finished albums (a song's menu offers no save of its own for them).
    public private(set) var savedAlbumSongs: Set<Int64> = []
    /// Episodes waiting in the season queue (or under way from it).
    public private(set) var queued: [QueuedDownload] = []
    /// «Следующие серии автоматически», by series id.
    public private(set) var smartSeries: [Int64: SmartSeries] = [:]
    /// «Оставить»: kept episode ids.
    public private(set) var kept: Set<Int64> = []
    /// The season queue gave up episodes because the device is full.
    public private(set) var queueNoSpace = false
    /// «Загружать только по Wi-Fi» (default on); the engine reads it when a transfer starts, and moves the
    /// running ones when it changes.
    public var wifiOnly: Bool {
        didSet {
            defaults.set(wifiOnly, forKey: DownloadEngine.wifiOnlyKey)
            if wifiOnly != oldValue, let engine { Task { await engine.networkRuleChanged() } }
        }
    }

    /// The last action's work (tests await it).
    @ObservationIgnored public private(set) var lastAction: Task<Void, Never>?
    @ObservationIgnored public var pollInterval: Duration = .seconds(1)
    @ObservationIgnored private(set) var engine: DownloadEngine?
    @ObservationIgnored private(set) var account: ServerAccount?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let tokens: TokenStore
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    /// The shown profile's season queue (nil without an engine or a profile).
    @ObservationIgnored private(set) var queue: DownloadQueue?
    /// Smart downloads start only on Wi-Fi (tests replace it).
    @ObservationIgnored public var onWiFi: @Sendable () -> Bool = { DownloadCenter.wifi.isOnWiFi }
    /// Free space of a volume (tests replace it).
    @ObservationIgnored public var capacity: @Sendable (URL) -> Int64? = DownloadEngine.availableCapacity
    /// An account's server clock (the smart downloads' grace), nil until it
    /// has synced; the device's when unset (tests).
    @ObservationIgnored public var serverNow: (@Sendable (ServerAccount) async -> Date?)?
    /// The smart downloads' space check (AppModel sets it: it reads the episodes' sizes).
    @ObservationIgnored public var smartAdmit: DownloadQueue.Admit?
    nonisolated static let wifi = WiFiMonitor()
    /// Actions still running in the engine (a save waits for its device copy).
    @ObservationIgnored private var running = 0
    #if DEBUG
    /// Demo mode: fixed entries, no engine.
    @ObservationIgnored private var demo = false
    #endif
    /// The song ids of each finished album read so far, by album id, with
    /// the save they were read from (a removed and re-saved album is read again).
    @ObservationIgnored private var albumSongs: [Int64: (savedAt: Date, songs: Set<Int64>)] = [:]
    @ObservationIgnored private let log = Logger(subsystem: AppIdentifiers.logSubsystem, category: "downloads-ui")

    public init(defaults: UserDefaults, tokens: TokenStore) {
        self.defaults = defaults
        self.tokens = tokens
        wifiOnly = defaults.object(forKey: DownloadEngine.wifiOnlyKey) as? Bool ?? true
    }

    // MARK: wiring

    /// The engine (the app delegate's, or a test's).
    public func use(_ engine: DownloadEngine?) {
        guard engine !== self.engine else { return }
        self.engine = engine
        albumSongs = [:]
        makeQueue()
        if let engine {
            // a finished episode starts the next one, in a background launch too
            Task { [weak self] in await engine.observe { [weak self] in await self?.engineChanged() } }
        }
        Self.wifi.onChange { [weak self] _ in Task { @MainActor in await self?.queue?.tick() } }
        Task { await refresh() }
    }

    private func engineChanged() async {
        await queue?.tick()
        await refresh()
    }

    private func makeQueue() {
        guard let engine, let account else {
            queue = nil
            #if DEBUG
            if !demo { queued = [] }
            #else
            queued = []
            #endif
            smartSeries = [:]
            return
        }
        guard queue?.account != account else { return }
        // one queue per profile for the whole process: back to a profile, its queue is the same one
        let clock = serverNow
        let wifi = onWiFi
        let directory = engine.libraries.library(for: account).directory
        var accountClock: (@Sendable () async -> Date?)?
        if let clock { accountClock = { await clock(account) } }
        let ownClock = accountClock
        queue = engine.queues.queue(for: account) {
            DownloadQueue(account: account, directory: directory, saver: engine, serverNow: ownClock, onWiFi: wifi)
        }
    }

    /// The profile whose items are shown (nil: signed out, nothing shown).
    public func show(_ account: ServerAccount?) {
        guard account != self.account else { return }
        self.account = account
        albumSongs = [:]
        savedAlbumSongs = []
        smartSeries = [:]
        kept = []
        queueNoSpace = false
        makeQueue()
        #if DEBUG
        if !demo {
            entries = []
            queued = []
        }
        #else
        entries = []
        queued = []
        #endif
        Task { await refresh() }
    }

    #if DEBUG
    /// Demo mode: these entries and figures, no engine.
    func showDemo(_ list: [OfflineEntry], free: Int64, others: Int64, queued: [QueuedDownload] = []) {
        demo = true
        entries = list
        self.queued = queued
        usedBytes = list.reduce(0) { $0 + $1.bytes }
        freeBytes = free
        otherProfilesBytes = others
    }

    /// Demo mode has no engine: a delete takes the rows out and gives their space back.
    private func removeDemo(_ keys: Set<DownloadKey>) {
        let freed = entries.filter { keys.contains($0.key) }.reduce(Int64(0)) { $0 + $1.bytes }
        entries.removeAll { keys.contains($0.key) }
        queued.removeAll { keys.contains($0.request.key) }
        usedBytes -= freed
        freeBytes = freeBytes.map { $0 + freed }
    }
    #endif

    // MARK: what the screens read

    /// The documented mapping of an entry to the button's state.
    public static func state(of entry: OfflineEntry?) -> SaveState {
        guard let entry else { return .none }
        switch entry.state {
        case .queued: return .preparing(0)
        case .preparing: return .preparing(entry.prepareProgress ?? 0)
        case .downloading: return .downloading(entry.fraction)
        case .interrupted: return .interrupted
        case .failed: return .failed(entry.error ?? .other)
        case .done: return .done
        }
    }

    /// The state with its progress: for what draws the progress (a ring, a
    /// percentage), read in a leaf view of its own.
    public func state(for key: DownloadKey) -> SaveState {
        Self.state(of: entry(key))
    }

    /// The state without progress (`phases`): for menus and labels.
    public func phase(for key: DownloadKey) -> SaveState {
        phases[key]?.state ?? .none
    }

    /// The quality an item's copy is made at, once the server said (`phases`).
    public func appliedQuality(for key: DownloadKey) -> QualityInfo? {
        phases[key]?.applied
    }

    public func entry(_ key: DownloadKey) -> OfflineEntry? {
        entries.first { $0.key == key }
    }

    /// Items being saved (the toolbar badge; 0 hides it). Kept apart from
    /// `entries`, which change every second of a download: the badge's
    /// readers (the root view) are redrawn only when the number changes.
    public private(set) var activeCount = 0

    /// The finished items (what plays without the server).
    public var saved: [OfflineEntry] {
        entries.filter { $0.state == .done }
    }

    /// Every item in its shelf, in the screen's order.
    public var sections: [OfflineSection] { Self.sections(entries) }

    /// The shelves of finished items (the offline home).
    public var savedSections: [OfflineSection] { Self.sections(saved) }

    /// «Фильмы», «Сериалы», «Музыка», «Книги», «Аудиокниги», «Манга»; empty ones
    /// left out. «Музыка» (kind `.album`) holds the albums and the songs saved alone.
    static func sections(_ list: [OfflineEntry]) -> [OfflineSection] {
        let order: [(DownloadKey.Kind, String)] = [
            (.movie, L10n.tabMovies), (.episode, L10n.tabSeries), (.album, L10n.tabMusic),
            (.book, L10n.tabBooks), (.audiobook, L10n.sectionAudiobooks), (.comic, L10n.kindManga),
        ]
        return order.compactMap { kind, title in
            let items = list.filter { $0.key.kind == kind || (kind == .album && $0.key.kind == .track) }
            return items.isEmpty ? nil : OfflineSection(title: title, kind: kind, entries: items)
        }
    }

    /// The saved files of the shown profile (nil without an engine).
    var media: OfflineMedia? {
        guard let engine, let account else { return nil }
        return OfflineMedia(library: engine.libraries.library(for: account), tokens: tokens)
    }

    /// The saved songs a shuffle of `source` plays without the server: the
    /// tracks of every finished album entry (from its saved page) and the
    /// songs saved alone, each once. `.all`: all of them; `.artist`: the songs
    /// whose album artist (`artistId`) it is (compilation appearances only
    /// shuffle online); `.genre`: the saved albums whose genres contain it,
    /// case-insensitively (a song saved alone has no genres).
    public func savedTracks(for source: ShuffleSource) async -> [TrackDTO] {
        guard let media else { return [] }
        var out: [TrackDTO] = []
        var seen = Set<Int64>()
        func add(_ songs: [TrackDTO]) {
            for song in songs where seen.insert(song.id).inserted { out.append(song) }
        }
        for entry in saved {
            switch entry.key.kind {
            case .album:
                guard let album = await media.album(id: entry.key.id) else { continue }
                switch source {
                case .all:
                    add(album.tracks)
                case .artist(let id):
                    add(album.tracks.filter { $0.artistId == id })
                case .genre(let name):
                    if album.genres.contains(where: { $0.compare(name, options: .caseInsensitive) == .orderedSame }) {
                        add(album.tracks)
                    }
                }
            case .track:
                guard let song = await media.track(id: entry.key.id) else { continue }
                switch source {
                case .all: add([song])
                case .artist(let id) where song.artistId == id: add([song])
                case .artist, .genre: break
                }
            default:
                continue
            }
        }
        return out
    }

    // MARK: actions

    /// «Сохранить офлайн».
    public func save(_ request: DownloadRequest) {
        let queue = queue
        run { engine, account in
            // saved by hand: the smart downloads never delete it
            await queue?.markManual(request.key)
            await engine.save(request, account: account)
        }
    }

    /// «Отменить сохранение»: stops and forgets the partial download.
    public func cancel(_ key: DownloadKey) {
        remove([key])
    }

    /// «Удалить с устройства».
    public func remove(_ key: DownloadKey) {
        cancel(key)
    }

    /// Several at once («Изменить» in «Загрузки»): the queue forgets all of
    /// them first, so a freed slot starts none of those about to go.
    public func remove(_ keys: [DownloadKey]) {
        #if DEBUG
        if demo { return removeDemo(Set(keys)) }
        #endif
        let queue = queue
        run { engine, account in
            for key in keys { await queue?.forget(key) }
            for key in keys { await engine.remove(key, account: account) }
        }
    }

    // MARK: seasons

    /// «Скачать сезон N» after the space check: the episodes go to the queue.
    /// `claim`: every episode of the season (saved, queued or not) is the
    /// person's now; `retry`: stopped ones are retried. One task, in order.
    public func saveSeason(_ requests: [DownloadRequest], estimates: [DownloadKey: Int64] = [:], claim: [DownloadKey] = [],
                           retry: [DownloadKey] = []) {
        let queue = queue
        queueNoSpace = false
        run { engine, account in
            await queue?.markManual(claim + requests.map(\.key))
            for key in retry { await engine.retry(key, account: account) }
            if !requests.isEmpty { await queue?.enqueue(requests, origin: .season, estimates: estimates) }
        }
    }

    /// «Отменить загрузку сезона».
    public func cancelSeason(seriesId: Int64, season: Int) {
        let queue = queue
        run { _, _ in await queue?.cancelSeason(seriesId: seriesId, season: season) }
    }

    /// «Удалить сезон с устройства»: every saved episode of the season.
    public func removeSeason(seriesId: Int64, season: Int, episodes: [Int64]) {
        let queue = queue
        let keys = Set(episodes.map { DownloadKey(kind: .episode, id: $0) })
        let ofSeason: @Sendable (OfflineEntry) -> Bool = { keys.contains($0.key) || ($0.group?.seriesId == seriesId && $0.group?.season == season) }
        #if DEBUG
        if demo {
            let mine = entries.filter(ofSeason).map(\.key)
            let waiting = queued.filter { $0.request.group?.seriesId == seriesId && $0.request.group?.season == season }.map(\.request.key)
            return removeDemo(Set(mine + waiting))
        }
        #endif
        run { engine, account in
            await queue?.cancelSeason(seriesId: seriesId, season: season)
            // from the library, not from the list: a held copy is not in the list, and would come back later
            for e in await engine.libraries.library(for: account).entries() where ofSeason(e) { await engine.remove(e.key, account: account) }
        }
    }

    /// «Следующие серии автоматически» on or off for a series.
    public func setSmart(seriesId: Int64, title: String, enabled: Bool, seasons: [Season]) {
        let queue = queue
        let admit = smartAdmit
        run { _, _ in
            await queue?.setSmart(seriesId: seriesId, title: title, enabled: enabled)
            if enabled { await queue?.applySmart(seriesId: seriesId, seasons: seasons, admit: admit) }
        }
    }

    /// The series' episodes as the server has them now: smart downloads delete and fetch.
    public func applySmart(seriesId: Int64, seasons: [Season]) {
        guard smartSeries[seriesId]?.enabled == true else { return }
        let queue = queue
        let admit = smartAdmit
        run { _, _ in await queue?.applySmart(seriesId: seriesId, seasons: seasons, admit: admit) }
    }

    /// «Оставить» / «Не оставлять» on a saved episode.
    public func setKeep(_ episodeId: Int64, keep: Bool) {
        if keep { kept.insert(episodeId) } else { kept.remove(episodeId) }
        let queue = queue
        run { _, _ in await queue?.setKeep(episodeId, keep: keep) }
    }

    public func isSmart(_ seriesId: Int64) -> Bool { smartSeries[seriesId]?.enabled == true }

    /// The «Оставить» state of a saved episode (nil: not offered: not an episode, not saved).
    public func keep(_ key: DownloadKey) -> Bool? {
        guard key.kind == .episode, phases[key]?.state == .done else { return nil }
        return kept.contains(key.id)
    }

    /// The season's state for «Скачать сезон N».
    public func season(_ episodes: [Int64]) -> SeasonProgress {
        Self.season(episodes, entries: entries, queued: queued)
    }

    public static func season(_ episodes: [Int64], entries: [OfflineEntry], queued: [QueuedDownload]) -> SeasonProgress {
        let byKey = Dictionary(entries.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        let waiting = Set(queued.map(\.request.key))
        var done = 0, active = 0
        var sum = 0.0
        for id in episodes {
            let key = DownloadKey(kind: .episode, id: id)
            if let e = byKey[key] {
                if e.state == .done {
                    done += 1
                    sum += 1
                } else {
                    if state(of: e).isActive || waiting.contains(key) { active += 1 }
                    sum += e.fraction
                }
            } else if waiting.contains(key) {
                active += 1
            }
        }
        return SeasonProgress(total: episodes.count, done: done, active: active, fraction: episodes.isEmpty ? 0 : sum / Double(episodes.count))
    }

    /// The «Сериалы» rows by series and season: the saved and saving
    /// episodes with their group, plus the queued ones not started yet.
    public var seasonGroups: [SeasonGroup] { Self.seasonGroups(entries: entries, queued: queued) }

    /// Episodes saved before season downloads (no group): listed as they were.
    public var ungroupedEpisodes: [OfflineEntry] { entries.filter { $0.key.kind == .episode && $0.group == nil } }

    public static func seasonGroups(entries: [OfflineEntry], queued: [QueuedDownload]) -> [SeasonGroup] {
        var rows: [String: SeasonGroup] = [:]
        func add(_ entry: OfflineEntry, group: EpisodeGroup, pending: Bool) {
            let id = "\(group.seriesId)-\(group.season)"
            rows[id, default: SeasonGroup(seriesId: group.seriesId, seriesTitle: group.seriesTitle, season: group.season, rows: [])]
                .rows.append(SeasonGroup.Row(entry: entry, pending: pending))
        }
        let have = Set(entries.map(\.key))
        for e in entries where e.key.kind == .episode {
            if let g = e.group { add(e, group: g, pending: false) }
        }
        for q in queued where !have.contains(q.request.key) {
            guard let g = q.request.group else { continue }
            let r = q.request
            add(OfflineEntry(key: r.key, title: r.title, subtitle: r.subtitle, poster: r.poster, savedAt: q.addedAt, bytes: 0, state: .queued,
                             assets: [], error: nil, localProgress: nil, quality: r.quality, group: g), group: g, pending: true)
        }
        return rows.values.map { group in
            var g = group
            g.rows.sort { ($0.entry.group?.episode ?? 0) < ($1.entry.group?.episode ?? 0) }
            return g
        }
        .sorted { a, b in
            if a.seriesTitle != b.seriesTitle { return a.seriesTitle.localizedStandardCompare(b.seriesTitle) == .orderedAscending }
            if a.seriesId != b.seriesId { return a.seriesId < b.seriesId }
            return a.season == 0 ? false : b.season == 0 ? true : a.season < b.season
        }
    }

    /// A series' saves under way (being prepared, downloading, queued, or stopped and
    /// still to retry), every season, in the seasons' order: the ↓ popover's list.
    public func activeRows(seriesId: Int64) -> [SeasonGroup.Row] {
        Self.activeRows(seriesId: seriesId, groups: seasonGroups)
    }

    static func activeRows(seriesId: Int64, groups: [SeasonGroup]) -> [SeasonGroup.Row] {
        groups.filter { $0.seriesId == seriesId }.flatMap { g in
            g.rows.filter { $0.pending || $0.entry.state != .done }
        }
    }

    /// «Отменить все загрузки» of a series: every season's queue and save under way.
    public func cancelAll(seriesId: Int64) {
        let rows = activeRows(seriesId: seriesId)
        let seasons = Set(rows.compactMap { $0.entry.group?.season })
        let queue = queue
        run { engine, account in
            for season in seasons.sorted() { await queue?.cancelSeason(seriesId: seriesId, season: season) }
            for row in rows {
                await queue?.forget(row.entry.key)
                await engine.remove(row.entry.key, account: account)
            }
        }
    }

    /// Bytes the downloads under way and the queued episodes not started
    /// yet still need (the space checks count them).
    public var pendingBytes: Int64 { Self.pendingBytes(entries: entries, queued: queued) }

    public static func pendingBytes(entries: [OfflineEntry], queued: [QueuedDownload]) -> Int64 {
        let running = entries.filter { $0.state != .done }.reduce(Int64(0)) { total, e in
            total + e.assets.reduce(Int64(0)) { $0 + max(($1.asset.expectedBytes ?? 0) - $1.doneBytes, 0) }
        }
        let have = Set(entries.map(\.key))
        return running + queued.filter { !have.contains($0.request.key) }.reduce(Int64(0)) { $0 + ($1.estimatedBytes ?? 0) }
    }

    /// Free space now (nil when unknown).
    public func currentFreeBytes() -> Int64? {
        guard let engine else { return freeBytes }
        return capacity(engine.libraries.root)
    }

    /// «Повторить».
    public func retry(_ key: DownloadKey) {
        run { engine, account in await engine.retry(key, account: account) }
    }

    /// «Другие профили» → «Удалить».
    public func removeOtherProfiles() {
        run { engine, account in await engine.removeOtherProfiles(keeping: account) }
    }

    private func run(_ work: @escaping @Sendable (DownloadEngine, ServerAccount) async -> Void) {
        guard let engine, let account else {
            log.info("download action without an engine or a profile")
            return
        }
        running += 1
        let task = Task {
            await work(engine, account)
            running -= 1
            await refresh()
        }
        lastAction = task
        poll()
    }

    // MARK: refresh

    /// Reads the library again (and keeps polling while something is saved).
    public func refresh() async {
        await refresh(polled: false)
    }

    /// `polled`: the once-a-second pass while something is saved, which
    /// leaves out what a download of this profile does not change (the
    /// other profiles' size: a read of every other manifest).
    private func refresh(polled: Bool) async {
        #if DEBUG
        guard !demo else { return }
        #endif
        guard let engine, let account, let media else {
            entries = []
            albumSongs = [:]
            savedAlbumSongs = []
            usedBytes = 0
            otherProfilesBytes = 0
            return
        }
        if let queue {
            await queue.tick()
            let items = await queue.items()
            let smart = await queue.smart()
            let keptIds = await queue.kept()
            let full = await queue.noSpace()
            guard engine === self.engine, account == self.account else { return }
            if items != queued { queued = items }
            if keptIds != kept { kept = keptIds }
            if full.isEmpty != !queueNoSpace { queueNoSpace = !full.isEmpty }
            let map = Dictionary(smart.map { ($0.seriesId, $0) }, uniquingKeysWith: { a, _ in a })
            if map != smartSeries { smartSeries = map }
        }
        let list = await media.entries()
        // a newer profile or engine meanwhile: this answer is stale
        guard engine === self.engine, account == self.account else { return }
        let sorted = list.sorted { $0.savedAt > $1.savedAt }
        if sorted != entries { entries = sorted }
        let songs = await albumSongs(media)
        guard engine === self.engine, account == self.account else { return }
        albumSongs = songs
        let all = songs.values.reduce(into: Set<Int64>()) { $0.formUnion($1.songs) }
        if all != savedAlbumSongs { savedAlbumSongs = all }
        let used = await list.reduce(0) { $0 + $1.bytes } + media.heldBytes()
        guard engine === self.engine, account == self.account else { return }
        if used != usedBytes { usedBytes = used }
        if !polled {
            let others = await engine.libraries.library(for: account).otherProfilesBytes()
            if others != otherProfilesBytes { otherProfilesBytes = others }
        }
        // the volume's free space is a file-system call: not on the main actor, and in
        // the once-a-second passes only every `freeEvery` s (a download moves it slowly)
        if !polled || Date().timeIntervalSince(freeReadAt) >= Self.freeEvery {
            let free = await Self.read(capacity, engine.libraries.root)
            guard engine === self.engine, account == self.account else { return }
            freeReadAt = Date()
            if free != freeBytes { freeBytes = free }
        }
        if activeCount > 0 || queueBusy { poll() }
    }

    /// How often the polled passes read the volume's free space, in seconds.
    static let freeEvery: TimeInterval = 5

    @ObservationIgnored private var freeReadAt = Date.distantPast

    @concurrent
    nonisolated private static func read(_ capacity: @Sendable (URL) -> Int64?, _ root: URL) async -> Int64? {
        capacity(root)
    }

    /// The queue has episodes to start (not ones waiting out a backoff or for Wi-Fi).
    private var queueBusy: Bool {
        let now = Date()
        return queued.contains { item in
            guard entry(item.request.key)?.state != .done else { return false }
            if let at = item.notBefore, at > now { return false }
            return item.started || item.origin == .season
        }
    }

    /// The song ids of the finished albums, reading only the pages not read yet.
    private func albumSongs(_ media: OfflineMedia) async -> [Int64: (savedAt: Date, songs: Set<Int64>)] {
        var out: [Int64: (savedAt: Date, songs: Set<Int64>)] = [:]
        for entry in saved where entry.key.kind == .album {
            if let known = albumSongs[entry.key.id], known.savedAt == entry.savedAt {
                out[entry.key.id] = known
            } else if let album = await media.album(id: entry.key.id) {
                out[entry.key.id] = (entry.savedAt, Set(album.tracks.map(\.id)))
            }
        }
        return out
    }

    private func poll() {
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                try? await Task.sleep(for: self.pollInterval)
                await self.refresh(polled: true)
                if self.activeCount == 0 && self.running == 0 && !self.queueBusy { break }
            }
            self?.pollTask = nil
        }
    }
}
