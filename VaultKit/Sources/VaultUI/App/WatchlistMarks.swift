import Observation

/// «Хочу посмотреть» as this device last heard it, by item: a title's page writes what the server said and what
/// was chosen there, so Главная's «+ / ✓» never lags behind the page. Forgotten with the profile.
@MainActor @Observable
final class WatchlistMarks {
    private var marks: [Int64: Bool] = [:]

    /// Nil: nothing has said yet.
    func isOn(_ id: Int64) -> Bool? { marks[id] }

    func note(_ id: Int64, _ on: Bool) {
        guard id > 0, marks[id] != on else { return }
        marks[id] = on
    }

    func reset() { marks = [:] }
}
