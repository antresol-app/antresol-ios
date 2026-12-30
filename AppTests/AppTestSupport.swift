import Foundation

/// The fixture server (scripts/fixture-server.sh), passed through the
/// scheme's test environment as `VAULT_FIXTURE_URL`. Empty or unset: the
/// tests that need it are skipped.
nonisolated enum AppTestSupport {
    static var fixtureURL: String? {
        let value = ProcessInfo.processInfo.environment["VAULT_FIXTURE_URL"] ?? ""
        return value.isEmpty || value.hasPrefix("$(") ? nil : value
    }

    static let adminPassword = "fixture-admin"

    static var isIOS: Bool {
        #if os(iOS)
        true
        #else
        false
        #endif
    }

    static func freshDefaults() -> UserDefaults {
        UserDefaults(suiteName: UUID().uuidString)!
    }
}
