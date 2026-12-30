import Foundation

/// The parts of a movie (cd1, cd2…) on one timeline (web timeline.ts).
/// Progress positions are on the whole timeline.
public struct VideoTimeline: Sendable, Hashable {
    /// The server's «watched» threshold (progress.finishedPercent).
    public static let finished = 0.92

    /// Part durations in milliseconds.
    public let parts: [Int64]

    public init(parts: [Int64]) {
        self.parts = parts
    }

    /// The timeline of the files to play (see `PlaybackParts.select`).
    public init(files: [MediaFile]) {
        self.init(parts: files.map { $0.durationMs ?? 0 })
    }

    /// Seconds.
    public var total: Double { parts.reduce(0) { $0 + Self.seconds($1) } }

    /// Where each part starts, seconds.
    public var starts: [Double] {
        var acc = 0.0
        return parts.map { d in
            defer { acc += Self.seconds(d) }
            return acc
        }
    }

    /// A position on the whole timeline → the part and the offset inside it.
    /// Parts without a known duration are skipped, except the last one.
    public func locate(_ absSec: Double) -> (part: Int, offset: Double) {
        let starts = starts
        for i in stride(from: parts.count - 1, through: 0, by: -1) {
            if absSec >= starts[i], i == parts.count - 1 || parts[i] > 0 {
                return (i, max(0, absSec - starts[i]))
            }
        }
        return (0, max(0, absSec))
    }

    /// The position on the whole timeline of `offset` seconds into `part`.
    public func absolute(part: Int, offset: Double) -> Double {
        let starts = starts
        guard starts.indices.contains(part) else { return offset }
        return starts[part] + offset
    }

    /// The resume point for a 0…1 progress, whole seconds; 0 (start from
    /// the beginning) under 10 s or at ≥ 92 %.
    public func resumeSec(progress: Double) -> Double {
        let total = total
        guard progress > 0, progress < Self.finished, total > 0 else { return 0 }
        let t = progress * total
        return t < 10 ? 0 : t.rounded(.down)
    }

    private static func seconds(_ ms: Int64) -> Double { Double(ms) / 1000 }
}
