import Foundation
import Testing
import UIKit

/// The app's Info.plist as built. The 127.0.0.1 fixture tests cannot see
/// these keys, so they are checked here.
@Suite struct PlatformConfigTests {
    private var info: [String: Any] { Bundle.main.infoDictionary ?? [:] }

    /// ui-app-1: with `NSAllowsLocalNetworking` present, iOS and macOS ignore
    /// `NSAllowsArbitraryLoads`, and a plain-http away address on a hostname
    /// (DDNS, Tailscale) fails with -1022.
    @Test func atsAllowsArbitraryLoadsOnly() throws {
        let ats = try #require(info["NSAppTransportSecurity"] as? [String: Any])
        #expect(ats["NSAllowsArbitraryLoads"] as? Bool == true)
        #expect(ats["NSAllowsLocalNetworking"] == nil)
        #expect(ats["NSAllowsArbitraryLoadsForMedia"] == nil)
        #expect(ats["NSAllowsArbitraryLoadsInWebContent"] == nil)
    }

    /// ui-app-4: AppModel is one per process and assumes one window. An iPhone, which never opens a second window, may
    /// have a second scene: the car's.
    @MainActor @Test func singleScene() throws {
        let manifest = try #require(info["UIApplicationSceneManifest"] as? [String: Any])
        #expect(manifest["UIApplicationSupportsMultipleScenes"] as? Bool == (UIDevice.current.userInterfaceIdiom == .phone))
    }

    /// A device whose language is neither Russian nor English gets English:
    /// the bundle falls back to its development region (the system's alerts
    /// and controls follow it), and that is English, with both languages'
    /// permission texts shipped.
    @Test func otherLanguagesFallBackToEnglish() throws {
        #expect(Bundle.main.developmentLocalization == "en")
        #expect(Set(Bundle.main.localizations).isSuperset(of: ["ru", "en"]))
        #expect(Bundle.preferredLocalizations(from: Bundle.main.localizations, forPreferences: ["fr-FR"]).first == "en")
        // nor does the system take Russian for a neighbouring language
        #expect(Bundle.preferredLocalizations(from: Bundle.main.localizations, forPreferences: ["uk-UA"]).first == "en")
        #expect(Bundle.preferredLocalizations(from: Bundle.main.localizations, forPreferences: ["be-BY", "uk"]).first == "en")
        #expect(Bundle.preferredLocalizations(from: Bundle.main.localizations, forPreferences: ["de", "ru-RU"]).first == "ru")
        for language in ["ru", "en"] {
            let strings = try #require(Bundle.main.url(forResource: "InfoPlist", withExtension: "strings", subdirectory: nil, localization: language))
            let texts = try #require(NSDictionary(contentsOf: strings) as? [String: String])
            #expect(texts["NSLocalNetworkUsageDescription"]?.isEmpty == false)
        }
    }

    /// The un-localised permission texts (the root Info.plist) are in the
    /// development language, English, word for word the `en` ones; Russian
    /// lives in `ru.lproj` only. And the text the system shows in an alert
    /// is the one of the localisation the bundle picked for this launch (run
    /// with `-testLanguage uk`, a device in neither language: English).
    @Test func permissionTextsFollowTheBundlesLanguage() throws {
        func texts(_ language: String) throws -> [String: String] {
            let strings = try #require(Bundle.main.url(forResource: "InfoPlist", withExtension: "strings", subdirectory: nil, localization: language))
            return try #require(NSDictionary(contentsOf: strings) as? [String: String])
        }
        let en = try texts("en"), ru = try texts("ru")
        let picked = try #require(Bundle.main.preferredLocalizations.first)
        #expect(["ru", "en"].contains(picked))
        // whatever this machine's languages are: the bundle's own rule for them (English unless Russian is asked for first of the two)
        #expect(picked == Bundle.preferredLocalizations(from: Bundle.main.localizations, forPreferences: Locale.preferredLanguages).first)
        var keys = ["NSLocalNetworkUsageDescription"]
        #if os(iOS)
        keys.append("NSCameraUsageDescription")
        #endif
        for key in keys {
            let base = try #require(info[key] as? String)
            #expect(base == en[key], "\(key): the root text is not the English one")
            #expect(ru[key] != nil && ru[key] != base)
            #expect(Bundle.main.object(forInfoDictionaryKey: key) as? String == (picked == "ru" ? ru : en)[key], "\(key) for \(picked)")
        }
    }

    /// App Store readiness (every build is the App Store app): export
    /// compliance is answered, audio is the only background mode, the only
    /// background task is the device-copy preparation, no music
    /// library access, the version comes from MARKETING_VERSION, the privacy
    /// manifest and the policy link ship.
    @Test func appStoreReadiness() throws {
        #expect(info["VaultDistribution"] == nil)
        #expect(info["NSAppleMusicUsageDescription"] == nil)
        // the device-copy preparation's continued-processing task only (no refresh task)
        #expect(info["BGTaskSchedulerPermittedIdentifiers"] as? [String] == [Bundle.main.bundleIdentifier! + ".device-copy.*"])
        #if os(iOS)
        #expect(info["UIBackgroundModes"] as? [String] == ["audio"])
        #endif
        #expect(info["ITSAppUsesNonExemptEncryption"] as? Bool == false)
        #expect(info["UIRequiresFullScreen"] == nil)
        let version = try #require(info["CFBundleShortVersionString"] as? String)
        #expect(!version.isEmpty && !version.contains("$("))
        let policy = try #require(info["VaultPrivacyPolicyURL"] as? String)
        #expect(policy.hasPrefix("https://"))
        #expect((info["VaultSupportURL"] as? String)?.hasPrefix("https://") == true)
        let manifest = try #require(Bundle.main.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"))
        let plist = try #require(NSDictionary(contentsOf: manifest) as? [String: Any])
        #expect(plist["NSPrivacyTracking"] as? Bool == false)
        let types = (plist["NSPrivacyAccessedAPITypes"] as? [[String: Any]] ?? []).compactMap { $0["NSPrivacyAccessedAPIType"] as? String }
        #expect(Set(types) == ["NSPrivacyAccessedAPICategoryUserDefaults", "NSPrivacyAccessedAPICategoryFileTimestamp",
                               "NSPrivacyAccessedAPICategoryDiskSpace", "NSPrivacyAccessedAPICategorySystemBootTime"])
    }
}
