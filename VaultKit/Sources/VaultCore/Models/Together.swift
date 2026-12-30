import Foundation

// «Смотреть вместе» (`together`): a few profiles of one server watch one title in step, with voice and
// reactions. The models of `/api/me/together/*` and of the room's data channel; the field names are the
// server's (internal/api/together.go): a profile and a title are always objects, `photo` is left out when
// there is none. The same shapes (and the rules in `Together/`) are on the web and on Android.

/// A member's `TogetherMember.status`. A status this app does not know is kept as the server wrote it.
public enum TogetherStatus {
    public static let invited = "invited"
    public static let joined = "joined"
    public static let left = "left"
    public static let declined = "declined"
}

/// Where the session stands in the title, as the server and every client keep it: the title's absolute
/// `position` in seconds at the server time `atMs` (milliseconds), and whether it is `playing` at `rate` since
/// then. `by` is the profile that made the change, `seq` orders changes (the server takes a state whose `seq`
/// is greater than the one it has). A field the sender left out reads as its zero value.
public struct TogetherState: Codable, Sendable, Hashable {
    public var itemId: Int64
    public var position: Double
    public var rate: Double
    public var playing: Bool
    public var atMs: Int64
    public var by: Int64
    public var seq: Int64

    public init(itemId: Int64 = 0, position: Double = 0, rate: Double = 1, playing: Bool = false, atMs: Int64 = 0,
                by: Int64 = 0, seq: Int64 = 0) {
        self.itemId = itemId
        self.position = position
        self.rate = rate
        self.playing = playing
        self.atMs = atMs
        self.by = by
        self.seq = seq
    }

    private enum CodingKeys: String, CodingKey { case itemId, position, rate, playing, atMs, by, seq }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        itemId = try c.decodeIfPresent(Int64.self, forKey: .itemId) ?? 0
        position = try c.decodeIfPresent(Double.self, forKey: .position) ?? 0
        rate = try c.decodeIfPresent(Double.self, forKey: .rate) ?? 1
        playing = try c.decodeIfPresent(Bool.self, forKey: .playing) ?? false
        atMs = try c.decodeIfPresent(Int64.self, forKey: .atMs) ?? 0
        by = try c.decodeIfPresent(Int64.self, forKey: .by) ?? 0
        seq = try c.decodeIfPresent(Int64.self, forKey: .seq) ?? 0
    }
}

/// `PUT /api/me/together/{id}/state`'s answer: the state is now the server's, or it was stale (409) and this
/// is the server's own, to adopt instead.
public enum TogetherStateResult: Sendable, Hashable {
    case accepted(TogetherState)
    case stale(TogetherState)

    public var state: TogetherState {
        switch self {
        case .accepted(let s), .stale(let s): s
        }
    }
}

/// A profile as the server shows it: `avatar` is a `grad-N` preset, `photo` a server path or nil.
public struct TogetherProfile: Codable, Sendable, Hashable {
    public var id: Int64
    public var name: String
    public var avatar: String
    public var photo: String?

    public init(id: Int64 = 0, name: String = "", avatar: String = "", photo: String? = nil) {
        self.id = id
        self.name = name
        self.avatar = avatar
        self.photo = photo
    }

    private enum CodingKeys: String, CodingKey { case id, name, avatar, photo }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(Int64.self, forKey: .id) ?? 0
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        avatar = try c.decodeIfPresent(String.self, forKey: .avatar) ?? ""
        photo = try c.decodeIfPresent(String.self, forKey: .photo).flatMap { $0.isEmpty ? nil : $0 }
    }
}

/// The title a session plays; `poster` is the server's image address ("" for none). A title the profile may
/// not see comes with an empty `title` and `poster`.
public struct TogetherItem: Codable, Sendable, Hashable {
    public var id: Int64
    public var title: String
    public var poster: String

    public init(id: Int64 = 0, title: String = "", poster: String = "") {
        self.id = id
        self.title = title
        self.poster = poster
    }

    private enum CodingKeys: String, CodingKey { case id, title, poster }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(Int64.self, forKey: .id) ?? 0
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        poster = try c.decodeIfPresent(String.self, forKey: .poster) ?? ""
    }
}

/// A session's member (`members` of a session view).
public struct TogetherMember: Decodable, Sendable, Hashable, Identifiable {
    public var id: Int64
    public var name: String
    public var avatar: String
    public var photo: String?
    /// One of `TogetherStatus`.
    public var status: String

    public init(id: Int64, name: String = "", avatar: String = "", photo: String? = nil, status: String = "") {
        self.id = id
        self.name = name
        self.avatar = avatar
        self.photo = photo
        self.status = status
    }

    private enum CodingKeys: String, CodingKey { case id, name, avatar, photo, status }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int64.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        avatar = try c.decodeIfPresent(String.self, forKey: .avatar) ?? ""
        photo = try c.decodeIfPresent(String.self, forKey: .photo).flatMap { $0.isEmpty ? nil : $0 }
        status = try c.decodeIfPresent(String.self, forKey: .status) ?? ""
    }
}

/// `GET /api/me/together/{id}` (and the elements of `GET /api/me/together`, and `session` of a join):
/// `serverMs` is the server's clock when it answered, `state` the position to come in at, `from` who asked
/// this profile while its invitation stands (absent once it has joined, and for the host). A member the app
/// cannot read is left out.
public struct TogetherSessionView: Decodable, Sendable, Hashable, Identifiable {
    public var id: Int64
    public var item: TogetherItem
    public var host: TogetherProfile
    public var from: TogetherProfile?
    public var members: [TogetherMember]
    public var state: TogetherState
    public var serverMs: Int64

    public init(id: Int64, item: TogetherItem = TogetherItem(), host: TogetherProfile = TogetherProfile(),
                from: TogetherProfile? = nil, members: [TogetherMember] = [], state: TogetherState = TogetherState(),
                serverMs: Int64 = 0) {
        self.id = id
        self.item = item
        self.host = host
        self.from = from
        self.members = members
        self.state = state
        self.serverMs = serverMs
    }

    private enum CodingKeys: String, CodingKey { case id, item, host, from, members, state, serverMs }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int64.self, forKey: .id)
        item = try c.decodeIfPresent(TogetherItem.self, forKey: .item) ?? TogetherItem()
        host = try c.decodeIfPresent(TogetherProfile.self, forKey: .host) ?? TogetherProfile()
        from = try c.decodeIfPresent(TogetherProfile.self, forKey: .from)
        members = try c.decodeIfPresent(Lossy<TogetherMember>.self, forKey: .members)?.values ?? []
        state = try c.decodeIfPresent(TogetherState.self, forKey: .state) ?? TogetherState()
        serverMs = try c.decodeIfPresent(Int64.self, forKey: .serverMs) ?? 0
    }
}

/// The voice room a join gives: `url` is the address under the server (`<origin>/api/together/rtc`), `token`
/// a six-hour pass.
public struct TogetherRtc: Decodable, Sendable, Hashable {
    public var url: String
    public var token: String

    public init(url: String, token: String) {
        self.url = url
        self.token = token
    }
}

/// `POST /api/me/together/{id}/join`'s answer.
public struct TogetherJoin: Decodable, Sendable, Hashable {
    public var session: TogetherSessionView
    public var rtc: TogetherRtc

    public init(session: TogetherSessionView, rtc: TogetherRtc) {
        self.session = session
        self.rtc = rtc
    }
}

/// What an admin needs to set the voice service up: the compose `block` and the `reason` it is not there yet.
public struct TogetherAdmin: Decodable, Sendable, Hashable {
    public var block: String
    public var reason: String

    private enum CodingKeys: String, CodingKey { case block, reason }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        block = try c.decodeIfPresent(String.self, forKey: .block) ?? ""
        reason = try c.decodeIfPresent(String.self, forKey: .reason) ?? ""
    }
}

/// `GET /api/me/together/config`'s answer: `available` when the voice service answers (without it the feature
/// is hidden). `admin` comes to admins only, with what they put into the server's compose file.
public struct TogetherConfig: Decodable, Sendable, Hashable {
    public var available: Bool
    public var admin: TogetherAdmin?

    public init(available: Bool = false, admin: TogetherAdmin? = nil) {
        self.available = available
        self.admin = admin
    }

    private enum CodingKeys: String, CodingKey { case available, admin }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        available = try c.decodeIfPresent(Bool.self, forKey: .available) ?? false
        admin = try c.decodeIfPresent(TogetherAdmin.self, forKey: .admin)
    }
}

/// A profile that may be asked (`GET /api/me/together/people?item=` lists them): `ok` is false when it may not
/// watch the title, and `reason` says why in the server's words.
public struct TogetherPerson: Decodable, Sendable, Hashable, Identifiable {
    public var id: Int64
    public var name: String
    public var avatar: String
    public var photo: String?
    public var isKid: Bool
    public var ok: Bool
    public var reason: String?

    public init(id: Int64, name: String = "", avatar: String = "", photo: String? = nil, isKid: Bool = false,
                ok: Bool = true, reason: String? = nil) {
        self.id = id
        self.name = name
        self.avatar = avatar
        self.photo = photo
        self.isKid = isKid
        self.ok = ok
        self.reason = reason
    }

    private enum CodingKeys: String, CodingKey { case id, name, avatar, photo, isKid, ok, reason }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int64.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        avatar = try c.decodeIfPresent(String.self, forKey: .avatar) ?? ""
        photo = try c.decodeIfPresent(String.self, forKey: .photo).flatMap { $0.isEmpty ? nil : $0 }
        isKid = try c.decodeIfPresent(Bool.self, forKey: .isKid) ?? false
        ok = try c.decodeIfPresent(Bool.self, forKey: .ok) ?? true
        reason = try c.decodeIfPresent(String.self, forKey: .reason)
    }
}

/// `POST /api/me/together`'s body.
public struct TogetherCreateBody: Encodable, Sendable, Hashable {
    public var itemId: Int64
    public var invite: [Int64]

    public init(itemId: Int64, invite: [Int64]) {
        self.itemId = itemId
        self.invite = invite
    }
}

/// `POST /api/me/together/{id}/invite`'s body.
public struct TogetherInviteBody: Encodable, Sendable, Hashable {
    public var users: [Int64]

    public init(users: [Int64]) {
        self.users = users
    }
}

/// `GET /api/me/together/clock`'s answer.
public struct TogetherClock: Decodable, Sendable, Hashable {
    public var serverMs: Int64
}

/// One round trip to the server's clock: this device's clock before (`sentMs`) and after (`recvMs`), the
/// server's between; all milliseconds. `TogetherSync.estimateOffset` takes the median of several.
public struct ClockSample: Sendable, Hashable {
    public var sentMs: Int64
    public var serverMs: Int64
    public var recvMs: Int64

    public init(sentMs: Int64, serverMs: Int64, recvMs: Int64) {
        self.sentMs = sentMs
        self.serverMs = serverMs
        self.recvMs = recvMs
    }
}
