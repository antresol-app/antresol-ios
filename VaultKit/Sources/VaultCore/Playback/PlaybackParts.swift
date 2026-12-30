import Foundation

/// Which files of a movie play: numbered parts (cd1, cd2, part 1, and the
/// Russian words for "part" and "disc") all play in order; otherwise the files are
/// alternative versions and only the chosen one plays (web timeline.ts
/// `partNumber`, `playbackParts`).
public enum PlaybackParts {
    /// The files to play one after another.
    public static func select(_ files: [MediaFile], chosenId: Int64? = nil) -> [MediaFile] {
        guard !files.isEmpty else { return [] }
        let numbered = files.map { ($0, partNumber($0.name)) }
        if files.count > 1, numbered.allSatisfy({ $0.1 > 0 }), Set(numbered.map(\.1)).count == files.count {
            return numbered.sorted { $0.1 < $1.1 }.map(\.0)
        }
        return [files.first { $0.id == chosenId } ?? files[0]]
    }

    /// "Film - cd2.mkv" → 2, or 0.
    public static func partNumber(_ name: String) -> Int {
        let stem = (name as NSString).deletingPathExtension
        guard let m = stem.firstMatch(of: pattern), let n = Int(m.output.1) else { return 0 }
        return n
    }

    // The Russian words are written as escapes: VaultCore holds no Cyrillic
    // literals (VocabularyTests). U+0447… is "part", U+0434… is "disc".
    private static let words = ["cd", "dvd", "disc", "disk", "part", "pt",
                                "\u{0447}\u{0430}\u{0441}\u{0442}\u{044C}", "\u{0434}\u{0438}\u{0441}\u{043A}"]

    private static let source = #"(?:^|[\s._\-\[(])(?:"# + words.joined(separator: "|") + #")[\s._-]*(\d{1,2})(?=$|[\s._\-\])])"#

    /// Built per call: Regex is not Sendable, and this runs a few times per item page.
    private static var pattern: Regex<(Substring, Substring)> {
        // The source is a constant that compiles (playbackPartsLatinAndCyrillic).
        try! Regex(source, as: (Substring, Substring).self).ignoresCase()
    }
}
