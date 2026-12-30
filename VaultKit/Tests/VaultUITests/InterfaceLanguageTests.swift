import Foundation
import Testing
@testable import VaultUI

/// Russian and English: which one the app picks, and that every Russian
/// source string has its English text.
@Suite struct InterfaceLanguageTests {
    @Test func followsTheFirstSupportedPreferredLanguage() {
        func pick(_ preferred: [String]) -> String { L10n.resolveLanguage(override: nil, isApp: true, preferred: preferred) }
        #expect(pick(["ru-RU"]) == "ru")
        #expect(pick(["en-GB", "ru"]) == "en")
        #expect(pick(["uk-UA", "ru-RU"]) == "ru")
        #expect(pick(["de-DE", "fr"]) == "en")
        #expect(pick([]) == "en")
        #expect(pick(["ru_RU"]) == "ru")
        // neither Russian nor English anywhere in the list: English, not the source language
        #expect(pick(["fr-FR"]) == "en")
        #expect(pick(["zh-Hans-CN", "ja-JP"]) == "en")
        #expect(pick(["uk-UA"]) == "en")
        // the package's tests read the source; an override wins anywhere
        #expect(L10n.resolveLanguage(override: nil, isApp: false, preferred: ["en"]) == "ru")
        #expect(L10n.resolveLanguage(override: "en", isApp: false, preferred: []) == "en")
        #expect(L10n.resolveLanguage(override: "xx", isApp: true, preferred: ["ru"]) == "ru")
    }

    /// The interface language writes the words; the device decides the formats.
    @Test func localeKeepsTheDevicesRegionCalendarAndClock() {
        func made(_ language: String, _ device: String) -> Locale { L10n.locale(language: language, device: Locale(identifier: device)) }
        // the same language: the device's locale as it is
        #expect(made("en", "en_GB") == Locale(identifier: "en_GB"))
        #expect(made("ru", "ru_KZ") == Locale(identifier: "ru_KZ"))
        // English on a German device: English words, the German region, the 24-hour clock
        let enDE = made("en", "de_DE")
        #expect(enDE.language.languageCode == "en")
        #expect(enDE.region == "DE")
        #expect(enDE.hourCycle == .zeroToTwentyThree)
        // Russian on an American device: the 12-hour clock of that region
        let ruUS = made("ru", "en_US")
        #expect(ruUS.language.languageCode == "ru")
        #expect(ruUS.region == "US")
        #expect(ruUS.hourCycle == .oneToTwelve)
        // the user's own 24-hour choice and calendar win over the region's
        let chosen = made("ru", "en_US@calendar=buddhist;hours=h23")
        #expect(chosen.hourCycle == .zeroToTwentyThree)
        #expect(chosen.calendar.identifier == .buddhist)
        #expect(chosen.region == "US")
        // no region on the device: the language's own
        #expect(made("ru", "fr").region == "RU")
        #expect(made("en", "fr").region == "US")
        // the words follow the language
        let day = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(day.formatted(Date.FormatStyle(locale: ruUS, timeZone: .gmt).day().month(.wide)) == "15 января")
        // the package's tests keep the fixed locale
        #expect(["ru_RU", "en_US"].contains(L10n.locale.identifier))
    }

    /// The `tr("…")` literals of the L10n sources (with `\(Brand.name)` as it reads at run time).
    private func sourceKeys() throws -> [String] {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../Sources/VaultUI/Strings").standardized
        var keys: [String] = []
        for file in try FileManager.default.contentsOfDirectory(atPath: dir.path) where file.hasPrefix("L10n") && file != "L10n+English.swift" {
            let text = try String(contentsOf: dir.appendingPathComponent(file), encoding: .utf8)
            for m in text.matches(of: /tr\("((?:[^"\\\n]|\\.)*)"\)/) {
                keys.append(String(m.1).replacingOccurrences(of: "\\(Brand.name)", with: Brand.name)
                    .replacingOccurrences(of: "\\u{00A0}", with: "\u{00A0}")
                    .replacingOccurrences(of: "\\u{2011}", with: "\u{2011}"))
            }
        }
        return keys
    }

    @Test func everySourceStringHasEnglish() throws {
        let keys = try sourceKeys()
        #expect(keys.count > 400)
        let missing = keys.filter { L10n.english[$0] == nil }
        #expect(missing.isEmpty, "no English for: \(missing.prefix(10))")
        let unused = Set(L10n.english.keys).subtracting(keys)
        #expect(unused.isEmpty, "English for strings no longer in L10n: \(unused.prefix(10))")
    }

    @Test func theEnglishIsEnglish() {
        for (ru, en) in L10n.english {
            #expect(!en.isEmpty, "«\(ru)» has an empty translation")
            #expect(en.firstMatch(of: /[А-Яа-яЁё]/) == nil, "«\(ru)» → «\(en)» still has Cyrillic")
            // a piece of a composed string keeps its edges
            #expect(ru.hasPrefix(" ") == en.hasPrefix(" ") && ru.hasSuffix(" ") == en.hasSuffix(" "), "«\(ru)» → «\(en)»: spaces at the edges differ")
        }
    }

    @Test func translateLooksUpTheSource() {
        #expect(L10n.translate("Сменить профиль", to: "en") == "Switch Profile")
        #expect(L10n.translate("Сменить профиль", to: "ru") == "Сменить профиль")
        #expect(L10n.translate("нет такой строки", to: "en") == "нет такой строки")
        // the tests run in the source language
        #expect(L10n.uiLanguage == "ru" && L10n.switchProfile == "Сменить профиль")
        #expect(L10n.quoted("Брат") == "«Брат»")
    }
}
