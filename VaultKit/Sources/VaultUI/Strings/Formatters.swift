import Foundation

/// Date and number formatters, built once per interface language: making a
/// `DateFormatter` or `NumberFormatter` costs about a millisecond, and rows and
/// sections asked for one each time their body ran.
nonisolated enum Formatters {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cache: [String: Formatter] = [:]

    private static func cached<F: Formatter>(_ key: String, make: () -> F) -> F {
        lock.lock()
        defer { lock.unlock() }
        let full = L10n.locale.identifier + "|" + key
        if let known = cache[full] as? F { return known }
        let made = make()
        cache[full] = made
        return made
    }

    /// «24 ноября» for "dMMMM": the template in the interface language.
    static func date(template: String) -> DateFormatter {
        cached("date|" + template) {
            let f = DateFormatter()
            f.locale = L10n.locale
            f.setLocalizedDateFormatFromTemplate(template)
            return f
        }
    }

    /// At most `maxFraction` decimals (at least `minFraction`), `signed`: «+0,50» / "-1.25".
    static func number(minFraction: Int = 0, maxFraction: Int, signed: Bool = false) -> NumberFormatter {
        cached("number|\(minFraction)|\(maxFraction)|\(signed)") {
            let f = NumberFormatter()
            f.locale = L10n.locale
            f.minimumFractionDigits = minFraction
            f.maximumFractionDigits = maxFraction
            if signed {
                f.positivePrefix = "+"
                f.negativePrefix = "-"
            }
            return f
        }
    }
}
