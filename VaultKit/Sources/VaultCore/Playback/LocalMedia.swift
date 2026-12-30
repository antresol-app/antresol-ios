import Foundation

/// A video saved on this device: its parts in playback order.
public struct LocalVideo: Sendable, Hashable {
    public var parts: [URL]
    public var partDurationsMs: [Int64]
    /// Each part's library file id (empty: not known).
    public var fileIds: [Int64]
    /// Each part's skip segments as last fetched (empty: none known).
    public var segments: [[PlaySegment]]

    public init(parts: [URL], partDurationsMs: [Int64], fileIds: [Int64] = [], segments: [[PlaySegment]] = []) {
        self.parts = parts
        self.partDurationsMs = partDurationsMs
        self.fileIds = fileIds
        self.segments = segments
    }

    /// The part's segments (none known: empty).
    public func segments(part p: Int) -> [PlaySegment] {
        segments.indices.contains(p) ? segments[p] : []
    }
}

/// What the players ask before going to the server: a saved copy plays
/// offline and wins over streaming. The downloads library implements it; every method defaults to "not saved".
public protocol LocalMedia: Sendable {
    func localVideo(itemId: Int64) async -> LocalVideo?
    func localAudio(trackId: Int64) async -> URL?
    /// The saved files of a whole queue, by track id, in one lookup.
    func localAudio(trackIds: [Int64]) async -> [Int64: URL]
    func localAudiobookPart(fileId: Int64) async -> URL?
    /// `key` is the DownloadKey text `"<kind>:<id>"` (`"album:12"`, `"movie:5"`, `"audiobook:7"`).
    func localCover(key: String) async -> URL?
    /// The saved page of a movie or an episode (the next episode played offline).
    func savedItem(id: Int64) async -> ItemDetail?
    /// The saved episode that comes right after `itemId` in its series, when
    /// it is saved here too (an episode not saved, or the last one: nil).
    func savedNextEpisode(after itemId: Int64) async -> Episode?
    /// Fetches again the saved video's skip segments and next episode
    /// (`SavedPlaybackRefresh`; not when read in full in the last
    /// `playInterval`) and returns the saved copy as it is then.
    func refreshSaved(itemId: Int64, api: APIClient) async -> LocalVideo?
}

extension LocalMedia {
    public func localVideo(itemId: Int64) async -> LocalVideo? { nil }
    public func localAudio(trackId: Int64) async -> URL? { nil }
    public func localAudio(trackIds: [Int64]) async -> [Int64: URL] {
        var found: [Int64: URL] = [:]
        for id in trackIds where found[id] == nil {
            found[id] = await localAudio(trackId: id)
        }
        return found
    }
    public func localAudiobookPart(fileId: Int64) async -> URL? { nil }
    public func localCover(key: String) async -> URL? { nil }
    public func savedItem(id: Int64) async -> ItemDetail? { nil }
    public func savedNextEpisode(after itemId: Int64) async -> Episode? { nil }
    public func refreshSaved(itemId: Int64, api: APIClient) async -> LocalVideo? { nil }
}

/// Nothing is saved (previews, tests).
public struct NoLocalMedia: LocalMedia {
    public init() {}
}
