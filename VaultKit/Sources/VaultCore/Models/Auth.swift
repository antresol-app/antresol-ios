import Foundation

/// `GET /api/health`.
public struct Health: Codable, Sendable, Equatable {
    public var ok: Bool
    public var version: String
    public var serverId: String
}

/// `GET /api/setup`.
public struct SetupInfo: Codable, Sendable, Equatable {
    public var needsSetup: Bool
    public var remote: Bool
}

/// One profile of `GET /api/profiles` («Кто смотрит?»).
public struct ProfileSummary: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: Int64
    public var name: String
    public var avatar: String
    /// The profile's photo, `/api/profiles/{id}/photo?v=…` (no token needed; the
    /// version changes with each upload, so a new photo is a new address), or
    /// nil for the letter.
    public var photo: String?
    public var hasPassword: Bool

    public init(id: Int64, name: String, avatar: String, photo: String? = nil, hasPassword: Bool) {
        self.id = id
        self.name = name
        self.avatar = avatar
        self.photo = photo
        self.hasPassword = hasPassword
    }
}

/// A profile as the server describes it (`auth.User`).
public struct User: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: Int64
    public var name: String
    public var avatar: String
    /// As `ProfileSummary.photo`.
    public var photo: String?
    public var hasPassword: Bool
    public var isAdmin: Bool
    public var isKid: Bool
    public var maxRating: String?
    /// The household's shared profile («Семья»); nil from a server that does not say.
    public var isFamily: Bool?
    /// The Family profiles this profile is a member of (core `families`, left out when none); nil from a server
    /// that does not say.
    public var families: [Int64]?

    public init(id: Int64, name: String, avatar: String, photo: String? = nil, hasPassword: Bool, isAdmin: Bool, isKid: Bool,
                maxRating: String?, isFamily: Bool? = nil, families: [Int64]? = nil) {
        self.id = id
        self.name = name
        self.avatar = avatar
        self.photo = photo
        self.hasPassword = hasPassword
        self.isAdmin = isAdmin
        self.isKid = isKid
        self.maxRating = maxRating
        self.isFamily = isFamily
        self.families = families
    }

    /// A member of at least one Family, and not a Family profile itself: the Family's watching can move its place,
    /// so it may have an own mark to go back to. A profile outside every Family, or a server that does not say, has none.
    public var isFamilyMember: Bool { isFamily != true && !(families ?? []).isEmpty }
}

/// `GET /api/me`: the signed-in profile and whether this client is outside
/// the home network (the server's other fields are the web's).
@dynamicMemberLookup
public struct Me: Codable, Sendable, Equatable, Hashable {
    public var user: User
    public var remote: Bool
    /// A kid profile may ask a parent for titles the library lacks (the
    /// server has requests open): «Попросить».
    public var canRequest: Bool

    public init(user: User, remote: Bool, canRequest: Bool = false) {
        self.user = user
        self.remote = remote
        self.canRequest = canRequest
    }

    public subscript<T>(dynamicMember keyPath: KeyPath<User, T>) -> T { user[keyPath: keyPath] }

    private enum CodingKeys: String, CodingKey { case remote, canRequest }

    public init(from decoder: Decoder) throws {
        user = try User(from: decoder)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        remote = try c.decode(Bool.self, forKey: .remote)
        canRequest = (try? c.decodeIfPresent(Bool.self, forKey: .canRequest)) ?? false
    }

    public func encode(to encoder: Encoder) throws {
        try user.encode(to: encoder)
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(remote, forKey: .remote)
        try c.encode(canRequest, forKey: .canRequest)
    }
}

/// The install as `POST /api/auth/token` and «Устройства» describe it.
public struct DeviceInfo: Codable, Sendable, Equatable, Hashable {
    public var id: String
    public var name: String
    public var model: String
    public var version: String
    /// What the app runs on (`ios` for an iPhone, `ipados` for an iPad: `DeviceIdentity.platform(idiom:)`). A
    /// server that is not told never offers the device as a TV; an unknown value it keeps as "other".
    public var platform: String

    public init(id: String, name: String, model: String, version: String, platform: String) {
        self.id = id
        self.name = name
        self.model = model
        self.version = version
        self.platform = platform
    }
}

/// `POST /api/auth/token` answer.
public struct TokenResponse: Codable, Sendable, Equatable {
    public var token: String
    public var user: Me
}

/// `POST /api/auth/token` body. A nil password is left out.
struct TokenRequest: Encodable, Sendable {
    var userId: Int64
    var password: String?
    var device: DeviceInfo
}
