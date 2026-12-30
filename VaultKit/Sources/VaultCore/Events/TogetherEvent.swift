import Foundation

// The `together.*` events of `GET /api/events` («Смотреть вместе»). Each goes only to the profiles in its
// `userIds`. The session itself is `GET /api/me/together/{id}`.

/// `together.invited`'s data: the session, who asks, the title and the profiles that are asked.
public struct TogetherInvited: Decodable, Sendable, Hashable {
    public var sessionId: Int64
    public var from: TogetherProfile
    public var item: TogetherItem
    public var userIds: [Int64]

    public init(sessionId: Int64, from: TogetherProfile = TogetherProfile(), item: TogetherItem = TogetherItem(),
                userIds: [Int64] = []) {
        self.sessionId = sessionId
        self.from = from
        self.item = item
        self.userIds = userIds
    }

    private enum CodingKeys: String, CodingKey { case sessionId, from, item, userIds }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sessionId = try c.decode(Int64.self, forKey: .sessionId)
        from = try c.decodeIfPresent(TogetherProfile.self, forKey: .from) ?? TogetherProfile()
        item = try c.decodeIfPresent(TogetherItem.self, forKey: .item) ?? TogetherItem()
        userIds = try c.decodeIfPresent([Int64].self, forKey: .userIds) ?? []
    }
}

/// The data of `together.changed` and `together.ended`: the session and the profiles the event is for.
public struct TogetherSessionEvent: Decodable, Sendable, Hashable {
    public var sessionId: Int64
    public var userIds: [Int64]

    public init(sessionId: Int64, userIds: [Int64] = []) {
        self.sessionId = sessionId
        self.userIds = userIds
    }

    private enum CodingKeys: String, CodingKey { case sessionId, userIds }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sessionId = try c.decode(Int64.self, forKey: .sessionId)
        userIds = try c.decodeIfPresent([Int64].self, forKey: .userIds) ?? []
    }
}

/// A `together.*` event, read.
public enum TogetherEvent: Sendable, Hashable {
    /// This profile is asked to watch together.
    case invited(TogetherInvited)
    /// The members or their statuses of a session this profile is in changed.
    case changed(TogetherSessionEvent)
    /// A session this profile was asked to or in is over.
    case ended(TogetherSessionEvent)

    public var sessionId: Int64 {
        switch self {
        case .invited(let e): e.sessionId
        case .changed(let e), .ended(let e): e.sessionId
        }
    }
}

extension ServerEvent {
    public static let togetherInvited = "together.invited"
    public static let togetherChanged = "together.changed"
    public static let togetherEnded = "together.ended"

    /// This event as a `together.*` event; nil for any other event, and for a `together.*` one whose data is not
    /// the expected JSON (no `sessionId`).
    public var together: TogetherEvent? {
        let decoder = APIClient.decoder
        switch type {
        case Self.togetherInvited: return (try? decoder.decode(TogetherInvited.self, from: data)).map(TogetherEvent.invited)
        case Self.togetherChanged: return (try? decoder.decode(TogetherSessionEvent.self, from: data)).map(TogetherEvent.changed)
        case Self.togetherEnded: return (try? decoder.decode(TogetherSessionEvent.self, from: data)).map(TogetherEvent.ended)
        default: return nil
        }
    }
}
