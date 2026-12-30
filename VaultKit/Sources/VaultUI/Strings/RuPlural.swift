import Foundation

/// Russian plural forms, like the web's `count(n, ['песня','песни','песен'])`.
public nonisolated enum RuPlural {
    /// `one` for 1, 21, 101…; `few` for 2–4, 22–24…; `many` for 0, 5–20, 25–30…
    public static func form(_ n: Int, _ one: String, _ few: String, _ many: String) -> String {
        let a = abs(n)
        let mod10 = a % 10, mod100 = a % 100
        if mod10 == 1 && mod100 != 11 { return one }
        if (2...4).contains(mod10) && !(12...14).contains(mod100) { return few }
        return many
    }
}
