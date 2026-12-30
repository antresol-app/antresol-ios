import Foundation

/// The app's public pages, from the Info.plist (`VaultPrivacyPolicyURL`,
/// `VaultSupportURL`, `VaultInstallURL`, set per build in project.yml / an
/// xcconfig). An empty or malformed value hides its link.
public nonisolated enum AppLinks {
    public static let privacyPolicyKey = "VaultPrivacyPolicyURL"
    public static let supportKey = "VaultSupportURL"
    public static let installKey = "VaultInstallURL"

    static func url(_ key: String, in info: [String: Any]?) -> URL? {
        guard let s = (info?[key] as? String)?.trimmingCharacters(in: .whitespaces), !s.isEmpty,
              let url = URL(string: s), let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              url.host()?.isEmpty == false
        else { return nil }
        return url
    }

    public static func privacyPolicy(in info: [String: Any]? = Bundle.main.infoDictionary) -> URL? {
        url(privacyPolicyKey, in: info)
    }

    public static func support(in info: [String: Any]? = Bundle.main.infoDictionary) -> URL? {
        url(supportKey, in: info)
    }

    /// «Как установить сервер»: the install page, else the support page.
    public static func install(in info: [String: Any]? = Bundle.main.infoDictionary) -> URL? {
        url(installKey, in: info) ?? support(in: info)
    }

    /// «1.0.0 (12)» from the Info.plist; nil when it has no version (swift test).
    public static func version(in info: [String: Any]? = Bundle.main.infoDictionary) -> String? {
        guard let short = info?["CFBundleShortVersionString"] as? String else { return nil }
        if let build = info?["CFBundleVersion"] as? String, !build.isEmpty { return "\(short) (\(build))" }
        return short
    }
}
