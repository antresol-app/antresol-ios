import Foundation

/// `GET` / `PUT /api/me/ui-language`: the profile's interface language.
/// `language` is what the profile chose ("" none: the profile's audio
/// languages, else the household's, decide); `effective` is what the apps
/// show ("ru" | "en"; "" nothing known: the device's).
public struct UILanguage: Codable, Sendable, Equatable {
    public var language: String
    public var effective: String

    public init(language: String = "", effective: String = "") {
        self.language = language
        self.effective = effective
    }

    enum CodingKeys: String, CodingKey { case language, effective }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        language = try c.decodeIfPresent(String.self, forKey: .language) ?? ""
        effective = try c.decodeIfPresent(String.self, forKey: .effective) ?? ""
    }
}

struct UILanguageBody: Encodable, Sendable {
    var language: String
}

extension APIClient {
    public func uiLanguage() async throws -> UILanguage {
        try await get("/api/me/ui-language")
    }

    /// "" follows the profile ("as the profile says"), "ru" / "en" pins it.
    public func setUILanguage(_ language: String) async throws -> UILanguage {
        try await send("PUT", "/api/me/ui-language", body: UILanguageBody(language: language))
    }
}
