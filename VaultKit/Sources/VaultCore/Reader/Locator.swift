import Foundation

/// Reading positions as the server stores them (`progress.locator`): an EPUB
/// CFI from foliate for books, or `page:N` (1-based) for PDF and comics.
public enum Locator {
    /// `page:12`.
    public static func page(_ n: Int) -> String { "page:\(n)" }

    /// 12 for `page:12`; nil for a CFI or anything else.
    public static func parsePage(_ locator: String) -> Int? {
        guard locator.hasPrefix("page:") else { return nil }
        let digits = locator.dropFirst(5)
        guard !digits.isEmpty, digits.allSatisfy(\.isASCIIDigit), let n = Int(digits), n >= 1 else { return nil }
        return n
    }

    /// A PDF's fraction (web PdfReader.tsx:67): the pages passed, `(page - 1) / total`;
    /// the whole document only once its end is on screen.
    public static func pdfFraction(page: Int, total: Int, atEnd: Bool) -> Double {
        if atEnd { return 1 }
        guard total > 0 else { return 0 }
        return Double(max(0, page - 1)) / Double(total)
    }

    /// The start of a range CFI (`epubcfi(/6/2!/4,/2,/6/1:43)` → `epubcfi(/6/2!/4/2)`):
    /// the place a page begins, which a re-layout keeps. Other locators are returned as they are.
    public static func cfiStart(_ locator: String) -> String {
        guard locator.hasPrefix("epubcfi("), locator.hasSuffix(")") else { return locator }
        let inner = locator.dropFirst(8).dropLast()
        let parts = inner.split(separator: ",", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return locator }
        return "epubcfi(\(parts[0])\(parts[1]))"
    }

    /// A range CFI (`epubcfi(P,S,E)`): foliate's settled page, not a coarse point.
    public static func isRange(_ locator: String) -> Bool {
        locator.hasPrefix("epubcfi(") && locator.hasSuffix(")")
            && locator.dropFirst(8).dropLast().split(separator: ",", omittingEmptySubsequences: false).count == 3
    }

    /// Whether two CFI points name the same place at different precision
    /// (`epubcfi(/6/2!/4)` and `epubcfi(/6/2!/4/2)`: foliate reports the
    /// coarser one while a page settles). Equal points are the same place.
    public static func samePlace(_ a: String, _ b: String) -> Bool {
        func inner(_ s: String) -> Substring {
            s.hasPrefix("epubcfi(") && s.hasSuffix(")") ? s.dropFirst(8).dropLast() : Substring(s)
        }
        let x = inner(a), y = inner(b)
        return x == y || y.hasPrefix(x + "/") || x.hasPrefix(y + "/")
    }
}

extension Character {
    fileprivate var isASCIIDigit: Bool { ("0"..."9").contains(self) }
}
