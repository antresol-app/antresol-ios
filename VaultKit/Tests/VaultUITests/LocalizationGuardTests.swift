import Foundation
import Testing
@testable import VaultUI

/// Every text a view shows comes from `L10n` (Russian source, `L10n+English.swift` for English;
/// `InterfaceLanguageTests` checks that every source string has its English). A view that writes a
/// literal of its own would show it in one language only, so this fails on
///
/// - a Cyrillic string literal anywhere in the package's sources, the app and the widgets outside `Strings/`;
/// - a literal handed to `Text`, `Label`, `Button`, `Toggle`, `Section`, `TextField`, `Picker`,
///   `navigationTitle`, `accessibilityLabel`… that has a word in it (`Text(verbatim:)` and
///   interpolation-only literals are not words);
/// - an English string in the `english` table that is the Russian one over again (a copied row).
@Suite struct LocalizationGuardTests {
    static let sourceRoot = DesignSystemGuardTests.sourceRoot

    /// The view sources: everything but the strings themselves and the debug-only demo.
    static func viewSources() throws -> [(name: String, lines: [String])] {
        let root = sourceRoot
        let files = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }
            .filter { $0.pathExtension == "swift" }
        return try files.compactMap { file in
            let rel = String(file.path.dropFirst(root.path.count + 1))
            if rel.hasPrefix("Strings/") || rel.hasPrefix("Demo/") { return nil }
            return (rel, try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n"))
        }
    }

    /// The code of a line: no `//` comment (a `//` inside a literal, a URL, is kept).
    static func code(_ line: String) -> String {
        var inString = false
        var previous: Character = " "
        var out = ""
        for ch in line {
            if ch == "\"" && previous != "\\" { inString.toggle() }
            if !inString, ch == "/", previous == "/" { out.removeLast(); break }
            out.append(ch)
            previous = ch
        }
        return out
    }

    /// Names that read the same in every language (a brand, as the artwork's own label says it).
    static let names: Set<String> = ["The Movie Database (TMDB)"]

    static let wordInLiteral = try! NSRegularExpression(
        pattern: #"\b(Text|Label|Button|Toggle|Section|TextField|SecureField|Picker|Menu|LabeledContent|navigationTitle|navigationSubtitle|accessibilityLabel|accessibilityHint|help)\(\s*"((?:[^"\\]|\\.)*)""#)

    /// The literals of `line` that would be shown as they are: a word left once the interpolations are cut out.
    static func shownLiterals(_ line: String) -> [String] {
        let code = code(line)
        return wordInLiteral.matches(in: code, range: NSRange(code.startIndex..., in: code)).compactMap { match in
            guard let range = Range(match.range(at: 2), in: code) else { return nil }
            let literal = String(code[range])
            let bare = literal.replacingOccurrences(of: #"\\\([^)]*\)|\\u\{[0-9A-Fa-f]+\}"#, with: "", options: .regularExpression)
            return bare.contains(where: \.isLetter) && !names.contains(literal) ? literal : nil
        }
    }

    @Test func noCyrillicLiteralOutsideTheStrings() throws {
        var problems: [String] = []
        for (name, lines) in try Self.viewSources() {
            for (i, line) in lines.enumerated() {
                let code = Self.code(line)
                if code.range(of: #""[^"\n]*[А-Яа-яЁё][^"\n]*""#, options: .regularExpression) != nil {
                    problems.append("\(name):\(i + 1): \(line.trimmingCharacters(in: .whitespaces))")
                }
            }
        }
        #expect(problems.isEmpty, Comment(rawValue: "a Russian literal in a view is shown in one language only; put it in L10n:\n" + problems.joined(separator: "\n")))
    }

    /// The layers under the views, the reader host, the voice room, the demo, the app target and the widgets reach
    /// the screen too (an error text, a label a model builds): none writes Russian of its own. `Widgets/WidgetText.swift` is the
    /// widgets' own two-language table (the widget extension has no `L10n`).
    @Test func noCyrillicLiteralBelowTheViewsOrInTheAppAndWidgets() throws {
        let vaultKit = Self.sourceRoot.deletingLastPathComponent().deletingLastPathComponent()
        let repo = vaultKit.deletingLastPathComponent()
        let roots = ["Sources/VaultCore", "Sources/VaultReaderWeb", "Sources/VaultVoice", "Sources/VaultUI/Demo"].map { vaultKit.appending(path: $0) }
            + ["App", "Widgets"].map { repo.appending(path: $0) }
        var problems: [String] = []
        var files = 0
        for root in roots {
            let found = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil), "no \(root.path)")
            for case let file as URL in found where file.pathExtension == "swift" && file.lastPathComponent != "WidgetText.swift" {
                files += 1
                let lines = try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n")
                for (i, line) in lines.enumerated() where Self.code(line).range(of: #""[^"\n]*[А-Яа-яЁё][^"\n]*""#, options: .regularExpression) != nil {
                    problems.append("\(file.lastPathComponent):\(i + 1): \(line.trimmingCharacters(in: .whitespaces))")
                }
            }
        }
        #expect(files > 100, "the scan found only \(files) files")
        #expect(problems.isEmpty, Comment(rawValue: "a Russian literal outside L10n is shown in one language only:\n" + problems.joined(separator: "\n")))
    }

    @Test func noLiteralWordsInViewCalls() throws {
        var problems: [String] = []
        for (name, lines) in try Self.viewSources() {
            for (i, line) in lines.enumerated() {
                for literal in Self.shownLiterals(line) {
                    problems.append("\(name):\(i + 1): «\(literal)»")
                }
            }
        }
        #expect(problems.isEmpty, Comment(rawValue: "a literal in a view is shown as it is, in both languages; use L10n (or Text(verbatim:) for a name):\n" + problems.joined(separator: "\n")))
    }

    @Test func theGuardCatchesALiteral() {
        #expect(Self.shownLiterals(#"Text("Settings")"#) == ["Settings"])
        #expect(Self.shownLiterals(#"    Button("Save") { go() }"#) == ["Save"])
        #expect(Self.shownLiterals(#".navigationTitle("Настройки")"#) == ["Настройки"])
        #expect(Self.shownLiterals(#"Text(L10n.settings)"#).isEmpty)
        #expect(Self.shownLiterals(#"Text(verbatim: "Antresol")"#).isEmpty)
        #expect(Self.shownLiterals(#"Text("\(pre)\(match)\(post)")"#).isEmpty)
        #expect(Self.shownLiterals(#"Text("12") // Text("Settings")"#) == [])
        #expect(Self.shownLiterals(#"Text("\u{2212}" + minutes)"#).isEmpty)
    }

    @Test func noEnglishTextIsTheRussianOneCopied() {
        // a translation that is the source text over again was never translated
        let same = L10n.english.filter { $0.key == $0.value && $0.key.contains(where: \.isLetter) }
        #expect(same.isEmpty, "not translated: \(same.keys.sorted().prefix(10))")
    }
}
