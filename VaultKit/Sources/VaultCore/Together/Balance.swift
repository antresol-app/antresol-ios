import Foundation

/// The film/voices balance of «Смотреть вместе»: one number `b` in 0...1 (the middle is the default) that sets how
/// loud the other members' voices are and how far the film is turned down while somebody speaks. The same numbers
/// on every platform; kept on this device only (`together.balance` in the user defaults), never sent anywhere.
///
/// - voice gain: −2 dB at 0, +4 dB at the middle, +10 dB at 1 (`voiceGain`; above 1, so it goes through a limiter);
/// - film while ANOTHER member speaks: −6 dB at 0, −20 dB at the middle, −34 dB at 1 (`duckGain`);
/// - film while only THIS device speaks: half of that in dB (`selfDuckGain`).
public enum TogetherBalance {
    /// The user defaults key.
    public static let key = "together.balance"
    public static let defaultValue = 0.5

    /// `b` as a balance: 0...1, the default for anything else (a missing or non-finite value).
    public static func clamped(_ b: Double?) -> Double {
        guard let b, b.isFinite else { return defaultValue }
        return min(1, max(0, b))
    }

    /// The stored balance (the default when none was ever set).
    public static func stored(in defaults: UserDefaults = .standard) -> Double {
        clamped(defaults.object(forKey: key) as? Double)
    }

    public static func store(_ b: Double, in defaults: UserDefaults = .standard) {
        defaults.set(clamped(b), forKey: key)
    }

    public static func voiceGainDb(_ b: Double) -> Double { -2 + 12 * clamped(b) }
    public static func duckGainDb(_ b: Double) -> Double { -6 - 28 * clamped(b) }
    public static func selfDuckGainDb(_ b: Double) -> Double { duckGainDb(b) / 2 }

    /// Linear gain of a level in decibels.
    public static func linear(db: Double) -> Double { pow(10, db / 20) }

    /// The other members' voices (linear; above 1 at the middle and beyond, so a limiter has to follow it).
    public static func voiceGain(_ b: Double) -> Double { linear(db: voiceGainDb(b)) }
    /// The film's gain while another member speaks.
    public static func duckGain(_ b: Double) -> Double { linear(db: duckGainDb(b)) }
    /// The film's gain while only this device's own voice speaks.
    public static func selfDuckGain(_ b: Double) -> Double { linear(db: selfDuckGainDb(b)) }
}
