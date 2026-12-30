import Foundation

/// The speeds of an audiobook, remembered for the next book: 0,5× … 3× in
/// tenths, six of them offered first (Apple Podcasts). Music always plays at 1×.
public enum SpeedSteps {
    public static let all: [Double] = (5...30).map { Double($0) / 10 }
    /// What the picker opens on.
    public static let presets: [Double] = [0.8, 1.0, 1.3, 1.5, 1.8, 2.0]
    /// The picker's pages of six, swiped through: the finer steps lie round the presets.
    public static let pages: [[Double]] = {
        let finer = all.filter { !presets.contains($0) }
        let slower = finer.filter { $0 < 1.3 }
        let faster = finer.filter { $0 > 1.3 }
        return [slower, presets] + stride(from: 0, to: faster.count, by: presets.count).map {
            Array(faster[$0..<min($0 + presets.count, faster.count)])
        }
    }()
    public static let key = "vault.audiobook.rate"

    /// The step closest to a speed (an older build remembered quarters: 1,25 → 1,3).
    public static func nearest(_ rate: Double) -> Double {
        let tenths = (min(max(rate, 0.5), 3) * 10).rounded()
        return tenths / 10
    }

    /// The speed chosen last; 1 when none.
    public static func load(_ defaults: UserDefaults) -> Double {
        let v = defaults.double(forKey: key)
        return v > 0 ? nearest(v) : 1
    }

    public static func save(_ rate: Double, _ defaults: UserDefaults) {
        defaults.set(rate, forKey: key)
    }
}
