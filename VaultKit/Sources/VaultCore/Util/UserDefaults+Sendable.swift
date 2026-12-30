import Foundation

// UserDefaults is documented as thread-safe, but the SDK does not mark it
// Sendable. Every type that uses it takes it in its initializer (tests pass a
// per-test suite), and actors such as ServerClock keep a reference.
extension UserDefaults: @retroactive @unchecked Sendable {}
