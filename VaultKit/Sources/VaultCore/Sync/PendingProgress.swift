import Foundation

/// Time a player measured as played in one sitting of an item: `ms` of
/// play between `from` and `to` (device time), named by `id` for the
/// server. It only grows while the sitting goes on; the server credits each
/// `id` once, only what is new in it, so a report sent again or a later one
/// of the same sitting counts nothing twice.
public struct PlayedSpan: Codable, Sendable, Hashable {
    public var id: String
    public var from: Date
    public var to: Date
    public var ms: Int64

    public init(id: String = UUID().uuidString, from: Date, to: Date, ms: Int64) {
        self.id = id
        self.from = from
        self.to = to
        self.ms = ms
    }
}

/// A progress write waiting in the local queue. `at` is the device time of
/// the moment it describes; `ProgressSync` turns it into server time when it
/// sends it.
public struct PendingProgress: Codable, Sendable, Hashable {
    public var itemId: Int64
    public var userId: Int64
    public var at: Date
    /// Video and audiobooks: the whole timeline.
    public var positionMs: Int64?
    public var durationMs: Int64?
    /// Books and comics.
    public var locator: String?
    public var fraction: Double?
    /// A player's write: the time played that the server has not been told
    /// of yet, per sitting (`ProgressSync.report`). nil: not measured (a
    /// reader, a queue file of an older build): the server infers it from
    /// the positions, as it always did.
    public var played: [PlayedSpan]?
    /// A «просмотрено»/«не просмотрено» mark made after it dropped its
    /// position: only `played` is still to be sent (`ProgressSync.discard`).
    /// It no longer decides where the item opens, and it goes to the server
    /// a day older than it was made, so its position is always older than
    /// the mark and ignored there (on any server), while its played time
    /// counts. nil in files of older builds: false.
    public var playedOnly: Bool?

    public init(itemId: Int64, userId: Int64, at: Date, positionMs: Int64? = nil, durationMs: Int64? = nil,
                locator: String? = nil, fraction: Double? = nil, played: [PlayedSpan]? = nil) {
        self.itemId = itemId
        self.userId = userId
        self.at = at
        self.positionMs = positionMs
        self.durationMs = durationMs
        self.locator = locator
        self.fraction = fraction
        self.played = played
    }

    /// A player's event for an item of a profile.
    public init(event: ProgressEvent, itemId: Int64, userId: Int64, played: [PlayedSpan]? = nil) {
        self.init(itemId: itemId, userId: userId, at: event.at, positionMs: event.positionMs, durationMs: event.durationMs,
                  played: played)
    }

    /// The request body, with `updatedAt` in server time; the played spans
    /// move to server time by the same offset.
    func body(updatedAt: Date) -> ProgressBody {
        if let locator {
            return .locator(locator, fraction: fraction ?? 0, updatedAt: updatedAt)
        }
        let offset = updatedAt.timeIntervalSince(at)
        let spans = played?.map {
            PlayedSpan(id: $0.id, from: $0.from.addingTimeInterval(offset), to: $0.to.addingTimeInterval(offset), ms: $0.ms)
        }
        let stamped = playedOnly == true ? updatedAt.addingTimeInterval(-Self.playedOnlyAge) : updatedAt
        return .position(positionMs: positionMs ?? 0, durationMs: durationMs ?? 0, updatedAt: stamped, played: spans)
    }

    /// How much older than it was made a played-only write is sent.
    static let playedOnlyAge: TimeInterval = 86400

    /// Still where the item opens (not a played-only write).
    public var holdsPosition: Bool { playedOnly != true }
}
