import Foundation

/// A track's ReplayGain from the server (`TrackDTO.replayGain`): gains in
/// dB on the ReplayGain reference (-18 LUFS), linear peaks; nil: unknown.
public struct ReplayGain: Sendable, Hashable {
    public var trackDb: Double?
    public var albumDb: Double?
    public var trackPeak: Double?
    public var albumPeak: Double?

    public init(trackDb: Double? = nil, albumDb: Double? = nil, trackPeak: Double? = nil, albumPeak: Double? = nil) {
        self.trackDb = trackDb
        self.albumDb = albumDb
        self.trackPeak = trackPeak
        self.albumPeak = albumPeak
    }
}

/// «Выравнивание громкости» of music (web normalize.ts): the gain each
/// track plays at so tracks of different albums sound about as loud,
/// remembered on the device (`vault.music.normalize`).
public enum VolumeLeveling: String, Sendable, CaseIterable {
    /// The album gain while an album plays in its order, else the track's.
    case auto
    case album
    case track
    case off

    public static let key = "vault.music.normalize"
    /// dB above the ReplayGain reference (-18 LUFS → about -14 LUFS).
    public static let preampDb = 4.0
    static let minDb = -24.0
    static let maxDb = 12.0

    /// The setting chosen last; `.auto` when none.
    public static func load(_ defaults: UserDefaults) -> VolumeLeveling {
        defaults.string(forKey: key).flatMap(VolumeLeveling.init(rawValue:)) ?? .auto
    }

    public static func save(_ mode: VolumeLeveling, _ defaults: UserDefaults) {
        defaults.set(mode.rawValue, forKey: key)
    }

    /// `.auto` made concrete for queue[index]: the album gain when not
    /// shuffled and a neighbour in the queue is of the same album.
    public func resolved(albumIds: [Int64], index: Int, shuffled: Bool) -> VolumeLeveling {
        guard self == .auto else { return self }
        guard !shuffled, albumIds.indices.contains(index), albumIds[index] != 0 else { return .track }
        let id = albumIds[index]
        let same = { (j: Int) in albumIds.indices.contains(j) && albumIds[j] == id }
        return same(index - 1) || same(index + 1) ? .album : .track
    }

    /// The linear gain of a track: the album gain (the track's when the
    /// album's is unknown) or the track's, plus `preampDb`, limited by its
    /// peak (gain × peak ≤ 1; no boost when the peak is unknown) and by
    /// `ceiling` (the app's audio mix cannot make a sound louder than the
    /// file: 1); 1 when off or unknown.
    public static func linearGain(_ g: ReplayGain?, mode: VolumeLeveling, ceiling: Double = 1) -> Double {
        guard let g, mode != .off else { return 1 }
        var db: Double?
        var peak: Double?
        if mode == .album, let a = g.albumDb, a.isFinite {
            db = a
            peak = g.albumPeak
        } else if let t = g.trackDb, t.isFinite {
            db = t
            peak = g.trackPeak
        }
        guard let db else { return 1 }
        var lin = pow(10, min(max(db + preampDb, minDb), maxDb) / 20)
        if let peak, peak.isFinite, peak > 0 {
            lin = min(lin, 1 / peak)
        } else {
            lin = min(lin, 1) // an unknown peak: never louder than the file (it might clip)
        }
        return min(lin, ceiling)
    }
}
