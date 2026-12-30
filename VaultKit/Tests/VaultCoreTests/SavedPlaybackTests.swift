import Foundation
import Testing
@testable import VaultCore

/// The skip segments and next episode kept with a saved video
/// (`SavedPlaybackRefresh`, `OfflineMedia.localVideo`/`savedNextEpisode`).
@Suite struct SavedPlaybackTests {
    struct Setup {
        let root = OfflineFixtures.root()
        let account = OfflineFixtures.account()
        let tokens = MemoryTokenStore()
        let library: OfflineLibrary
        var media: OfflineMedia { OfflineMedia(library: library, tokens: tokens) }

        init() throws {
            library = OfflineLibrary(root: root, account: account)
            try tokens.save("tok", for: account)
        }

        /// A done movie or episode: its page (one file, `fileId`) and its copy.
        func add(_ key: DownloadKey, fileId: Int64, seriesId: Int64? = nil, group: EpisodeGroup? = nil) async throws {
            let item = ItemDetail(card: Card(id: key.id, kind: key.kind == .episode ? "episode" : "movie", title: "Item \(key.id)", seriesId: seriesId),
                                  files: [MediaFile(id: fileId, name: "f\(fileId).mkv", size: 1, durationMs: 1_300_000)])
            var entry = OfflineFixtures.entry(key, assets: [OfflineFixtures.asset("detail", path: "/api/items/\(key.id)"),
                                                            OfflineFixtures.asset("video-1", path: "/api/device-copies/a/file")])
            entry.group = group
            await library.upsert(entry)
            try await OfflineFixtures.finish(library, key, 0, try APIClient.encoder.encode(item), type: "application/json", root: root)
            try await OfflineFixtures.finish(library, key, 1, Data("mp4".utf8), type: "video/mp4", root: root)
        }
    }

    /// Two seasons: S1E1 (11), S1E2 (12), S2E1 (21), S2E2 (22); specials last.
    static let seriesJSON: String = {
        func ep(_ id: Int, _ s: Int, _ e: Int) -> String {
            #"{"id":\#(id),"kind":"episode","title":"E\#(id)","seasonNo":\#(s),"episodeNo":\#(e)}"#
        }
        return #"{"id":100,"kind":"series","title":"Show","seasons":["#
            + #"{"id":2,"number":2,"title":"","episodes":[\#(ep(22, 2, 2)),\#(ep(21, 2, 1))]},"#
            + #"{"id":1,"number":1,"title":"","episodes":[\#(ep(11, 1, 1)),\#(ep(12, 1, 2))]}],"#
            // the profile is up to S2E2: «next» as the server gives it lies ahead of S1 and must never be the next saved episode
            + #""next":\#(ep(22, 2, 2)),"files":[]}"#
    }()

    static func segmentsJSON(_ fileId: Int64, _ segments: String) -> String {
        #"{"fileId":\#(fileId),"segments":[\#(segments)]}"#
    }

    @Test func segmentsAreKeptAndReadWithTheCopy() async throws {
        let s = try Setup()
        let key = DownloadKey(kind: .movie, id: 7)
        try await s.add(key, fileId: 9)
        #expect(await s.media.localVideo(itemId: 7)?.segments(part: 0) == [])
        let h = StubClient { req in
            req.path == "/api/files/9/segments"
                ? .respond(.json(Self.segmentsJSON(9, #"{"kind":"intro","startSec":60,"endSec":100}"#)))
                : .respond(.json(#"{"error":"Не найдено"}"#, status: 404))
        }
        try await SavedPlaybackRefresh(library: s.library).refresh(h.client)
        let video = try #require(await s.media.localVideo(itemId: 7))
        #expect(video.fileIds == [9])
        #expect(video.segments(part: 0) == [PlaySegment(.intro, startSec: 60, endSec: 100)])
        // kept in the manifest: a new library (the next launch) reads them too
        let again = OfflineMedia(library: OfflineLibrary(root: s.root, account: s.account), tokens: s.tokens)
        #expect(await again.localVideo(itemId: 7)?.segments(part: 0).count == 1)
    }

    /// A server without the endpoint: nothing is stored, nothing fails.
    @Test func olderServer404IsQuiet() async throws {
        let s = try Setup()
        try await s.add(DownloadKey(kind: .movie, id: 7), fileId: 9)
        let h = StubClient { _ in .respond(.json(#"{"error":"Не найдено"}"#, status: 404)) }
        try await SavedPlaybackRefresh(library: s.library).refresh(h.client)
        #expect(await s.media.localVideo(itemId: 7)?.segments(part: 0) == [])
        #expect(await s.library.entry(DownloadKey(kind: .movie, id: 7))?.state == .done)
    }

    /// The server finds the segments after the download: a later refresh
    /// brings them; a 404 then keeps what was found.
    @Test func segmentsArrivingLaterAreRefreshed() async throws {
        let s = try Setup()
        try await s.add(DownloadKey(kind: .movie, id: 7), fileId: 9)
        let empty = StubClient { _ in .respond(.json(Self.segmentsJSON(9, ""))) }
        // read long enough ago for the player to ask again
        try await SavedPlaybackRefresh(library: s.library).refresh(empty.client, now: Date().addingTimeInterval(-SavedPlaybackRefresh.playInterval - 60))
        #expect(await s.media.localVideo(itemId: 7)?.segments(part: 0) == [])
        let found = StubClient { _ in .respond(.json(Self.segmentsJSON(9, #"{"kind":"credits","startSec":1250,"endSec":1300}"#))) }
        let refreshed = try #require(await s.media.refreshSaved(itemId: 7, api: found.client))
        #expect(refreshed.segments(part: 0).first?.known == .credits)
        let gone = StubClient { _ in .respond(.json(#"{"error":"Не найдено"}"#, status: 404)) }
        try await SavedPlaybackRefresh(library: s.library).refresh(gone.client)
        #expect(await s.media.localVideo(itemId: 7)?.segments(part: 0).first?.known == .credits)
    }

    /// Played again soon after, or reconciled again: what was read in full is not asked for again (no request per
    /// play); after the interval it is. A refresh that could not read everything is asked again at once.
    @Test func aRecentReadIsNotAskedAgain() async throws {
        let s = try Setup()
        try await s.add(DownloadKey(kind: .movie, id: 7), fileId: 9)
        let h = StubClient { _ in .respond(.json(Self.segmentsJSON(9, ""))) }
        let t0 = Date()
        try await SavedPlaybackRefresh(library: s.library).refresh(h.client, now: t0)
        #expect(h.stub.requests.count == 1)
        #expect(await s.library.entry(DownloadKey(kind: .movie, id: 7))?.playback?.fetchedAt != nil)
        _ = await s.media.refreshSaved(itemId: 7, api: h.client)
        try await SavedPlaybackRefresh(library: s.library).refresh(h.client, olderThan: SavedPlaybackRefresh.reconcileInterval,
                                                                   now: t0.addingTimeInterval(3600))
        #expect(h.stub.requests.count == 1)
        try await SavedPlaybackRefresh(library: s.library).refresh(h.client, olderThan: SavedPlaybackRefresh.reconcileInterval,
                                                                   now: t0.addingTimeInterval(SavedPlaybackRefresh.reconcileInterval + 1))
        #expect(h.stub.requests.count == 2)

        // a 5xx on the way: not read in full, so the next play asks again
        let u = try Setup()
        try await u.add(DownloadKey(kind: .movie, id: 7), fileId: 9)
        let busy = StubClient { _ in .respond(.json(#"{"error":"busy"}"#, status: 503)) }
        try await SavedPlaybackRefresh(library: u.library).refresh(busy.client)
        #expect(await u.library.entry(DownloadKey(kind: .movie, id: 7))?.playback?.fetchedAt == nil)
        let asked = busy.stub.requests.count
        _ = await u.media.refreshSaved(itemId: 7, api: busy.client)
        #expect(busy.stub.requests.count > asked)
    }

    /// Entries saved by an older build (no voice-over or playback fields) still read; the new fields round-trip.
    @Test func manifestOfAnOlderBuildStillReads() async throws {
        let old = #"""
        {"key":"episode:11","title":"E11","subtitle":"S1","savedAt":1765000000000,"bytes":10,"state":"done",
         "assets":[],"quality":"auto","group":{"seriesId":100,"seriesTitle":"Show","season":1,"episode":1}}
        """#
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        let entry = try decoder.decode(OfflineEntry.self, from: Data(old.utf8))
        #expect(entry.state == .done && entry.group?.seriesId == 100)
        #expect(entry.audioPicks == nil && entry.fileAudio == nil && entry.audioTracks == nil && entry.playback == nil)
        var full = entry
        full.audioPicks = [AudioPick(lang: "rus", title: "Дубляж")]
        full.fileAudio = [FileAudio(fileId: 110, audio: [CopyAudioRef(index: 2), CopyAudioRef(src: "c0")])]
        full.audioTracks = [SavedAudioTrack(lang: "rus", title: "Дубляж", channels: 6)]
        full.playback = SavedPlayback(segments: [110: [PlaySegment(.intro, startSec: 1, endSec: 2)]],
                                      next: Episode(card: Card(id: 12, kind: "episode", title: "E12"), seasonNo: 1, episodeNo: 2),
                                      nextKnown: true, fetchedAt: Date(timeIntervalSince1970: 1_765_000_000))
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        #expect(try decoder.decode(OfflineEntry.self, from: encoder.encode(full)) == full)
    }

    @Test func offlineRefreshThrows() async throws {
        let s = try Setup()
        try await s.add(DownloadKey(kind: .movie, id: 7), fileId: 9)
        let h = StubClient { _ in .fail(URLError(.notConnectedToInternet)) }
        await #expect(throws: APIError.self) { try await SavedPlaybackRefresh(library: s.library).refresh(h.client) }
    }

    private func seriesWorld(saved ids: [Int64]) async throws -> Setup {
        let s = try Setup()
        let place: [Int64: (Int, Int)] = [11: (1, 1), 12: (1, 2), 21: (2, 1), 22: (2, 2)]
        for id in ids {
            let (season, ep) = place[id]!
            try await s.add(DownloadKey(kind: .episode, id: id), fileId: id * 10, seriesId: 100,
                            group: EpisodeGroup(seriesId: 100, seriesTitle: "Show", season: season, episode: ep))
        }
        let h = StubClient { req in
            switch req.path {
            case "/api/items/100": .respond(.json(Self.seriesJSON))
            default: .respond(.json(Self.segmentsJSON(0, "")))
            }
        }
        try await SavedPlaybackRefresh(library: s.library).refresh(h.client)
        // the series is asked for once for all its episodes
        #expect(h.stub.requests.filter { $0.path == "/api/items/100" }.count == 1)
        return s
    }

    @Test func nextSavedEpisodeAcrossTheSeasonBoundary() async throws {
        let s = try await seriesWorld(saved: [11, 12, 21])
        // the series' own «next» is S2E2 (the resume point), saved or not: S1E1 goes on to S1E2
        #expect(await s.media.savedNextEpisode(after: 11)?.id == 12)
        #expect(await s.media.savedNextEpisode(after: 12)?.id == 21)
        let next = try #require(await s.media.savedNextEpisode(after: 12))
        #expect(next.seasonNo == 2 && next.episodeNo == 1)
    }

    /// The resume point (S2E2) is saved here, and still not what S1E1 goes on to.
    @Test func resumePointIsNotTheNextSavedEpisode() async throws {
        let s = try await seriesWorld(saved: [11, 22])
        #expect(await s.media.savedNextEpisode(after: 11) == nil)
    }

    /// Only the very next episode: one not saved shows nothing (no jump over it).
    @Test func gapShowsNoNextEpisode() async throws {
        let s = try await seriesWorld(saved: [11, 21])
        #expect(await s.media.savedNextEpisode(after: 11) == nil)
    }

    @Test func lastEpisodeHasNoNext() async throws {
        let s = try await seriesWorld(saved: [21, 22])
        #expect(await s.media.savedNextEpisode(after: 21)?.id == 22)
        #expect(await s.media.savedNextEpisode(after: 22) == nil)
    }

    /// Never refreshed (saved before, offline since): the next number in the same season.
    @Test func withoutTheSeriesTheSameSeasonsNextNumber() async throws {
        let s = try Setup()
        for (id, ep) in [(Int64(11), 1), (12, 2)] {
            try await s.add(DownloadKey(kind: .episode, id: id), fileId: id * 10, seriesId: 100,
                            group: EpisodeGroup(seriesId: 100, seriesTitle: "Show", season: 1, episode: ep))
        }
        let next = try #require(await s.media.savedNextEpisode(after: 11))
        #expect(next.id == 12 && next.seasonNo == 1 && next.episodeNo == 2)
        #expect(await s.media.savedNextEpisode(after: 12) == nil)
        #expect(await s.media.savedItem(id: 12)?.id == 12)
    }
}
