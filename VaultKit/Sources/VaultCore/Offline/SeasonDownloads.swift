import Foundation

// Whole-season downloads and smart downloads: the pure parts (what to start,
// retry, give up, fetch and delete). `DownloadQueue` runs them.

/// How a queued episode got there.
public enum QueueOrigin: String, Codable, Sendable {
    /// «Скачать сезон N».
    case season
    /// «Следующие серии автоматически».
    case smart
}

/// An episode waiting for its turn in the season queue (or under way: the
/// item stays until its entry is saved, given up or removed).
public struct QueuedDownload: Codable, Hashable, Sendable, Identifiable {
    public var request: DownloadRequest
    public var origin: QueueOrigin
    /// Launches that count towards giving up (a wait for the server's copy
    /// limit does not count).
    public var attempts: Int
    /// Not retried before this (a backoff).
    public var notBefore: Date?
    /// Handed to the engine at least once.
    public var started: Bool
    public var addedAt: Date
    /// The expected size of its copy (the space check counts what has not started).
    public var estimatedBytes: Int64?
    /// Waiting for the server's copy limit (429): nothing new starts meanwhile.
    public var limited: Bool

    public var id: DownloadKey { request.key }

    public init(request: DownloadRequest, origin: QueueOrigin, attempts: Int = 0, notBefore: Date? = nil, started: Bool = false,
                addedAt: Date, estimatedBytes: Int64? = nil, limited: Bool = false) {
        self.request = request
        self.origin = origin
        self.attempts = attempts
        self.notBefore = notBefore
        self.started = started
        self.addedAt = addedAt
        self.estimatedBytes = estimatedBytes
        self.limited = limited
    }

    private enum CodingKeys: String, CodingKey {
        case request, origin, attempts, notBefore, started, addedAt, estimatedBytes, limited
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        request = try c.decode(DownloadRequest.self, forKey: .request)
        origin = (try? c.decodeIfPresent(QueueOrigin.self, forKey: .origin)) ?? .season
        attempts = (try? c.decodeIfPresent(Int.self, forKey: .attempts)) ?? 0
        notBefore = try? c.decodeIfPresent(Date.self, forKey: .notBefore)
        started = (try? c.decodeIfPresent(Bool.self, forKey: .started)) ?? false
        addedAt = (try? c.decodeIfPresent(Date.self, forKey: .addedAt)) ?? Date(timeIntervalSince1970: 0)
        estimatedBytes = try? c.decodeIfPresent(Int64.self, forKey: .estimatedBytes)
        limited = (try? c.decodeIfPresent(Bool.self, forKey: .limited)) ?? false
    }
}

/// «Следующие серии автоматически» of one series.
public struct SmartSeries: Codable, Hashable, Sendable {
    public static let defaultCount = 2
    /// A watched episode's copy is kept this long (server time) before it is deleted.
    public static let grace: TimeInterval = 24 * 3600

    public var seriesId: Int64
    public var seriesTitle: String
    public var enabled: Bool
    /// How many unwatched episodes are kept on the device.
    public var count: Int
    public var quality: String
    /// The episodes this switch saved itself: the only copies it ever deletes.
    public var fetched: Set<Int64>
    /// When (server time) each fetched episode was first seen watched on the
    /// server, while it stays watched (the grace runs from then).
    public var watchedSeen: [Int64: Date]

    public init(seriesId: Int64, seriesTitle: String, enabled: Bool = true, count: Int = SmartSeries.defaultCount,
                quality: String = "auto", fetched: Set<Int64> = [], watchedSeen: [Int64: Date] = [:]) {
        self.seriesId = seriesId
        self.seriesTitle = seriesTitle
        self.enabled = enabled
        self.count = count
        self.quality = quality
        self.fetched = fetched
        self.watchedSeen = watchedSeen
    }

    private enum CodingKeys: String, CodingKey {
        case seriesId, seriesTitle, enabled, count, quality, fetched, watchedSeen
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        seriesId = try c.decode(Int64.self, forKey: .seriesId)
        seriesTitle = (try? c.decodeIfPresent(String.self, forKey: .seriesTitle)) ?? ""
        enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? false
        count = (try? c.decodeIfPresent(Int.self, forKey: .count)) ?? Self.defaultCount
        quality = (try? c.decodeIfPresent(String.self, forKey: .quality)) ?? "auto"
        fetched = (try? c.decodeIfPresent(Set<Int64>.self, forKey: .fetched)) ?? []
        watchedSeen = (try? c.decodeIfPresent([Int64: Date].self, forKey: .watchedSeen)) ?? [:]
    }
}

/// What `DownloadQueue` keeps in `queue.json` next to the profile's manifest.
public struct DownloadQueueState: Codable, Hashable, Sendable {
    public var items: [QueuedDownload]
    public var smart: [SmartSeries]
    /// «Оставить»: saved episodes (by id) that are never deleted automatically.
    public var kept: Set<Int64>
    /// Episodes saved by hand, with when: never the smart downloads' to delete.
    public var manual: [Int64: Date]

    public init(items: [QueuedDownload] = [], smart: [SmartSeries] = [], kept: Set<Int64> = [], manual: [Int64: Date] = [:]) {
        self.items = items
        self.smart = smart
        self.kept = kept
        self.manual = manual
    }

    private enum CodingKeys: String, CodingKey { case items, smart, kept, manual }

    /// Tolerant: a field that is missing or unreadable is empty, and an
    /// unreadable item or series is skipped rather than failing the whole file.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = ((try? c.decodeIfPresent([Lossy<QueuedDownload>].self, forKey: .items)) ?? []).compactMap(\.value)
        smart = ((try? c.decodeIfPresent([Lossy<SmartSeries>].self, forKey: .smart)) ?? []).compactMap(\.value)
        kept = (try? c.decodeIfPresent(Set<Int64>.self, forKey: .kept)) ?? []
        manual = (try? c.decodeIfPresent([Int64: Date].self, forKey: .manual)) ?? [:]
    }

    private struct Lossy<T: Decodable>: Decodable {
        var value: T?
        init(from decoder: Decoder) throws { value = try? T(from: decoder) }
    }
}

/// The queue's rules. Episodes start in order, at most `maxInFlight` saves
/// at once (the next episode's copy is made while one downloads; the server
/// allows a profile 3 copies in its queue). A failed save is retried with
/// a doubling backoff; the server's copy limit (429) pauses new starts
/// without counting as a try; no room on the device gives up that episode
/// and the rest of its season (other seasons stay queued).
public enum DownloadQueuePolicy {
    public static let maxInFlight = 2
    public static let maxAttempts = 6
    /// The wait after the server's copy limit (429).
    public static let limitWait: TimeInterval = 60

    /// 30 s, 1 min, 2 min…: 8 min before the last of `maxAttempts` (never over an hour, whatever the attempt).
    public static func backoff(attempt: Int) -> TimeInterval {
        min(30 * pow(2, Double(max(attempt, 1) - 1)), 3600)
    }

    public enum Disposition: Equatable, Sendable {
        /// Again, not before this many seconds.
        case retry(after: TimeInterval)
        /// The server's copy limit: again after `limitWait`, not counted as a try.
        case wait(after: TimeInterval)
        /// Stop: the entry stays failed (its row offers «Повторить»).
        case giveUp
        /// The device is full: stop, and drop the season's episodes not started.
        case noSpace
    }

    /// What follows a stopped save after `attempts` launches.
    public static func disposition(state: OfflineEntry.State, error: DownloadFailure?, attempts: Int) -> Disposition {
        if state == .interrupted { return attempts > maxAttempts ? .giveUp : .retry(after: 0) }
        switch error {
        case .noSpace: return .noSpace
        case .serverNoSpace: return .giveUp
        case .tooMany, .http(429): return .wait(after: limitWait)
        case .http(let status) where (400..<500).contains(status) && status != 408: return .giveUp
        default: return attempts >= maxAttempts ? .giveUp : .retry(after: backoff(attempt: attempts))
        }
    }

    public enum Action: Equatable, Sendable {
        case save(DownloadRequest)
        case retry(DownloadKey)
    }

    public struct Step: Equatable, Sendable {
        public var items: [QueuedDownload]
        public var actions: [Action]
        /// The earliest backoff that ends (the queue looks again then).
        public var wakeAt: Date?
        /// Episodes given up because the device is full.
        public var noSpace: [DownloadKey]
    }

    /// One pass over the queue: drops what is saved, removed or given up,
    /// schedules retries, and starts what fits. `launching`: saves handed to
    /// the engine that have not returned (their entry may not exist yet).
    /// `onWiFi`: smart downloads start and retry only on Wi-Fi.
    public static func step(_ items: [QueuedDownload], entries: [DownloadKey: OfflineEntry], launching: Set<DownloadKey>,
                            now: Date, onWiFi: Bool) -> Step {
        var out: [QueuedDownload] = []
        var actions: [Action] = []
        var wakeAt: Date?
        var full: [DownloadKey] = []
        var fullSeasons: Set<SeasonRef> = []
        var inFlight = launching.count
        func wake(_ d: Date) { wakeAt = min(wakeAt ?? d, d) }

        // first what is under way (it holds the slots), then the rest in order
        var pending: [QueuedDownload] = []
        for var item in items {
            let key = item.request.key
            if launching.contains(key) {
                out.append(item)
                continue
            }
            guard let entry = entries[key] else {
                // started and gone: the person removed it
                if !item.started { pending.append(item) }
                continue
            }
            item.started = true
            switch entry.state {
            case .done:
                continue
            case .queued, .preparing, .downloading:
                item.notBefore = nil
                item.limited = false
                inFlight += 1
                out.append(item)
            case .failed, .interrupted:
                switch disposition(state: entry.state, error: entry.error, attempts: item.attempts) {
                case .giveUp:
                    continue
                case .noSpace:
                    full.append(key)
                    if let ref = SeasonRef(item.request.group) { fullSeasons.insert(ref) }
                    continue
                case .retry(let after):
                    if item.notBefore == nil { item.notBefore = now.addingTimeInterval(after) }
                    pending.append(item)
                case .wait(let after):
                    if item.notBefore == nil { item.notBefore = now.addingTimeInterval(after) }
                    item.limited = true
                    pending.append(item)
                }
            }
        }
        // the server's copy limit: nothing new starts until the waiting one is retried
        let limited = pending.contains { $0.limited && ($0.notBefore ?? now) > now }
        for var item in pending {
            if !item.started, let ref = SeasonRef(item.request.group), fullSeasons.contains(ref) { continue }
            if let at = item.notBefore, at > now {
                wake(at)
                out.append(item)
                continue
            }
            let blocked = (item.origin == .smart && !onWiFi) || (limited && !item.started)
            guard !blocked, inFlight < maxInFlight else {
                out.append(item)
                continue
            }
            actions.append(item.started ? .retry(item.request.key) : .save(item.request))
            if !item.limited { item.attempts += 1 }
            item.started = true
            item.limited = false
            item.notBefore = nil
            inFlight += 1
            out.append(item)
        }
        // keep the queue's own order
        let order = Dictionary(items.enumerated().map { ($1.request.key, $0) }, uniquingKeysWith: { a, _ in a })
        out.sort { (order[$0.request.key] ?? 0) < (order[$1.request.key] ?? 0) }
        return Step(items: out, actions: actions, wakeAt: wakeAt, noSpace: full)
    }

    private struct SeasonRef: Hashable {
        var series: Int64
        var season: Int
        init?(_ g: EpisodeGroup?) {
            guard let g else { return nil }
            series = g.seriesId
            season = g.season
        }
    }
}

/// «Следующие серии автоматически» (as Netflix's Smart Downloads): the next
/// `count` unwatched episodes after the last watched one are fetched. Only
/// the copies it fetched itself are ever deleted, and only when the server
/// has said the episode is watched for a whole `grace` (server time) and it
/// is not «Оставить». Anything saved by hand stays.
public enum SmartDownloadPolicy {
    public struct Plan: Equatable, Sendable {
        public var fetch: [Episode]
        public var delete: [DownloadKey]
        /// The settings' new `watchedSeen`.
        public var watchedSeen: [Int64: Date]
    }

    /// The episodes in viewing order: regular seasons in order, specials left out.
    public static func order(_ seasons: [Season]) -> [Episode] {
        seasons.filter { $0.number > 0 }.sorted { $0.number < $1.number }
            .flatMap { $0.episodes.sorted { $0.episodeNo < $1.episodeNo } }
    }

    /// `now`: the server's time. `kept`: «Оставить».
    public static func plan(episodes: [Episode], settings: SmartSeries, kept: Set<Int64>, saved: [Int64: OfflineEntry],
                            queued: Set<Int64>, now: Date) -> Plan {
        guard settings.enabled else { return Plan(fetch: [], delete: [], watchedSeen: [:]) }
        var seen: [Int64: Date] = [:]
        var delete: [DownloadKey] = []
        for ep in episodes where ep.watched && settings.fetched.contains(ep.id) {
            guard let entry = saved[ep.id] else { continue }
            // a clock that went back restarts the grace rather than ending it
            var at = settings.watchedSeen[ep.id] ?? now
            if at > now { at = now }
            seen[ep.id] = at
            if entry.state == .done, !kept.contains(ep.id), now.timeIntervalSince(at) >= SmartSeries.grace {
                delete.append(entry.key)
            }
        }
        let start = (episodes.lastIndex(where: \.watched) ?? -1) + 1
        let window = episodes.dropFirst(start).filter { !$0.watched }.prefix(max(settings.count, 0))
        let fetch = window.filter { saved[$0.id] == nil && !queued.contains($0.id) }
        return Plan(fetch: Array(fetch), delete: delete, watchedSeen: seen)
    }

    /// Re-checked right before a removal: still on, still fetched by it, not kept.
    public static func mayDelete(_ episodeId: Int64, settings: SmartSeries?, kept: Set<Int64>) -> Bool {
        guard let settings, settings.enabled else { return false }
        return settings.fetched.contains(episodeId) && !kept.contains(episodeId)
    }
}

/// Whether a season fits on the device before it is queued.
public enum SeasonEstimate {
    /// The bitrate caps of the server's qualities (internal/api/playback_quality.go), plus its AAC audio.
    static let caps: [String: Int64] = ["1080": 8_000_000, "720": 4_000_000, "480": 2_000_000]
    static let audioBitrate: Int64 = 192_000
    /// Kept free beyond the estimate: 10 % plus the engine's reserve.
    public static func required(_ bytes: Int64) -> Int64 {
        bytes + bytes / 10 + DownloadEngine.reserveBytes
    }

    /// The expected size of an episode's copy at `quality`: the source's for
    /// «Оригинал» and «Авто» (the most it can take), else the cap over the
    /// duration when that is smaller.
    public static func bytes(_ item: ItemDetail, quality: String) -> Int64 {
        DownloadPlan.videoParts(item).reduce(Int64(0)) { total, file in
            var size = max(file.size, 0)
            if let cap = caps[quality] {
                let ms = file.durationMs ?? Int64(item.runtime ?? 0) * 60_000
                if ms > 0 { size = size > 0 ? min(size, (cap + audioBitrate) * ms / 8000) : (cap + audioBitrate) * ms / 8000 }
            }
            return total + size
        }
    }

    public enum Check: Equatable, Sendable {
        case fits(bytes: Int64)
        /// `need` includes the margin.
        case tooBig(need: Int64, free: Int64)
    }

    /// `pending`: what downloads under way and queued episodes still need.
    public static func check(_ items: [ItemDetail], quality: String, free: Int64?, pending: Int64 = 0) -> Check {
        let total = items.reduce(Int64(0)) { $0 + bytes($1, quality: quality) }
        let need = required(total + pending)
        if let free, free < need { return .tooBig(need: need, free: free) }
        return .fits(bytes: total)
    }

    /// How many of `sizes`, in order, fit (smart downloads take what fits).
    public static func admit(_ sizes: [Int64], free: Int64?, pending: Int64 = 0) -> Int {
        guard let free else { return sizes.count }
        var total = pending
        for (n, size) in sizes.enumerated() {
            total += size
            if free < required(total) { return n }
        }
        return sizes.count
    }
}
