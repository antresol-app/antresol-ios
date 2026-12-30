import Foundation

/// A TV sign-in code (`ABC234`): six characters of `ABCDEFGHJKMNPQRSTUVWXYZ23456789`.
public enum PairingCode {
    public static let alphabet = Set("ABCDEFGHJKMNPQRSTUVWXYZ23456789")
    public static let length = 6

    /// The code as the server keeps it: upper case, without spaces or dashes. Nil when
    /// what is left is not a code.
    public static func normalize(_ input: String) -> String? {
        let code = String(input.uppercased().filter { $0 != " " && $0 != "-" })
        guard code.count == length, code.allSatisfy(alphabet.contains) else { return nil }
        return code
    }

    #if DEBUG
    /// «ABC 234».
    public static func display(_ code: String) -> String {
        code.count == length ? String(code.prefix(3)) + " " + String(code.suffix(3)) : code
    }
    #endif
}

/// What a TV's QR code says: `<origin>/pair?code=ABC234&sid=<server id>`. The host is
/// not used: approvals always go to the server this device is signed in to (the TV may
/// have reached it at an address the phone cannot, or the other way round).
public struct PairingLink: Equatable, Sendable {
    public var code: String
    /// The TV's server id, when the link names one.
    public var serverId: String?

    public init(code: String, serverId: String?) {
        self.code = code
        self.serverId = serverId
    }

    /// Accepts an http(s) URL whose path is `/pair` (with any base path before it) and that
    /// has a valid `code`; nil for anything else.
    public static func parse(_ text: String) -> PairingLink? {
        guard let components = URLComponents(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              components.host?.isEmpty == false
        else { return nil }
        var path = components.path
        while path.hasSuffix("/") { path.removeLast() }
        guard path == "/pair" || path.hasSuffix("/pair") else { return nil }
        let items = components.queryItems ?? []
        guard let raw = items.first(where: { $0.name == "code" })?.value, let code = PairingCode.normalize(raw) else { return nil }
        let sid = items.first(where: { $0.name == "sid" })?.value?.lowercased()
        return PairingLink(code: code, serverId: sid.flatMap { $0.isEmpty ? nil : $0 })
    }
}

/// A profile the phone may offer for a TV sign-in, as `pair/lookup` of a core that knows
/// Families lists it. A field the server leaves out has its default here.
public struct PairChoice: Codable, Sendable, Equatable, Identifiable {
    public enum Kind: String, Codable, Sendable, Equatable {
        /// The person signed in on this phone.
        case self_ = "self"
        case family
        case profile

        /// A kind this app does not know is an ordinary profile.
        public init(from decoder: Decoder) throws {
            self = Kind(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .profile
        }
    }

    public var id: Int64
    public var name: String
    public var avatar: String
    public var photo: String?
    public var kind: Kind
    public var isKid: Bool
    /// A Family's members' names, when the server shows them to this person.
    public var members: [String]
    /// The server refuses this one for this person; `note` says why, in the person's language.
    public var disabled: Bool
    public var note: String?

    public init(id: Int64, name: String = "", avatar: String = "", photo: String? = nil, kind: Kind = .profile,
                isKid: Bool = false, members: [String] = [], disabled: Bool = false, note: String? = nil) {
        self.id = id
        self.name = name
        self.avatar = avatar
        self.photo = photo
        self.kind = kind
        self.isKid = isKid
        self.members = members
        self.disabled = disabled
        self.note = note
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int64.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        avatar = try c.decodeIfPresent(String.self, forKey: .avatar) ?? ""
        photo = try c.decodeIfPresent(String.self, forKey: .photo)
        kind = try c.decodeIfPresent(Kind.self, forKey: .kind) ?? .profile
        isKid = try c.decodeIfPresent(Bool.self, forKey: .isKid) ?? false
        members = try c.decodeIfPresent([String].self, forKey: .members) ?? []
        disabled = try c.decodeIfPresent(Bool.self, forKey: .disabled) ?? false
        note = try c.decodeIfPresent(String.self, forKey: .note)
    }
}

/// The profile a TV's request is bound to (a TV that asks to switch to one).
public struct PairTarget: Codable, Sendable, Equatable {
    public var id: Int64
    public var name: String
    public var avatar: String
    public var photo: String?
    public var isFamily: Bool
    public var isKid: Bool
    public var hasPassword: Bool

    public init(id: Int64, name: String = "", avatar: String = "", photo: String? = nil,
                isFamily: Bool = false, isKid: Bool = false, hasPassword: Bool = false) {
        self.id = id
        self.name = name
        self.avatar = avatar
        self.photo = photo
        self.isFamily = isFamily
        self.isKid = isKid
        self.hasPassword = hasPassword
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int64.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        avatar = try c.decodeIfPresent(String.self, forKey: .avatar) ?? ""
        photo = try c.decodeIfPresent(String.self, forKey: .photo)
        isFamily = try c.decodeIfPresent(Bool.self, forKey: .isFamily) ?? false
        isKid = try c.decodeIfPresent(Bool.self, forKey: .isKid) ?? false
        hasPassword = try c.decodeIfPresent(Bool.self, forKey: .hasPassword) ?? false
    }
}

/// The one-time «create a Family» hint of `pair/lookup` (`"" | "create" | "ask-admin"`):
/// `create` for an administrator, `askAdmin` for an adult, `none` for anyone else.
public enum PairHint: String, Codable, Sendable, Equatable {
    case none = ""
    case create
    case askAdmin = "ask-admin"

    /// A hint this app does not know is none.
    public init(from decoder: Decoder) throws {
        self = PairHint(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .none
    }
}

/// `POST /api/auth/pair/lookup`: the TV waiting for approval.
public struct PairLookup: Codable, Sendable, Equatable {
    public struct Device: Codable, Sendable, Equatable {
        public var name: String
        public var model: String
        public var version: String

        public init(name: String, model: String = "", version: String = "") {
            self.name = name
            self.model = model
            self.version = version
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
            model = try c.decodeIfPresent(String.self, forKey: .model) ?? ""
            version = try c.decodeIfPresent(String.self, forKey: .version) ?? ""
        }
    }

    public var code: String
    public var device: Device
    /// The TV asked from outside the home network.
    public var remote: Bool
    public var expiresAt: Date?
    /// What this person may sign the TV in to. Nil: a core that does not know Families,
    /// so the screen stays as it was.
    public var choices: [PairChoice]?
    /// The id in `choices` to offer first.
    public var selected: Int64?
    /// The profile the TV's request is bound to, when it is.
    public var target: PairTarget?
    public var hint: PairHint

    public init(code: String, device: Device, remote: Bool, expiresAt: Date? = nil, choices: [PairChoice]? = nil,
                selected: Int64? = nil, target: PairTarget? = nil, hint: PairHint = .none) {
        self.code = code
        self.device = device
        self.remote = remote
        self.expiresAt = expiresAt
        self.choices = choices
        self.selected = selected
        self.target = target
        self.hint = hint
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        code = try c.decode(String.self, forKey: .code)
        device = try c.decodeIfPresent(Device.self, forKey: .device) ?? Device(name: "")
        remote = try c.decodeIfPresent(Bool.self, forKey: .remote) ?? false
        expiresAt = try? c.decodeIfPresent(Date.self, forKey: .expiresAt)
        // A choice the app cannot read is left out; no list at all is an old core.
        choices = (try? c.decodeIfPresent(Lossy<PairChoice>.self, forKey: .choices))?.values
        selected = try? c.decodeIfPresent(Int64.self, forKey: .selected)
        target = try? c.decodeIfPresent(PairTarget.self, forKey: .target)
        hint = (try? c.decodeIfPresent(PairHint.self, forKey: .hint)) ?? .none
    }
}

/// `POST /api/auth/pair/approve` answer.
public struct PairApproval: Codable, Sendable, Equatable {
    public var ok: Bool
    public var userId: Int64
}

private struct PairCodeBody: Encodable { var code: String }
private struct PairApproveBody: Encodable {
    var code: String
    var userId: Int64
}

extension APIClient {
    /// The TV behind `code` (any case; spaces and dashes are ignored by the server).
    public func pairLookup(code: String) async throws -> PairLookup {
        try await send("POST", "/api/auth/pair/lookup", body: PairCodeBody(code: code))
    }

    /// Signs the TV in. `userId` 0 is this session's own profile; another profile's id is
    /// for administrators only (setting up a kid's TV).
    public func pairApprove(code: String, userId: Int64 = 0) async throws -> PairApproval {
        try await send("POST", "/api/auth/pair/approve", body: PairApproveBody(code: code, userId: userId))
    }

    public func pairDeny(code: String) async throws {
        try await sendNoContent("POST", "/api/auth/pair/deny", body: PairCodeBody(code: code))
    }

    /// Tells the server this app showed the «create a Family» hint, so it is not offered again.
    /// A core that has no such call (404) is not an error.
    public func pairHintSeen() async throws {
        do {
            try await sendNoContent("POST", "/api/auth/pair/hint-seen", body: nil as EmptyBody?)
        } catch APIError.notFound {}
    }
}
