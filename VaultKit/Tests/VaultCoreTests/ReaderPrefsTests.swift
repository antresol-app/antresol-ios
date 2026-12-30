import Foundation
import Testing
@testable import VaultCore

@Suite struct ReaderPrefsTests {
    private func defaults() -> UserDefaults { UserDefaults(suiteName: UUID().uuidString)! }

    @Test func prefsDefaultsMatchWeb() throws {
        // web/src/reader/prefs.ts DEFAULT_PREFS, as JSON
        let web = #"{ "fontScale": 1, "theme": "original", "font": "system", "columns": "auto", "margin": "normal" }"#
        let decoded = try JSONDecoder().decode(ReaderPrefs.self, from: Data(web.utf8))
        #expect(decoded == ReaderPrefs())
    }

    @Test func prefsClamp() throws {
        let json = #"{"fontScale":2.5,"theme":"night","font":"iowan","columns":"one","margin":"wide"}"#
        let p = try JSONDecoder().decode(ReaderPrefs.self, from: Data(json.utf8))
        #expect(p.fontScale == 2.0)
        #expect(ReaderPrefs(fontScale: 2.5).fontScale == 2.0)
        #expect(ReaderPrefs(fontScale: 0.5).fontScale == 0.8)
        #expect(ReaderPrefs(fontScale: 1.26).fontScale == 1.3)
        var q = ReaderPrefs()
        q.fontScale = 9
        #expect(q.fontScale == 2.0)
    }

    @Test func prefsStepAndLimits() {
        var p = ReaderPrefs(fontScale: 1.9)
        #expect(p.canGrow)
        p = p.scaled(by: 1)
        #expect(p.fontScale == 2.0)
        #expect(!p.canGrow)
        #expect(p.scaled(by: 1).fontScale == 2.0)
        #expect(ReaderPrefs(fontScale: 0.8).canShrink == false)
        #expect(ReaderPrefs().scaled(by: -1).fontScale == 0.9)
    }

    @Test func prefsUnknownValuesFallBack() throws {
        let json = #"{"fontScale":"big","theme":"sepia","font":"comic","columns":3,"margin":null}"#
        #expect(try JSONDecoder().decode(ReaderPrefs.self, from: Data(json.utf8)) == ReaderPrefs())
        #expect(try JSONDecoder().decode(ReaderPrefs.self, from: Data("{}".utf8)) == ReaderPrefs())
    }

    @Test func prefsStoredUnderWebKey() throws {
        let d = defaults()
        #expect(ReaderPrefs.load(from: d) == ReaderPrefs())
        let p = ReaderPrefs(fontScale: 1.3, theme: .paper, font: .iowan, columns: .one, margin: .wide)
        p.save(to: d)
        #expect(ReaderPrefs.storageKey == "vault.reader.v1")
        let raw = try #require(d.string(forKey: "vault.reader.v1"))
        let object = try #require(try JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any])
        #expect(object["theme"] as? String == "paper")
        #expect(object["font"] as? String == "iowan")
        #expect(object["columns"] as? String == "one")
        #expect(object["margin"] as? String == "wide")
        #expect(object["fontScale"] as? Double == 1.3)
        #expect(ReaderPrefs.load(from: d) == p)
        d.set("not json", forKey: ReaderPrefs.storageKey)
        #expect(ReaderPrefs.load(from: d) == ReaderPrefs())
    }

    @Test func prefsThemesAndMargins() {
        #expect(ReaderPrefs.Theme.original.background == "#ffffff" && ReaderPrefs.Theme.original.foreground == "#1c1c1e")
        #expect(ReaderPrefs.Theme.paper.background == "#f8f1e3" && ReaderPrefs.Theme.paper.foreground == "#3b2f22")
        #expect(ReaderPrefs.Theme.night.background == "#000000" && ReaderPrefs.Theme.night.foreground == "#d1d1d6")
        #expect(ReaderPrefs.Theme.quiet.background == "#4a4a4d" && ReaderPrefs.Theme.quiet.isDark)
        #expect(ReaderPrefs.Theme.calm.background == "#ede0c8")
        #expect(ReaderPrefs.Theme.focus.background == "#fffbf0")
        #expect(ReaderPrefs.Theme.cards == [.original, .quiet, .paper, .bold, .calm, .focus])
        #expect(ReaderPrefs.Margin.allCases.map(\.percent) == [4, 7, 12])
    }

    /// The old themes still decode: «Ночь» became «Тихая».
    @Test func prefsOldThemesDecode() throws {
        func theme(_ raw: String) throws -> ReaderPrefs.Theme {
            try JSONDecoder().decode(ReaderPrefs.self, from: Data(#"{"theme":"\#(raw)"}"#.utf8)).theme
        }
        #expect(try theme("original") == .original)
        #expect(try theme("paper") == .paper)
        #expect(try theme("night") == .quiet)
        for t in ReaderPrefs.Theme.cards { #expect(try theme(t.rawValue) == t) }
        let d = defaults()
        d.set(#"{"fontScale":1.2,"theme":"night","font":"georgia","columns":"auto","margin":"normal"}"#, forKey: ReaderPrefs.storageKey)
        #expect(ReaderPrefs.load(from: d) == ReaderPrefs(fontScale: 1.2, theme: .quiet, font: .georgia))
    }

    @Test func prefsNewFieldsRoundTrip() throws {
        let p = ReaderPrefs(theme: .focus, lineSpacing: .loose, bold: true, justify: false)
        let d = defaults()
        p.save(to: d)
        #expect(ReaderPrefs.load(from: d) == p)
        let raw = try #require(d.string(forKey: ReaderPrefs.storageKey))
        let object = try #require(try JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any])
        #expect(object["lineSpacing"] as? String == "loose")
        #expect(object["bold"] as? Bool == true)
        #expect(object["justify"] as? Bool == false)
        // justify left to the column width is not written (the web's rule applies)
        ReaderPrefs().save(to: d)
        let plain = try #require(try JSONSerialization.jsonObject(with: Data(d.string(forKey: ReaderPrefs.storageKey)!.utf8)) as? [String: Any])
        #expect(plain["justify"] == nil)
        let junk = #"{"lineSpacing":"huge","bold":"yes","justify":3}"#
        #expect(try JSONDecoder().decode(ReaderPrefs.self, from: Data(junk.utf8)) == ReaderPrefs())
    }

    @Test func prefsRenderedInTheDark() {
        #expect(ReaderPrefs(theme: .original).rendered(dark: true).theme == .night)
        #expect(ReaderPrefs(theme: .original).rendered(dark: false).theme == .original)
        #expect(ReaderPrefs(theme: .bold).rendered(dark: true) == ReaderPrefs(theme: .night, bold: true))
        #expect(ReaderPrefs(theme: .bold).rendered(dark: false) == ReaderPrefs(theme: .bold, bold: true))
        for t in [ReaderPrefs.Theme.quiet, .paper, .calm, .focus] {
            #expect(ReaderPrefs(theme: t).rendered(dark: true).theme == t)
        }
    }
}
