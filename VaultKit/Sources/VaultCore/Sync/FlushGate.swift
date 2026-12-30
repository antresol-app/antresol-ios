import Foundation

/// The running flushes of an offline queue, by `Key` (a profile, or
/// `WholeQueue`), and the keys whose flush was asked for again meanwhile.
struct FlushGate<Key: Hashable & Sendable> {
    var active: [Key: Task<FlushResult, Never>] = [:]
    var again: Set<Key> = []
}

/// The key of a queue that is flushed as a whole (plays, annotations).
struct WholeQueue: Hashable, Sendable {}

/// The one-flush-at-a-time rule of the offline queues (progress, plays,
/// annotations). While a flush of a key runs, a new call joins it: when the
/// running pass ends it makes one more pass (which picks up whatever was
/// recorded meanwhile, e.g. the player's final position), unless the pass
/// stopped (offline, timeout, 401…). There is never more than one flush
/// running plus one pass pending, so a server that hangs costs one request
/// timeout, never a growing line of flushes.
protocol FlushingQueue: Actor {
    associatedtype FlushKey: Hashable & Sendable
    var gate: FlushGate<FlushKey> { get set }
    /// One pass over the key's queued writes, oldest first.
    func pass(_ api: APIClient, _ key: FlushKey) async -> FlushResult
}

extension FlushingQueue {
    func flush(_ api: APIClient, key: FlushKey) async -> FlushResult {
        if let running = gate.active[key] {
            gate.again.insert(key)
            return await running.value
        }
        let task = Task { await self.drain(api, key) }
        gate.active[key] = task
        return await task.value
    }

    private func drain(_ api: APIClient, _ key: FlushKey) async -> FlushResult {
        var total = FlushResult(sent: 0, dropped: 0, kept: 0)
        repeat {
            gate.again.remove(key)
            let pass = await pass(api, key)
            total.sent += pass.sent
            total.dropped += pass.dropped
            total.kept = pass.kept
            total.stopped = pass.stopped
            total.unreachable = pass.unreachable
        } while gate.again.contains(key) && !total.stopped
        gate.again.remove(key)
        gate.active[key] = nil
        return total
    }
}
