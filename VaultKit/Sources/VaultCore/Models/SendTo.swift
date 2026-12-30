import Foundation

// «Продолжить на TV» (`sendto`): a profile sends the place it is watching to a TV of the house; the TV
// shows an offer and takes the place over as its own profile's (`/api/sendto/*` of the server). This is the
// sending side: the TVs a profile may send to, and the send.

/// A TV the signed-in profile may send to (`GET /api/sendto/targets` → `targets`). [deviceKey] names it in
/// a `SendBody`.
public struct SendTarget: Decodable, Sendable, Hashable, Identifiable {
    /// The profile the TV is on now (a kid is offered only the TVs on its own or its Family's profile).
    public struct Profile: Decodable, Sendable, Hashable {
        public var id: Int64
        public var name: String
        /// The avatar preset (`grad-N`), as `User.avatar`.
        public var avatar: String
        /// The photo's server path (as `User.photo`), or nil for the letter.
        public var photo: String?

        public init(id: Int64, name: String, avatar: String = "grad-1", photo: String? = nil) {
            self.id = id
            self.name = name
            self.avatar = avatar
            self.photo = photo
        }
    }

    public var deviceKey: String
    /// The name the TV is shown by (its own, else its model).
    public var name: String
    public var model: String
    /// `tvos` or `androidtv`.
    public var platform: String
    public var profile: Profile
    /// When the TV was last on.
    public var lastSeen: Date
    /// When this profile last sent to it; nil when it never did.
    public var lastUsed: Date?

    public var id: String { deviceKey }

    public init(deviceKey: String, name: String, model: String = "", platform: String = "tvos", profile: Profile,
                lastSeen: Date, lastUsed: Date? = nil) {
        self.deviceKey = deviceKey
        self.name = name
        self.model = model
        self.platform = platform
        self.profile = profile
        self.lastSeen = lastSeen
        self.lastUsed = lastUsed
    }

    private enum CodingKeys: String, CodingKey { case deviceKey, name, model, platform, profile, lastSeen, lastUsed }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        deviceKey = try c.decode(String.self, forKey: .deviceKey)
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        model = (try? c.decodeIfPresent(String.self, forKey: .model)) ?? ""
        platform = (try? c.decodeIfPresent(String.self, forKey: .platform)) ?? ""
        profile = try c.decode(Profile.self, forKey: .profile)
        lastSeen = try c.decode(Date.self, forKey: .lastSeen)
        lastUsed = try? c.decodeIfPresent(Date.self, forKey: .lastUsed)
    }
}

/// An addon's title a send carries: its way and the play-ref of `x/app/run` (the only form of it).
public struct SendOnline: Encodable, Sendable, Hashable {
    public var addon: String
    public var way: String
    /// `movie` or `series`.
    public var kind: String
    public var tmdbId: Int64
    /// 0 (or nil) for a movie; the app sends 0, as the Android app does.
    public var season: Int?
    public var episode: Int?
    public var ref: String
    /// What the sender shows of it; the TV's offer names it so.
    public var title: String?
    /// The title's poster as the server's `/api/images/` address; anything else the server drops.
    public var poster: String?

    public init(addon: String, way: String, kind: String, tmdbId: Int64, season: Int? = nil, episode: Int? = nil,
                ref: String, title: String? = nil, poster: String? = nil) {
        self.addon = addon
        self.way = way
        self.kind = kind
        self.tmdbId = tmdbId
        self.season = season
        self.episode = episode
        self.ref = ref
        self.title = title
        self.poster = poster
    }
}

/// `POST /api/sendto`'s body: the place being watched, for the TV named by `deviceKey`. Exactly one of
/// `item` (a library title) and `online` (an addon's title): each is made by its own initializer, so a
/// body that carries both or neither cannot be built.
public struct SendBody: Encodable, Sendable, Hashable {
    /// A library title: a movie or an episode.
    public struct Item: Encodable, Sendable, Hashable {
        public var id: Int64
    }

    public let deviceKey: String
    public let item: Item?
    public let online: SendOnline?
    /// Where it stands, in milliseconds.
    public let positionMs: Int64

    public init(deviceKey: String, itemId: Int64, positionMs: Int64) {
        self.deviceKey = deviceKey
        item = Item(id: itemId)
        online = nil
        self.positionMs = max(positionMs, 0)
    }

    public init(deviceKey: String, online: SendOnline, positionMs: Int64) {
        self.deviceKey = deviceKey
        item = nil
        self.online = online
        self.positionMs = max(positionMs, 0)
    }
}

/// `POST /api/sendto`'s answer.
public struct SendResult: Decodable, Sendable, Hashable {
    /// The TV's offer.
    public var id: Int64
    /// The TV's name, for «Отправлено на {device}».
    public var deviceName: String
    /// When the TV drops the offer if nobody took it.
    public var expiresAt: Date

    public init(id: Int64, deviceName: String, expiresAt: Date) {
        self.id = id
        self.deviceName = deviceName
        self.expiresAt = expiresAt
    }
}
