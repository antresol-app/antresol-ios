import Foundation
import Synchronization
#if os(iOS)
import UIKit
#endif

/// The interface language: Russian (the source text of every string) or
/// English (`L10n+English.swift`). It follows the profile: the server's
/// `effective` interface language (`GET /api/me/ui-language`, set in the
/// profile menu or derived from the profile's languages), remembered on this
/// device so the next launch starts in it; with none («» — a profile that
/// says nothing) the system's (iOS: Settings → Antresol → Language). Every
/// string is computed on use, so a change applies at once: the app's root
/// view is rebuilt with the new language (`AppModel.uiLanguageVersion`).
public nonisolated extension L10n {
    /// The supported languages, the source first.
    static let languages = ["ru", "en"]

    /// Where the profile's language is remembered between launches.
    static let storedLanguageKey = "ui.effectiveLanguage"

    /// "ru" or "en" now.
    private(set) static var uiLanguage: String {
        get { uiLanguageBox.withLock { $0 } }
        set { uiLanguageBox.withLock { $0 = newValue } }
    }
    private static let uiLanguageBox = Mutex(resolveLanguage(
        override: languageOverride ?? stored(UserDefaults.standard), isApp: isApp, preferred: Locale.preferredLanguages))

    /// Running as the app (not the package's tests).
    private static let isApp = Bundle.main.bundleURL.pathExtension == "app"

    /// The language last applied from the profile (nil: follow the system).
    static func stored(_ defaults: UserDefaults) -> String? {
        guard let s = defaults.string(forKey: storedLanguageKey), languages.contains(s) else { return nil }
        return s
    }

    /// Applies the profile's `effective` language ("" or unknown: the
    /// system's) and remembers it for the next launch. Returns whether the
    /// interface language changed.
    @discardableResult
    static func apply(effective: String, defaults: UserDefaults = .standard) -> Bool {
        let wanted = languages.contains(effective) ? effective : nil
        if let wanted { defaults.set(wanted, forKey: storedLanguageKey) } else { defaults.removeObject(forKey: storedLanguageKey) }
        let next = resolveLanguage(override: languageOverride ?? wanted, isApp: isApp, preferred: Locale.preferredLanguages)
        guard next != uiLanguage else { return false }
        uiLanguage = next
        return true
    }

    /// `VAULT_UI_LANGUAGE` (Debug builds only: the package's tests and
    /// screenshots); a Release build follows the profile and the system.
    private static var languageOverride: String? {
        #if DEBUG
        ProcessInfo.processInfo.environment["VAULT_UI_LANGUAGE"]
        #else
        nil
        #endif
    }

    /// The interface language for the app target and `APIClient.language`.
    static var interfaceLanguage: String { uiLanguage }

    static var isEnglish: Bool { uiLanguage == "en" }

    /// Dates, numbers and capitalisation: the interface language with the
    /// device's region, calendar and 12/24-hour clock (`locale(language:device:)`).
    /// Outside an app (the package's tests) the fixed en_US / ru_RU.
    static var locale: Locale {
        guard isApp else { return Locale(identifier: isEnglish ? "en_US" : "ru_RU") }
        let language = uiLanguage, device = Locale.current
        return localeCache.withLock { cache in
            if let hit = cache, hit.language == language, hit.device == device { return hit.locale }
            let made = locale(language: language, device: device)
            cache = (language, device, made)
            return made
        }
    }

    private static let localeCache = Mutex<(language: String, device: Locale, locale: Locale)?>(nil)

    /// The locale that writes in `language` ("ru" / "en") and formats as
    /// the `device` does: its region (date order, separators, the week's
    /// first day), calendar, numbering and hour cycle, the user's own 12/24
    /// choice included. The device's locale itself when it is in that
    /// language already; a device without a region gets the language's own.
    static func locale(language: String, device: Locale) -> Locale {
        if device.language.languageCode?.identifier == language { return device }
        var c = Locale.Components(locale: device)
        // only the language changes (its script with it); the components keep the device's region
        c.languageComponents.languageCode = Locale.LanguageCode(language)
        c.languageComponents.script = nil
        if c.languageComponents.region == nil { c.languageComponents.region = language == "en" ? "US" : "RU" }
        return Locale(components: c)
    }

    /// The first preferred language that is Russian or English (by its
    /// primary subtag), English when none is. `preferred` is the user's own
    /// list (`Locale.preferredLanguages`: the per-app language first), not
    /// the bundle's `preferredLocalizations`, which answers the development
    /// region when nothing matches and so never let «neither» reach English.
    /// Outside an app (the package's tests) the source language, unless
    /// `VAULT_UI_LANGUAGE` says otherwise.
    static func resolveLanguage(override: String?, isApp: Bool, preferred: [String]) -> String {
        if let override, languages.contains(override) { return override }
        guard isApp else { return "ru" }
        for tag in preferred {
            let primary = tag.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? ""
            if languages.contains(primary) { return primary }
        }
        return "en"
    }

    /// A Russian source string in the interface language.
    static func tr(_ ru: String) -> String {
        isEnglish ? translate(ru, to: "en") : ru
    }

    /// `ru` in `language` (the source itself for Russian or a missing entry).
    static func translate(_ ru: String, to language: String) -> String {
        language == "en" ? (english[ru] ?? ru) : ru
    }

    /// The menu row that opens the system's per-app language choice.
    static var interfaceLanguageRow: String { tr("Язык интерфейса") }

    #if os(iOS)
    /// The app's page in Settings (the camera permission lives there).
    static var appSettingsURL: URL? { URL(string: UIApplication.openSettingsURLString) }
    #endif

    /// Quotation marks: «» in Russian, “” in English.
    static var openQuote: String { isEnglish ? "\u{201C}" : "«" }
    static var closeQuote: String { isEnglish ? "\u{201D}" : "»" }
    static func quoted(_ s: String) -> String { openQuote + s + closeQuote }

    /// «5 серий» / "5 episodes": the count and its word in the interface language.
    static func count(_ n: Int, ru one: String, _ few: String, _ many: String, en enOne: String, _ enOther: String) -> String {
        "\(n) " + (isEnglish ? (abs(n) == 1 ? enOne : enOther) : RuPlural.form(n, one, few, many))
    }
}
