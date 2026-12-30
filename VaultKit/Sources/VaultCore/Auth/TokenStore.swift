import Foundation
import Synchronization
#if os(macOS)
import Security
#endif

/// Where device tokens live, one per `ServerAccount.storageKey`.
public protocol TokenStore: Sendable {
    func token(for account: ServerAccount) throws -> String?
    func save(_ token: String, for account: ServerAccount) throws
    func delete(for account: ServerAccount) throws
}

/// Tokens in memory only (tests, demo mode).
public final class MemoryTokenStore: TokenStore {
    private let tokens: Mutex<[String: String]>

    public init(_ initial: [String: String] = [:]) {
        tokens = Mutex(initial)
    }

    public func token(for account: ServerAccount) throws -> String? {
        tokens.withLock { $0[account.storageKey] }
    }

    public func save(_ token: String, for account: ServerAccount) throws {
        tokens.withLock { $0[account.storageKey] = token }
    }

    public func delete(for account: ServerAccount) throws {
        _ = tokens.withLock { $0.removeValue(forKey: account.storageKey) }
    }
}

public enum TokenStores {
    /// Keychain on iOS. On macOS, Keychain when the app is signed with a team
    /// (the data-protection keychain needs one); an ad-hoc build ("Sign to Run
    /// Locally") uses a 0600 file in Application Support instead.
    public static func platformDefault() -> TokenStore {
        #if os(iOS)
        return KeychainTokenStore()
        #else
        if signingTeamID() != nil { return KeychainTokenStore() }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return FileTokenStore(dir: support.appending(path: AppIdentifiers.bundleID, directoryHint: .isDirectory))
        #endif
    }

    #if os(macOS)
    /// The team id this process is signed with, or nil (ad-hoc / unsigned).
    static func signingTeamID() -> String? {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dict = info as? [String: Any]
        else { return nil }
        let team = dict[kSecCodeInfoTeamIdentifier as String] as? String
        return team?.isEmpty == false ? team : nil
    }
    #endif
}
