import Foundation
import os

/// What a saved movie or episode needs from the server to play offline as it
/// plays online: the recap, intro and credits of each part's file (the skip
/// pills, «Пропускать сам») and, for an episode, the series' next one (the
/// up-next card). Kept in the entry (`OfflineEntry.playback`); fetched when
/// the download is done, again after a time offline (`Reconciler`) and when
/// the saved copy is played with the server there, as the server finds the
/// segments some time after a file arrives.
public struct SavedPlayback: Codable, Sendable, Hashable {
    /// The segments by file id (a part's file); a file missing here is not known yet.
    public var segments: [Int64: [PlaySegment]]
    /// An episode: the next one in the series' order (nil: the last one, or not known).
    public var next: Episode?
    /// An episode: `next` was read from the series (false: never fetched).
    public var nextKnown: Bool
    /// When every part's segments (and an episode's series) were last read
    /// in full; nil: never (a refresh soon after skips it, `SavedPlaybackRefresh`).
    public var fetchedAt: Date?

    public init(segments: [Int64: [PlaySegment]] = [:], next: Episode? = nil, nextKnown: Bool = false, fetchedAt: Date? = nil) {
        self.segments = segments
        self.next = next
        self.nextKnown = nextKnown
        self.fetchedAt = fetchedAt
    }

    /// Read in full less than `age` before `now`.
    func isFresh(_ age: TimeInterval, now: Date) -> Bool {
        guard age > 0, let fetchedAt else { return false }
        return now.timeIntervalSince(fetchedAt) < age
    }

    /// The episodes in viewing order, as the player goes on: seasons in
    /// order, each by episode number, specials last.
    public static func order(_ seasons: [Season]) -> [Episode] {
        seasons.sorted { a, b in a.number == 0 ? false : b.number == 0 ? true : a.number < b.number }
            .flatMap { $0.episodes.sorted { $0.episodeNo < $1.episodeNo } }
    }

    /// The episode right after `id` in the series' order (the profile's
    /// «next» is left out: it changes with what is watched).
    public static func next(after id: Int64, in series: ItemDetail) -> Episode? {
        let order = order(series.seasons)
        guard let i = order.firstIndex(where: { $0.id == id }), order.indices.contains(i + 1) else { return nil }
        return order[i + 1]
    }
}

/// Fetches `SavedPlayback` for saved videos. A server without
/// `GET /api/files/{id}/segments` (404) leaves the segments as they were,
/// quietly; any other failure but `APIError.offline` is logged and skipped.
public struct SavedPlaybackRefresh: Sendable {
    public let library: OfflineLibrary
    private let log = Logger(subsystem: AppIdentifiers.logSubsystem, category: "saved-playback")

    public init(library: OfflineLibrary) {
        self.library = library
    }

    /// A saved copy played with the server there is not asked about again sooner.
    public static let playInterval: TimeInterval = 30 * 60
    /// After a time offline (`Reconciler`), the saved videos read this long ago are asked about again.
    public static let reconcileInterval: TimeInterval = 6 * 60 * 60

    /// Refreshes the done movies and episodes among `keys` (all of them when
    /// nil); each series is asked for once. One read in full less than
    /// `olderThan` ago is left as it is (0: always asked). What was read is
    /// written to the manifest once, at the end (also when the connection is
    /// lost on the way). Throws `APIError.offline` only.
    public func refresh(_ api: APIClient, keys: [DownloadKey]? = nil, olderThan: TimeInterval = 0, now: Date = Date()) async throws {
        var seriesCache: [Int64: ItemDetail?] = [:]
        let entries = await library.entries().filter { e in
            e.state == .done && (e.key.kind == .movie || e.key.kind == .episode) && (keys?.contains(e.key) ?? true)
                && !(e.playback?.isFresh(olderThan, now: now) ?? false)
        }
        var read: [DownloadKey: SavedPlayback?] = [:]
        do {
            for entry in entries {
                guard let item = await savedItem(entry) else { continue }
                var playback = entry.playback ?? SavedPlayback()
                var complete = true
                for file in DownloadPlan.videoParts(item) {
                    do {
                        playback.segments[file.id] = try await api.fileSegments(fileId: file.id)
                    } catch APIError.offline {
                        throw APIError.offline
                    } catch APIError.notFound {
                        // an older server (or the file is gone): what was kept stays
                    } catch {
                        complete = false
                        log.info("segments of file \(file.id): \(String(describing: error), privacy: .public)")
                    }
                }
                if entry.key.kind == .episode, let seriesId = item.seriesId ?? entry.group?.seriesId {
                    if seriesCache[seriesId] == nil {
                        do {
                            seriesCache[seriesId] = .some(try await api.item(id: seriesId))
                        } catch APIError.offline {
                            throw APIError.offline
                        } catch {
                            log.info("series \(seriesId) for the next episode: \(String(describing: error), privacy: .public)")
                            seriesCache[seriesId] = .some(nil)
                        }
                    }
                    if let series = seriesCache[seriesId] ?? nil {
                        playback.next = SavedPlayback.next(after: entry.key.id, in: series)
                        playback.nextKnown = true
                    } else {
                        complete = false
                    }
                }
                // a failure leaves it to be asked again next time, however soon
                playback.fetchedAt = complete ? now : entry.playback?.fetchedAt
                read[entry.key] = playback
            }
        } catch {
            await library.setPlayback(read)
            throw error
        }
        await library.setPlayback(read)
    }

    private func savedItem(_ entry: OfflineEntry) async -> ItemDetail? {
        guard let i = entry.assets.firstIndex(where: { $0.asset.localBase == "detail" }),
              let url = await library.fileURL(entry.key, asset: i),
              let data = try? Data(contentsOf: url)
        else { return nil }
        return try? APIClient.decoder.decode(ItemDetail.self, from: data)
    }
}
