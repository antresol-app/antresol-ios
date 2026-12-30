import Foundation

/// A queued track: a stream by id, or a file saved on this device.
public struct QueueItem: Codable, Sendable, Hashable {
    public var trackId: Int64
    public var fileURL: URL?

    public init(trackId: Int64, fileURL: URL? = nil) {
        self.trackId = trackId
        self.fileURL = fileURL
    }
}

public enum RepeatMode: String, Codable, Sendable, CaseIterable {
    case off, all, one

    /// «Повтор»: off → all → one → off.
    public var next: RepeatMode {
        switch self {
        case .off: .all
        case .all: .one
        case .one: .off
        }
    }
}

/// The music queue (web queue.ts plus the queue edits of engine.ts). A
/// value type: the player owns it and asks it where to go.
public struct PlayQueue: Sendable, Hashable {
    /// «Предыдущий трек» after this many seconds restarts the current one.
    public static let restartAfter: Double = 3

    public var items: [QueueItem]
    public var index: Int
    public var repeatMode: RepeatMode = .off
    /// The order before shuffling, while shuffle is on.
    private var original: [QueueItem]?

    public init(items: [QueueItem] = [], index: Int = 0) {
        self.items = items
        self.index = items.isEmpty ? 0 : min(max(index, 0), items.count - 1)
    }

    public var current: QueueItem? { items.indices.contains(index) ? items[index] : nil }
    public var isShuffled: Bool { original != nil }

    /// The current item first, the rest in a random order fixed by `seed`.
    public func shuffled(seed: UInt64) -> PlayQueue {
        var q = self
        q.original = original ?? items
        guard let cur = current else { return q }
        var rest = items
        rest.remove(at: index)
        var rng = SplitMix64(seed: seed)
        rest.shuffle(using: &rng)
        q.items = [cur] + rest
        q.index = 0
        return q
    }

    /// The original order back, the current item still current.
    public func unshuffled() -> PlayQueue {
        guard let original else { return self }
        var q = self
        q.original = nil
        q.items = original
        q.index = current.flatMap { original.firstIndex(of: $0) } ?? 0
        return q
    }

    /// Where the queue goes after the current item. `auto` is the end of a
    /// track (repeat one replays it); a press of «Следующий трек» always
    /// moves on. nil: stop.
    public func next(auto: Bool = true) -> Int? {
        guard !items.isEmpty else { return nil }
        if auto && repeatMode == .one { return index }
        if index + 1 < items.count { return index + 1 }
        return repeatMode == .off ? nil : 0
    }

    /// «Предыдущий трек». The current index means "this one from the start":
    /// after 3 s, or at the first track without repeat all.
    public func previous(elapsed: Double) -> Int? {
        guard !items.isEmpty else { return nil }
        if elapsed > Self.restartAfter { return index }
        if index > 0 { return index - 1 }
        return repeatMode == .all && items.count > 1 ? items.count - 1 : index
    }

    /// Inserts right after the current item.
    public mutating func playNext(_ added: [QueueItem]) {
        guard !added.isEmpty else { return }
        if let original, let cur = current, let at = original.firstIndex(of: cur) {
            self.original = Array(original[...at]) + added + Array(original[(at + 1)...])
        }
        let at = items.isEmpty ? 0 : index + 1
        items.insert(contentsOf: added, at: at)
    }

    public mutating func append(_ added: [QueueItem]) {
        original? += added
        items += added
    }

    /// Removing the current item makes the next one current (or the new last one).
    public mutating func remove(at i: Int) {
        guard items.indices.contains(i) else { return }
        let gone = items.remove(at: i)
        if let o = original?.firstIndex(of: gone) { original?.remove(at: o) }
        if i < index { index -= 1 }
        if index >= items.count { index = max(0, items.count - 1) }
    }

    /// The current item stays current wherever it moves.
    public mutating func move(from: Int, to: Int) {
        guard from != to, items.indices.contains(from), items.indices.contains(to) else { return }
        let item = items.remove(at: from)
        items.insert(item, at: to)
        if index == from {
            index = to
        } else if from < index && to >= index {
            index -= 1
        } else if from > index && to <= index {
            index += 1
        }
    }
}

/// A small seeded generator (shuffle orders that tests can repeat).
struct SplitMix64: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
