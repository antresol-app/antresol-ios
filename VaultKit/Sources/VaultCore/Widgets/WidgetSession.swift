import Foundation
import Security

/// The signed-in profile as the widgets need it: they are a process of their
/// own and ask the server themselves. One at a time: a profile switch revokes
/// the token of the profile left.
public struct WidgetSession: Codable, Sendable, Hashable {
    public var account: ServerAccount
    public var token: String
    /// The interface language («ru», «en»).
    public var language: String

    public init(account: ServerAccount, token: String, language: String) {
        self.account = account
        self.token = token
        self.language = language
    }
}

/// Where the app leaves the session for the widgets: in the Keychain group the app and its widgets share (no App Group, which
/// would need the portal). `group` is the full name, team prefix included.
public struct KeychainWidgetSessionStore: Sendable {
    let group: String

    /// The group's name, as the build filled it in («VaultKeychainGroup» in
    /// both Info.plists); nil in a build without one.
    public static func shared(bundle: Bundle = .main) -> KeychainWidgetSessionStore? {
        guard let group = bundle.object(forInfoDictionaryKey: "VaultKeychainGroup") as? String, !group.isEmpty else { return nil }
        return KeychainWidgetSessionStore(group: group)
    }

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "widget.session",
         kSecAttrAccount as String: "current", kSecAttrAccessGroup as String: group]
    }

    public func load() throws -> WidgetSession? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &out)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
        return (out as? Data).flatMap { try? JSONDecoder().decode(WidgetSession.self, from: $0) }
    }

    /// nil: nobody is signed in.
    public func save(_ session: WidgetSession?) throws {
        guard let session else {
            let status = SecItemDelete(query as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
            return
        }
        let data = try JSONEncoder().encode(session)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecSuccess { return }
        guard status == errSecItemNotFound else { throw KeychainError(status: status) }
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let added = SecItemAdd(add as CFDictionary, nil)
        guard added == errSecSuccess else { throw KeychainError(status: added) }
    }
}
