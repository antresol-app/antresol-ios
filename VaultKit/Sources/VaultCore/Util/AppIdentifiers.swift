import Foundation

/// Runtime identifiers, all derived from the app's bundle identifier (which
/// comes from `VAULT_BUNDLE_ID` in Local.xcconfig).
public enum AppIdentifiers {
    /// The literal is a test-only fallback: `Bundle.main.bundleIdentifier`
    /// is nil only under `swift test`.
    public static var bundleID: String { Bundle.main.bundleIdentifier ?? "app.antresol.ios" }
    /// The background URLSession identifier (downloads).
    public static var downloadsSession: String { bundleID + ".downloads" }
    /// The Keychain service that holds device tokens.
    public static var keychainService: String { bundleID + ".token" }
    /// The `Logger` subsystem.
    public static var logSubsystem: String { bundleID }
    /// Application Support, where the queues and the saved copies live (the
    /// temporary directory if the system names none).
    public static var applicationSupport: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
    }
}
