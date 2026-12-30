import Foundation

/// A profile on a server, as this device remembers it. The token is not
/// here (TokenStore keeps it under `storageKey`).
public struct ServerAccount: Codable, Sendable, Hashable {
    public var serverId: String
    /// Home address first.
    public var addresses: [URL]
    public var userId: Int64
    public var userName: String
    public var avatar: String

    public init(serverId: String, addresses: [URL], userId: Int64, userName: String, avatar: String) {
        self.serverId = serverId
        self.addresses = addresses
        self.userId = userId
        self.userName = userName
        self.avatar = avatar
    }

    /// Stable across addresses: one server, one profile, one key.
    public var storageKey: String { "\(serverId)/\(userId)" }
}

/// The accounts this device knows and the last one used (`vault.accounts.v2`).
public struct AccountStore: Sendable {
    static let key = "vault.accounts.v2"

    private struct Stored: Codable {
        var accounts: [ServerAccount] = []
        var last: String?
    }

    private let defaults: UserDefaults

    public init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    public var accounts: [ServerAccount] { load().accounts }

    public var last: ServerAccount? {
        let s = load()
        return s.accounts.first { $0.storageKey == s.last }
    }

    /// Adds or replaces the account (by storageKey) and makes it the last one.
    public func save(_ account: ServerAccount) {
        var s = load()
        if let i = s.accounts.firstIndex(where: { $0.storageKey == account.storageKey }) {
            s.accounts[i] = account
        } else {
            s.accounts.append(account)
        }
        s.last = account.storageKey
        store(s)
    }

    /// Puts `address` first in every account of `serverId` (the server moved,
    /// or answers at a new address), keeping their other addresses and the
    /// last account. An address the account already has keeps its place:
    /// `addresses[0]` is «home», and typing the known away address must not
    /// make it home. Returns the updated accounts.
    @discardableResult
    public func moveFirst(_ address: URL, serverId: String) -> [ServerAccount] {
        var s = load()
        var updated: [ServerAccount] = []
        for i in s.accounts.indices where s.accounts[i].serverId == serverId {
            if !s.accounts[i].addresses.contains(address) {
                s.accounts[i].addresses = [address] + s.accounts[i].addresses
            }
            updated.append(s.accounts[i])
        }
        guard !updated.isEmpty else { return [] }
        store(s)
        return updated
    }

    public func remove(_ account: ServerAccount) {
        var s = load()
        s.accounts.removeAll { $0.storageKey == account.storageKey }
        if s.last == account.storageKey { s.last = nil }
        store(s)
    }

    private func load() -> Stored {
        guard let data = defaults.data(forKey: Self.key),
              var s = try? JSONDecoder().decode(Stored.self, from: data)
        else { return Stored() }
        // an account without an address cannot be reached (and AddressResolver needs one)
        s.accounts.removeAll { $0.addresses.isEmpty }
        return s
    }

    private func store(_ s: Stored) {
        defaults.set(try? JSONEncoder().encode(s), forKey: Self.key)
    }
}
